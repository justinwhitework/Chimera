#!/usr/bin/env python3
"""
Chimera v2 Offline Multi-Cascade 3D SDF Baker CLI

Parses a Wavefront .obj mesh, computes a 3D signed distance field across 1..8
cascades, packs each cascade's 3D slices into a 2D atlas PNG (matching
chimera/shaders/include/sdf_volume.glsl), and emits JSON + Lua manifests ready
for chimera.configure_sdf(...).

Zero mandatory external dependencies (pure Python stdlib + optional numpy).
"""

import argparse
import json
import math
import os
import struct
import zlib
from typing import List, Tuple

try:
    import numpy as np
    HAS_NUMPY = True
except ImportError:
    HAS_NUMPY = False


def parse_vec3_list(text: str, expected: int) -> List[float]:
    parts = [float(x.strip()) for x in text.split(",") if x.strip()]
    if len(parts) != expected:
        raise ValueError(f"Expected {expected} comma-separated numbers, got {len(parts)}: {text}")
    return parts


def load_obj_triangles(path: str) -> List[Tuple[Tuple[float, float, float], Tuple[float, float, float], Tuple[float, float, float]]]:
    verts: List[Tuple[float, float, float]] = []
    tris = []
    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("v "):
                parts = line.split()
                verts.append((float(parts[1]), float(parts[2]), float(parts[3])))
            elif line.startswith("f "):
                parts = line.split()[1:]
                idx = []
                for p in parts:
                    vi = int(p.split("/")[0])
                    if vi < 0:
                        vi = len(verts) + vi
                    else:
                        vi -= 1
                    idx.append(vi)
                for k in range(1, len(idx) - 1):
                    tris.append((verts[idx[0]], verts[idx[k]], verts[idx[k + 1]]))
    if not tris:
        raise ValueError(f"No triangles found in OBJ mesh: {path}")
    return tris


def _dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _cross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def _clamp(v, lo, hi):
    return lo if v < lo else (hi if v > hi else v)


def point_triangle_dist_sq(p, a, b, c) -> float:
    ba = _sub(b, a)
    pa = _sub(p, a)
    cb = _sub(c, b)
    pb = _sub(p, b)
    ac = _sub(a, c)
    pc = _sub(p, c)
    nor = _cross(ba, ac)

    c1 = _dot(_cross(ba, nor), pa)
    c2 = _dot(_cross(cb, nor), pb)
    c3 = _dot(_cross(ac, nor), pc)

    if (1.0 if c1 > 0 else (-1.0 if c1 < 0 else 0.0)) + \
       (1.0 if c2 > 0 else (-1.0 if c2 < 0 else 0.0)) + \
       (1.0 if c3 > 0 else (-1.0 if c3 < 0 else 0.0)) < 2.0:
        d1 = _dot(ba, _clamp(_dot(ba, pa) / max(_dot(ba, ba), 1e-12), 0.0, 1.0)) if False else None
        t1 = _clamp(_dot(ba, pa) / max(_dot(ba, ba), 1e-12), 0.0, 1.0)
        q1 = (ba[0] * t1 - pa[0], ba[1] * t1 - pa[1], ba[2] * t1 - pa[2])
        t2 = _clamp(_dot(cb, pb) / max(_dot(cb, cb), 1e-12), 0.0, 1.0)
        q2 = (cb[0] * t2 - pb[0], cb[1] * t2 - pb[1], cb[2] * t2 - pb[2])
        t3 = _clamp(_dot(ac, pc) / max(_dot(ac, ac), 1e-12), 0.0, 1.0)
        q3 = (ac[0] * t3 - pc[0], ac[1] * t3 - pc[1], ac[2] * t3 - pc[2])
        return min(_dot(q1, q1), _dot(q2, q2), _dot(q3, q3))
    else:
        n_dot = _dot(nor, pa)
        return (n_dot * n_dot) / max(_dot(nor, nor), 1e-12)


def ray_intersects_triangle_pos_x(p, a, b, c) -> bool:
    # Moller-Trumbore along +X axis: rd = (1, 0, 0)
    e1 = _sub(b, a)
    e2 = _sub(c, a)
    # h = rd x e2 = (0, -e2.z, e2.y)
    h = (0.0, -e2[2], e2[1])
    det = e1[0] * h[0] + e1[1] * h[1] + e1[2] * h[2]
    if -1e-8 < det < 1e-8:
        return False
    inv_det = 1.0 / det
    s = _sub(p, a)
    u = inv_det * _dot(s, h)
    if u < 0.0 or u > 1.0:
        return False
    q = _cross(s, e1)
    v = inv_det * q[0]
    if v < 0.0 or u + v > 1.0:
        return False
    t = inv_det * _dot(e2, q)
    return t > 1e-6


def write_rgba_png(path: str, width: int, height: int, rgba_bytes: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    stride = width * 4
    raw_rows = bytearray((stride + 1) * height)
    for y in range(height):
        dst_off = y * (stride + 1)
        raw_rows[dst_off] = 0  # filter type 0
        src_off = y * stride
        raw_rows[dst_off + 1 : dst_off + 1 + stride] = rgba_bytes[src_off : src_off + stride]

    idat = zlib.compress(bytes(raw_rows), level=6)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", ihdr))
        f.write(chunk(b"IDAT", idat))
        f.write(chunk(b"IEND", b""))


def bake_cascade(tris, bmin, bmax, res, sign_mode: str, max_dist: float):
    rx, ry, rz = res
    cols = max(math.ceil(math.sqrt(ry)), 1)
    rows = max(math.ceil(ry / cols), 1)
    atlas_w = rx * cols
    atlas_h = rz * rows

    sx = (bmax[0] - bmin[0]) / rx
    sy = (bmax[1] - bmin[1]) / ry
    sz = (bmax[2] - bmin[2]) / rz
    voxel_size = max(sx, sy, sz)

    rgba = bytearray(atlas_w * atlas_h * 4)

    if HAS_NUMPY:
        # Vectorized point-triangle distance in numpy for fast baking
        tri_arr = np.array(tris, dtype=np.float32)  # (T, 3, 3)
        a = tri_arr[:, 0, :]
        b = tri_arr[:, 1, :]
        c = tri_arr[:, 2, :]
        ba = b - a
        cb = c - b
        ac = a - c
        nor = np.cross(ba, ac)
        ba_len = np.maximum(np.sum(ba * ba, axis=1), 1e-12)
        cb_len = np.maximum(np.sum(cb * cb, axis=1), 1e-12)
        ac_len = np.maximum(np.sum(ac * ac, axis=1), 1e-12)
        nor_len = np.maximum(np.sum(nor * nor, axis=1), 1e-12)
        c_ba_nor = np.cross(ba, nor)
        c_cb_nor = np.cross(cb, nor)
        c_ac_nor = np.cross(ac, nor)

        for vy in range(ry):
            py = bmin[1] + (vy + 0.5) * sy
            col = vy % cols
            row = vy // cols
            for vz in range(rz):
                pz = bmin[2] + (vz + 0.5) * sz
                gl_y = row * rz + vz
                img_y = atlas_h - 1 - gl_y
                row_base = (img_y * atlas_w + col * rx) * 4

                xs = bmin[0] + (np.arange(rx, dtype=np.float32) + 0.5) * sx
                pts = np.stack([xs, np.full_like(xs, py), np.full_like(xs, pz)], axis=1)  # (rx, 3)

                # Broadcast (rx, T, 3)
                pa = pts[:, None, :] - a[None, :, :]
                pb = pts[:, None, :] - b[None, :, :]
                pc = pts[:, None, :] - c[None, :, :]

                s1 = np.sign(np.sum(c_ba_nor[None, :, :] * pa, axis=2))
                s2 = np.sign(np.sum(c_cb_nor[None, :, :] * pb, axis=2))
                s3 = np.sign(np.sum(c_ac_nor[None, :, :] * pc, axis=2))
                outside = (s1 + s2 + s3) < 2.0

                t1 = np.clip(np.sum(ba[None, :, :] * pa, axis=2) / ba_len[None, :], 0.0, 1.0)
                q1 = ba[None, :, :] * t1[:, :, None] - pa
                t2 = np.clip(np.sum(cb[None, :, :] * pb, axis=2) / cb_len[None, :], 0.0, 1.0)
                q2 = cb[None, :, :] * t2[:, :, None] - pb
                t3 = np.clip(np.sum(ac[None, :, :] * pc, axis=2) / ac_len[None, :], 0.0, 1.0)
                q3 = ac[None, :, :] * t3[:, :, None] - pc

                edge_d2 = np.minimum(np.sum(q1 * q1, axis=2), np.minimum(np.sum(q2 * q2, axis=2), np.sum(q3 * q3, axis=2)))
                face_d2 = (np.sum(nor[None, :, :] * pa, axis=2) ** 2) / nor_len[None, :]
                d2 = np.where(outside, edge_d2, face_d2)
                min_d = np.sqrt(np.min(d2, axis=1))

                for vx in range(rx):
                    d = float(min_d[vx])
                    if sign_mode == "ray":
                        p_tup = (float(xs[vx]), py, pz)
                        hits = 0
                        for tri in tris:
                            if ray_intersects_triangle_pos_x(p_tup, tri[0], tri[1], tri[2]):
                                hits += 1
                        if hits % 2 == 1:
                            d = -d
                    norm_sd = _clamp(d / max_dist * 0.5 + 0.5, 0.0, 1.0)
                    r_byte = int(round(norm_sd * 255.0))
                    occ_byte = 255 if d <= voxel_size * 0.6 else 0
                    idx = row_base + vx * 4
                    rgba[idx] = r_byte
                    rgba[idx + 1] = occ_byte
                    rgba[idx + 2] = 0
                    rgba[idx + 3] = 255
    else:
        for vy in range(ry):
            py = bmin[1] + (vy + 0.5) * sy
            col = vy % cols
            row = vy // cols
            for vz in range(rz):
                pz = bmin[2] + (vz + 0.5) * sz
                gl_y = row * rz + vz
                img_y = atlas_h - 1 - gl_y
                row_base = (img_y * atlas_w + col * rx) * 4
                for vx in range(rx):
                    px = bmin[0] + (vx + 0.5) * sx
                    p = (px, py, pz)
                    min_d2 = 1e30
                    hits = 0
                    for tri in tris:
                        d2 = point_triangle_dist_sq(p, tri[0], tri[1], tri[2])
                        if d2 < min_d2:
                            min_d2 = d2
                        if sign_mode == "ray" and ray_intersects_triangle_pos_x(p, tri[0], tri[1], tri[2]):
                            hits += 1
                    d = math.sqrt(min_d2)
                    if sign_mode == "ray" and (hits % 2 == 1):
                        d = -d
                    norm_sd = _clamp(d / max_dist * 0.5 + 0.5, 0.0, 1.0)
                    r_byte = int(round(norm_sd * 255.0))
                    occ_byte = 255 if d <= voxel_size * 0.6 else 0
                    idx = row_base + vx * 4
                    rgba[idx] = r_byte
                    rgba[idx + 1] = occ_byte
                    rgba[idx + 2] = 0
                    rgba[idx + 3] = 255

    return atlas_w, atlas_h, cols, rows, voxel_size, bytes(rgba)


def main():
    parser = argparse.ArgumentParser(description="Chimera v2 Offline Multi-Cascade 3D SDF Baker")
    parser.add_argument("--mesh", required=True, help="Path to input Wavefront .obj mesh")
    parser.add_argument("--bounds", required=True, help="Cascade 0 world AABB: minx,miny,minz,maxx,maxy,maxz")
    parser.add_argument("--res", default="64,16,64", help="Voxel resolution Rx,Ry,Rz (default: 64,16,64)")
    parser.add_argument("--cascades", type=int, default=1, help="Number of SDF cascades 1..8 (default: 1)")
    parser.add_argument("--out", required=True, help="Output file prefix (e.g. assets/sdf/level)")
    parser.add_argument("--sign-mode", choices=["ray", "unsigned"], default="ray", help="Inside/outside sign mode")
    parser.add_argument("--max-dist", type=float, default=64.0, help="Distance normalization range [-max, +max]")
    args = parser.parse_args()

    if args.cascades < 1 or args.cascades > 8:
        raise SystemExit("--cascades must be between 1 and 8")

    bounds_vals = parse_vec3_list(args.bounds, 6)
    bmin0 = bounds_vals[:3]
    bmax0 = bounds_vals[3:]
    res = [int(x) for x in parse_vec3_list(args.res, 3)]

    tris = load_obj_triangles(args.mesh)
    out_dir = os.path.dirname(args.out)
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)

    center = [(bmin0[k] + bmax0[k]) * 0.5 for k in range(3)]
    half0 = [(bmax0[k] - bmin0[k]) * 0.5 for k in range(3)]

    manifest_levels = []
    for c in range(args.cascades):
        scale = 2 ** c
        bmin = [center[k] - half0[k] * scale for k in range(3)]
        bmax = [center[k] + half0[k] * scale for k in range(3)]
        atlas_w, atlas_h, cols, rows, vs, rgba = bake_cascade(tris, bmin, bmax, res, args.sign_mode, args.max_dist)

        png_path = f"{args.out}_c{c}.png"
        write_rgba_png(png_path, atlas_w, atlas_h, rgba)

        manifest_levels.append({
            "cascade": c,
            "res": res,
            "voxel_size": vs,
            "bounds_min": bmin,
            "bounds_max": bmax,
            "atlas_size": [atlas_w, atlas_h],
            "grid": [cols, rows],
            "mode": "baked",
            "max_dist": args.max_dist,
            "resource": "/" + png_path.replace("\\", "/").lstrip("./"),
        })
        print(f"[bake_static_sdf] Cascade {c}: {res} (voxel={vs:.3f}m, atlas={atlas_w}x{atlas_h}) -> {png_path}")

    manifest = {
        "cascades": args.cascades,
        "max_dist": args.max_dist,
        "levels": manifest_levels,
    }
    json_path = f"{args.out}_manifest.json"
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)

    lua_path = f"{args.out}_config.lua"
    with open(lua_path, "w", encoding="utf-8") as f:
        f.write("-- Auto-generated by chimera/tools/bake_static_sdf.py\n")
        f.write("return {\n")
        f.write(f"    cascades = {args.cascades},\n")
        f.write(f"    max_trace_dist = {args.max_dist},\n")
        f.write("    levels = {\n")
        for lvl in manifest_levels:
            r = lvl["res"]
            b0 = lvl["bounds_min"]
            b1 = lvl["bounds_max"]
            f.write("        {\n")
            f.write(f"            res = {{ {r[0]}, {r[1]}, {r[2]} }},\n")
            f.write(f"            voxel_size = {lvl['voxel_size']:.6f},\n")
            f.write(f"            bounds_min = {{ {b0[0]:.4f}, {b0[1]:.4f}, {b0[2]:.4f} }},\n")
            f.write(f"            bounds_max = {{ {b1[0]:.4f}, {b1[1]:.4f}, {b1[2]:.4f} }},\n")
            f.write('            mode = "baked",\n')
            f.write(f'            resource = "{lvl["resource"]}",\n')
            f.write("        },\n")
        f.write("    },\n")
        f.write("}\n")

    print(f"[bake_static_sdf] Wrote {json_path} and {lua_path}")


if __name__ == "__main__":
    main()
