#!/usr/bin/env python3
"""
Chimera v2 Asset, Shader, Material & Include Consistency Validator.

Checks:
1. All .vp / .fp shaders start with `#version 140`.
2. MRT fragment shaders declare `#extension GL_ARB_explicit_attrib_location : require`.
3. Zero bare scalar (`int`, `float`, `bool`) declarations inside UBO blocks.
4. All `#include "/chimera/..."` directives resolve to real files.
5. All .material files reference existing shaders and match shader sampler order/names
   and UBO constant names/counts.
6. chimera.render and chimera_passes.collection reference only existing files.
7. All .buffer files are valid JSON and white.png is a valid PNG.
"""

import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def resolve_res_path(res_path: str) -> str:
    rel = res_path.lstrip("/").replace("/", os.sep)
    return os.path.join(ROOT, rel)


def strip_comments(src: str) -> str:
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    src = re.sub(r"//.*", "", src)
    return src


def preprocess_ifdefs(src: str, defines: set) -> str:
    """Minimal #define / #ifndef preprocessor supporting single-level include guards."""
    out = []
    skip_stack = []
    for line in src.splitlines():
        st = line.strip()
        m_def = re.match(r"#define\s+([A-Za-z_][A-Za-z0-9_]*)\s*$", st)
        if m_def and not any(skip_stack):
            defines.add(m_def.group(1))
            out.append(line)
            continue
        m_ifndef = re.match(r"#ifndef\s+([A-Za-z_][A-Za-z0-9_]*)", st)
        if m_ifndef:
            skip_stack.append(m_ifndef.group(1) in defines)
            continue
        m_ifdef = re.match(r"#ifdef\s+([A-Za-z_][A-Za-z0-9_]*)", st)
        if m_ifdef:
            skip_stack.append(m_ifdef.group(1) not in defines)
            continue
        if st.startswith("#endif"):
            if skip_stack:
                skip_stack.pop()
            continue
        if not any(skip_stack):
            out.append(line)
    return "\n".join(out)


def collect_includes(src: str, seen=None, defines=None):
    if seen is None:
        seen = set()
    if defines is None:
        defines = set()
    combined = preprocess_ifdefs(src, defines)
    for inc in re.findall(r'#include\s+"([^"]+)"', src):
        if inc not in seen:
            seen.add(inc)
            p = resolve_res_path(inc)
            if os.path.isfile(p):
                with open(p, "r", encoding="utf-8") as f:
                    combined += "\n" + collect_includes(f.read(), seen, defines)
    return combined


def parse_shader_contracts(shader_path: str):
    with open(shader_path, "r", encoding="utf-8") as f:
        raw = f.read()

    errors = []
    lines = raw.splitlines()
    if not lines or lines[0].strip() != "#version 140":
        errors.append(f"{shader_path}: first line must be '#version 140'")

    if re.search(r"layout\s*\(\s*location\s*=", raw):
        if "#extension GL_ARB_explicit_attrib_location : require" not in raw:
            errors.append(f"{shader_path}: MRT layout(location=...) requires '#extension GL_ARB_explicit_attrib_location : require'")

    for inc in re.findall(r'#include\s+"([^"]+)"', raw):
        p = resolve_res_path(inc)
        if not os.path.isfile(p):
            errors.append(f"{shader_path}: missing #include target {inc}")

    full_src = strip_comments(collect_includes(raw))

    samplers = re.findall(r"uniform\s+sampler2D\s+([A-Za-z_][A-Za-z0-9_]*)\s*;", full_src)

    # Parse UBOs: uniform <block> { ... };
    ubo_fields = {}
    for m in re.finditer(r"uniform\s+([A-Za-z_][A-Za-z0-9_]*)\s*\{([^}]*)\}\s*;", full_src, flags=re.S):
        bname = m.group(1)
        body = m.group(2)
        for stmt in body.split(";"):
            stmt = stmt.strip()
            if not stmt:
                continue
            parts = stmt.split()
            if len(parts) < 2:
                continue
            ty = parts[0]
            if ty in ("int", "float", "bool", "uint", "double"):
                errors.append(f"{shader_path}: bare scalar '{ty}' in UBO '{bname}': {stmt}")
                continue
            var = parts[1]
            arr_m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)\s*(?:\[\s*([A-Za-z0-9_]+)\s*\])?", var)
            if arr_m:
                uname = arr_m.group(1)
                arr_sz = arr_m.group(2)
                if arr_sz:
                    # Resolve #define if symbolic
                    if not arr_sz.isdigit():
                        def_m = re.search(rf"#define\s+{re.escape(arr_sz)}\s+(\d+)", full_src)
                        cnt = int(def_m.group(1)) if def_m else 1
                    else:
                        cnt = int(arr_sz)
                else:
                    cnt = 1
                rows = 4 if ty == "mat4" else cnt
                ubo_fields[uname] = (ty, rows)

    return samplers, ubo_fields, errors, full_src


def parse_material(mat_path: str):
    with open(mat_path, "r", encoding="utf-8") as f:
        raw = f.read()

    vp = re.search(r'vertex_program:\s*"([^"]+)"', raw)
    fp = re.search(r'fragment_program:\s*"([^"]+)"', raw)

    def parse_constants(kind: str):
        consts = {}
        # Match vertex_constants { ... } or fragment_constants { ... }
        pattern = rf"{kind}\s*\{{(.*?)\n\}}"
        for blk in re.findall(pattern, raw, flags=re.S):
            nm = re.search(r'name:\s*"([^"]+)"', blk)
            tm = re.search(r'type:\s*([A-Z0-9_]+)', blk)
            if nm and tm:
                vals = len(re.findall(r"value\s*\{", blk))
                consts[nm.group(1)] = (tm.group(1), vals)
        return consts

    samplers = []
    for blk in re.findall(r"samplers\s*\{(.*?)\n\}", raw, flags=re.S):
        nm = re.search(r'name:\s*"([^"]+)"', blk)
        if nm:
            samplers.append(nm.group(1))

    return (
        vp.group(1) if vp else None,
        fp.group(1) if fp else None,
        parse_constants("vertex_constants"),
        parse_constants("fragment_constants"),
        samplers,
    )


def main():
    errors = []
    shader_count = 0
    material_count = 0

    # 1. Check all shaders & includes
    for dirpath, _, filenames in os.walk(os.path.join(ROOT, "chimera")):
        for fn in filenames:
            full = os.path.join(dirpath, fn)
            if fn.endswith((".vp", ".fp")):
                shader_count += 1
                s_samplers, _, s_errs, _ = parse_shader_contracts(full)
                errors.extend(s_errs)
                if fn.endswith(".fp") and (
                    os.sep + "passes" + os.sep in full
                    or os.sep + "debug" + os.sep in full
                    or fn.startswith("fx_")
                ):
                    if len(s_samplers) > 8:
                        errors.append(f"{full}: declares {len(s_samplers)} samplers (Defold 8-sampler limit exceeded)")
            elif fn.endswith(".glsl"):
                with open(full, "r", encoding="utf-8") as f:
                    src = strip_comments(f.read())
                for inc in re.findall(r'#include\s+"([^"]+)"', src):
                    if not os.path.isfile(resolve_res_path(inc)):
                        errors.append(f"{full}: missing #include target {inc}")
                for m in re.finditer(r"uniform\s+([A-Za-z_][A-Za-z0-9_]*)\s*\{([^}]*)\}\s*;", src, flags=re.S):
                    for stmt in m.group(2).split(";"):
                        stmt = stmt.strip()
                        if stmt and stmt.split()[0] in ("int", "float", "bool"):
                            errors.append(f"{full}: bare scalar in UBO '{m.group(1)}': {stmt}")
            elif fn.endswith(".buffer"):
                try:
                    with open(full, "r", encoding="utf-8") as f:
                        json.load(f)
                except Exception as exc:
                    errors.append(f"{full}: invalid JSON buffer: {exc}")

    # 2. Check all .material files against their .vp / .fp
    for dirpath, _, filenames in os.walk(os.path.join(ROOT, "chimera")):
        for fn in filenames:
            if not fn.endswith(".material"):
                continue
            material_count += 1
            mpath = os.path.join(dirpath, fn)
            vp_res, fp_res, v_consts, f_consts, mat_samplers = parse_material(mpath)
            if not vp_res or not os.path.isfile(resolve_res_path(vp_res)):
                errors.append(f"{mpath}: missing vertex_program {vp_res}")
                continue
            if not fp_res or not os.path.isfile(resolve_res_path(fp_res)):
                errors.append(f"{mpath}: missing fragment_program {fp_res}")
                continue

            vp_samplers, vp_ubos, _, vp_src = parse_shader_contracts(resolve_res_path(vp_res))
            fp_samplers, fp_ubos, _, fp_src = parse_shader_contracts(resolve_res_path(fp_res))

            expected_samplers = vp_samplers + fp_samplers
            if mat_samplers != expected_samplers:
                errors.append(
                    f"{mpath}: sampler mismatch!\n  material: {mat_samplers}\n  shader:   {expected_samplers}"
                )

            # Strict unused-constant & unused-sampler audit on pass, effect & debug materials
            # (example comp_* surface/volume materials intentionally reserve dummy samplers 0..3 for fixed unit slots 4..10)
            is_pass_or_debug = (
                os.sep + "materials" + os.sep + "passes" + os.sep in mpath
                or os.sep + "debug" + os.sep in mpath
            )
            if is_pass_or_debug:
                combined_src = vp_src + "\n" + fp_src
                for sname in mat_samplers:
                    if len(re.findall(rf"\b{re.escape(sname)}\b", combined_src)) < 2:
                        errors.append(f"{mpath}: sampler '{sname}' is declared in material/shader but never referenced in shader body")

                for uname in v_consts.keys():
                    if len(re.findall(rf"\b{re.escape(uname)}\b", vp_src)) < 2:
                        errors.append(f"{mpath}: vertex_constant '{uname}' is unused in vertex shader")

                for uname in f_consts.keys():
                    if len(re.findall(rf"\b{re.escape(uname)}\b", fp_src)) < 2:
                        errors.append(f"{mpath}: fragment_constant '{uname}' is unused in fragment shader (Defold WARNING:GAMESYS)")

            for uname, (ty, rows) in vp_ubos.items():
                if uname not in v_consts:
                    errors.append(f"{mpath}: missing vertex_constant '{uname}' ({ty})")
                else:
                    ctype, val_cnt = v_consts[uname]
                    if ctype == "CONSTANT_TYPE_USER" and val_cnt != rows:
                        errors.append(f"{mpath}: vertex_constant '{uname}' expected {rows} value blocks, found {val_cnt}")

            for uname, (ty, rows) in fp_ubos.items():
                if uname not in f_consts:
                    errors.append(f"{mpath}: missing fragment_constant '{uname}' ({ty})")
                else:
                    ctype, val_cnt = f_consts[uname]
                    if ctype == "CONSTANT_TYPE_USER" and val_cnt != rows:
                        errors.append(f"{mpath}: fragment_constant '{uname}' expected {rows} value blocks, found {val_cnt}")

    # 3. Check chimera.render and chimera_passes.collection references
    render_file = os.path.join(ROOT, "chimera", "chimera.render")
    with open(render_file, "r", encoding="utf-8") as f:
        r_raw = f.read()
    for p in re.findall(r'(?:script|path):\s*"([^"]+)"', r_raw):
        if not os.path.isfile(resolve_res_path(p)):
            errors.append(f"{render_file}: missing resource {p}")

    coll_file = os.path.join(ROOT, "chimera", "chimera_passes.collection")
    with open(coll_file, "r", encoding="utf-8") as f:
        c_raw = f.read()
    for p in re.findall(r'\\?"(/chimera/[^"\\]+)\\?"', c_raw):
        if not os.path.isfile(resolve_res_path(p)):
            errors.append(f"{coll_file}: missing resource {p}")

    # 4. Check white.png
    white_png = os.path.join(ROOT, "chimera", "assets", "white.png")
    with open(white_png, "rb") as f:
        if f.read(8) != b"\x89PNG\r\n\x1a\n":
            errors.append(f"{white_png}: invalid PNG header")

    if errors:
        print(f"FAILED ({len(errors)} error(s)) across {shader_count} shaders and {material_count} materials:")
        for e in errors:
            print("  -", e)
        sys.exit(1)
    else:
        print(f"OK: Validated {shader_count} shaders, {material_count} materials, chimera.render, chimera_passes.collection, buffers, and assets.")


if __name__ == "__main__":
    main()
