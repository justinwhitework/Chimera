#ifndef CHIMERA_SDF_VOLUME_GLSL
#define CHIMERA_SDF_VOLUME_GLSL

#ifndef CHIMERA_SKIP_SDF_UBO
#define CHIMERA_MAX_SDF_CASCADES 8

uniform chimera_sdf_ubo {
    vec4 u_sdf_meta;                                   // x = cascade_count (1..8), y = luminance_enabled (0/1), z = max_trace_dist, w = dynamic_cascade_idx (-1 if none)
    vec4 u_sdf_bounds_min[CHIMERA_MAX_SDF_CASCADES];   // xyz = world AABB min, w = voxel_size
    vec4 u_sdf_bounds_max[CHIMERA_MAX_SDF_CASCADES];   // xyz = world AABB max, w = res_y
    vec4 u_sdf_atlas_layout[CHIMERA_MAX_SDF_CASCADES]; // x = cols, y = rows, z = uv_offset_x, w = uv_offset_y
    vec4 u_sdf_atlas_scale[CHIMERA_MAX_SDF_CASCADES];  // x = uv_scale_x, y = uv_scale_y, z = res_x, w = res_z
    vec4 u_lum_bounds_min;                             // xyz = luminance/lightfield world min, w = voxel_size
    vec4 u_lum_bounds_max;                             // xyz = luminance/lightfield world max, w = res_y
    vec4 u_lum_atlas_layout;                           // x = cols, y = rows, z = res_x, w = res_z
};

bool cascade_in_bounds(int idx, vec3 world_pos) {
    vec3 bmin = u_sdf_bounds_min[idx].xyz;
    vec3 bmax = u_sdf_bounds_max[idx].xyz;
    return world_pos.x >= bmin.x && world_pos.x <= bmax.x
        && world_pos.y >= bmin.y && world_pos.y <= bmax.y
        && world_pos.z >= bmin.z && world_pos.z <= bmax.z;
}

vec3 cascade_world_to_voxel(int idx, vec3 world_pos) {
    float vs = max(u_sdf_bounds_min[idx].w, 0.001);
    return (world_pos - u_sdf_bounds_min[idx].xyz) / vs;
}

vec2 cascade_slice_uv(int idx, vec2 xz_vox, float y_slice) {
    float res_x = max(u_sdf_atlas_scale[idx].z, 1.0);
    float res_z = max(u_sdf_atlas_scale[idx].w, 1.0);
    float cols = max(u_sdf_atlas_layout[idx].x, 1.0);
    float rows = max(u_sdf_atlas_layout[idx].y, 1.0);

    float col = mod(y_slice, cols);
    float row = floor(y_slice / cols);
    vec2 local_uv = vec2((col + clamp(xz_vox.x, 0.5, res_x - 0.5) / res_x) / cols,
                         (row + clamp(xz_vox.y, 0.5, res_z - 0.5) / res_z) / rows);
    return u_sdf_atlas_layout[idx].zw + local_uv * u_sdf_atlas_scale[idx].xy;
}

vec4 sample_cascade_trilinear(sampler2D tex_atlas, int idx, vec3 world_pos) {
    vec3 vf = cascade_world_to_voxel(idx, world_pos);
    float res_y = max(u_sdf_bounds_max[idx].w, 1.0);
    float y_clamped = clamp(vf.y - 0.5, 0.0, res_y - 1.0);
    float y0 = floor(y_clamped);
    float y1 = min(y0 + 1.0, res_y - 1.0);
    float fy = y_clamped - y0;

    vec4 s0 = textureLod(tex_atlas, cascade_slice_uv(idx, vf.xz, y0), 0.0);
    vec4 s1 = textureLod(tex_atlas, cascade_slice_uv(idx, vf.xz, y1), 0.0);
    return mix(s0, s1, fy);
}

// Evaluates multi-cascade baked + optional dynamic SDF with 0.5 * voxel_size transition blending
float sample_scene_sdf(sampler2D tex_baked, sampler2D tex_dyn, vec3 world_pos) {
    int count = int(clamp(u_sdf_meta.x + 0.5, 1.0, float(CHIMERA_MAX_SDF_CASCADES)));
    int dyn_idx = int(floor(u_sdf_meta.w + 0.5));
    float d_out = u_sdf_meta.z;
    bool found = false;

    for (int i = 0; i < CHIMERA_MAX_SDF_CASCADES; i++) {
        if (i >= count) break;
        if (cascade_in_bounds(i, world_pos)) {
            float d_curr;
            if (i == dyn_idx) {
                d_curr = sample_cascade_trilinear(tex_dyn, i, world_pos).r;
            } else {
                d_curr = sample_cascade_trilinear(tex_baked, i, world_pos).r;
            }

            // Smoothly blend across cascade outer border (0.5 * voxel_size) with next coarser cascade
            float vs = max(u_sdf_bounds_min[i].w, 0.01);
            vec3 d_edge = min(world_pos - u_sdf_bounds_min[i].xyz, u_sdf_bounds_max[i].xyz - world_pos);
            float min_edge = min(d_edge.x, min(d_edge.y, d_edge.z));
            float band = max(vs * 0.5, 0.05);

            int next_i = min(i + 1, CHIMERA_MAX_SDF_CASCADES - 1);
            if (min_edge < band && (i + 1) < count && cascade_in_bounds(next_i, world_pos)) {
                float d_next;
                if (next_i == dyn_idx) {
                    d_next = sample_cascade_trilinear(tex_dyn, next_i, world_pos).r;
                } else {
                    d_next = sample_cascade_trilinear(tex_baked, next_i, world_pos).r;
                }
                float w = clamp(min_edge / band, 0.0, 1.0);
                d_curr = mix(d_next, d_curr, w);
            }

            d_out = d_curr;
            found = true;
            break;
        }
    }

    if (dyn_idx >= 0 && dyn_idx < count && cascade_in_bounds(dyn_idx, world_pos)) {
        float d_dyn = sample_cascade_trilinear(tex_dyn, dyn_idx, world_pos).r;
        d_out = found ? min(d_out, d_dyn) : d_dyn;
    }

    return d_out;
}

bool scene_sdf_in_outer_bounds(vec3 world_pos) {
    int count = int(clamp(u_sdf_meta.x + 0.5, 1.0, float(CHIMERA_MAX_SDF_CASCADES)));
    for (int i = 0; i < CHIMERA_MAX_SDF_CASCADES; i++) {
        if (i >= count) break;
        if (cascade_in_bounds(i, world_pos)) return true;
    }
    return false;
}

bool trace_scene_sdf(sampler2D tex_baked, sampler2D tex_dyn, vec3 ro, vec3 rd, float start_t, float max_dist, int max_steps, out vec3 hit_pos) {
    hit_pos = ro;
    float t = max(start_t, 0.05);
    float limit = min(max_dist, max(u_sdf_meta.z, 1.0));
    float oob_thresh = u_sdf_meta.z * 0.99;
    for (int i = 0; i < 64; i++) {
        if (i >= max_steps || t > limit) break;
        vec3 p = ro + rd * t;
        float d = sample_scene_sdf(tex_baked, tex_dyn, p);
        if (d >= oob_thresh) {
            return false;
        }
        if (d < 0.08) {
            hit_pos = p;
            return true;
        }
        t += max(d * 0.85, 0.08);
    }
    return false;
}

float trace_sdf_cone_shadow(sampler2D tex_baked, sampler2D tex_dyn, vec3 ro, vec3 rd, float start_t, float max_dist, int max_steps, float cone_tan) {
    float vis = 1.0;
    float t = max(start_t, 0.10);
    float limit = min(max_dist, max(u_sdf_meta.z, 1.0));
    float oob_thresh = u_sdf_meta.z * 0.99;
    float k = 1.0 / max(cone_tan * 2.0, 0.08);
    for (int i = 0; i < 16; i++) {
        if (i >= max_steps || t > limit) break;
        vec3 p = ro + rd * t;
        float d = sample_scene_sdf(tex_baked, tex_dyn, p);
        if (d >= oob_thresh) break;
        if (d < 0.04) return 0.0;
        vis = min(vis, clamp(k * d / max(t, 0.1), 0.0, 1.0));
        if (vis < 0.02) return 0.0;
        t += max(d * 0.85, 0.10);
    }
    return clamp(vis, 0.0, 1.0);
}

// 3D Lightfield / Luminance volume inverse & trilinear lookup helpers
vec3 lightfield_atlas_uv_to_world(vec2 atlas_uv) {
    float cols = max(u_lum_atlas_layout.x, 1.0);
    float rows = max(u_lum_atlas_layout.y, 1.0);
    float res_x = max(u_lum_atlas_layout.z, 1.0);
    float res_z = max(u_lum_atlas_layout.w, 1.0);
    vec2 atlas_dim = vec2(res_x * cols, res_z * rows);
    vec2 px = atlas_uv * atlas_dim;
    float col = clamp(floor(px.x / res_x), 0.0, cols - 1.0);
    float row = clamp(floor(px.y / res_z), 0.0, rows - 1.0);
    float vy = row * cols + col;
    float vx = mod(px.x, res_x);
    float vz = mod(px.y, res_z);
    float vs = max(u_lum_bounds_min.w, 0.01);
    return u_lum_bounds_min.xyz + vec3(vx + 0.5, vy + 0.5, vz + 0.5) * vs;
}

vec3 lum_world_to_voxel(vec3 world_pos) {
    float vs = max(u_lum_bounds_min.w, 0.01);
    return (world_pos - u_lum_bounds_min.xyz) / vs;
}

bool lum_in_bounds(vec3 world_pos) {
    return world_pos.x >= u_lum_bounds_min.x && world_pos.x <= u_lum_bounds_max.x
        && world_pos.y >= u_lum_bounds_min.y && world_pos.y <= u_lum_bounds_max.y
        && world_pos.z >= u_lum_bounds_min.z && world_pos.z <= u_lum_bounds_max.z;
}

vec2 lum_voxel_to_slice_uv(vec2 xz_vox, float y_slice) {
    float cols = max(u_lum_atlas_layout.x, 1.0);
    float rows = max(u_lum_atlas_layout.y, 1.0);
    float res_x = max(u_lum_atlas_layout.z, 1.0);
    float res_z = max(u_lum_atlas_layout.w, 1.0);
    float col = mod(y_slice, cols);
    float row = floor(y_slice / cols);
    return vec2((col + clamp(xz_vox.x, 0.5, res_x - 0.5) / res_x) / cols,
                (row + clamp(xz_vox.y, 0.5, res_z - 0.5) / res_z) / rows);
}

vec4 sample_lum_grid(sampler2D tex_grid, vec3 world_pos) {
    vec3 vf = lum_world_to_voxel(world_pos);
    float res_y = max(u_lum_bounds_max.w, 1.0);
    float y_clamped = clamp(vf.y - 0.5, 0.0, res_y - 1.0);
    float y0 = floor(y_clamped);
    float y1 = min(y0 + 1.0, res_y - 1.0);
    float fy = y_clamped - y0;
    vec4 s0 = textureLod(tex_grid, lum_voxel_to_slice_uv(vf.xz, y0), 0.0);
    vec4 s1 = textureLod(tex_grid, lum_voxel_to_slice_uv(vf.xz, y1), 0.0);
    return mix(s0, s1, fy);
}

vec4 sample_lightfield(sampler2D tex_probes, vec3 world_pos) {
    return sample_lum_grid(tex_probes, world_pos);
}

// Standard Luminance SDF sampler with automatic 3D Lightfield fallback when luminance is off
vec4 sample_luminance_sdf(sampler2D tex_voxel_rad, sampler2D tex_probes, vec3 world_pos) {
    vec4 probe = sample_lightfield(tex_probes, world_pos);
    if (u_sdf_meta.y < 0.5 || !lum_in_bounds(world_pos)) {
        return probe;
    }
    vec4 rad = sample_lum_grid(tex_voxel_rad, world_pos);
    float occ_w = clamp(rad.a, 0.0, 1.0);
    return vec4(mix(probe.rgb, rad.rgb, occ_w), max(probe.a, rad.a));
}
#endif // CHIMERA_SKIP_SDF_UBO

vec2 h1_baked_sdf_slice_uv(vec2 vxz, float slice_y) {
    float sy = clamp(slice_y, 0.0, 31.0);
    float tile_x = mod(sy, 8.0);
    float tile_y = floor(sy / 8.0);
    vec2 local = clamp(vxz, vec2(0.5), vec2(255.5));
    return (vec2(tile_x, tile_y) * 256.0 + local) / vec2(2048.0, 1024.0);
}

vec4 h1_sample_baked_sdf(sampler2D tex_sdf, vec3 world_pos, vec4 baked_origin_size) {
    vec3 vf = (world_pos - baked_origin_size.xyz) / max(baked_origin_size.w, 0.01);
    if (vf.x < 0.0 || vf.x >= 256.0 || vf.y < 0.0 || vf.y >= 32.0 || vf.z < 0.0 || vf.z >= 256.0) {
        return vec4(0.0, 0.0, 0.0, 24.0);
    }
    float y_coord = clamp(vf.y - 0.5, 0.0, 30.999);
    float y0 = floor(y_coord);
    float y1 = min(y0 + 1.0, 31.0);
    float fy = fract(y_coord);
    fy = fy * fy * (3.0 - 2.0 * fy);

    vec4 s0 = textureLod(tex_sdf, h1_baked_sdf_slice_uv(vf.xz, y0), 0.0);
    vec4 s1 = textureLod(tex_sdf, h1_baked_sdf_slice_uv(vf.xz, y1), 0.0);
    s0.rgb = pow(max(s0.rgb / max(s0.a, 1e-3), vec3(0.0)), vec3(2.2));
    s1.rgb = pow(max(s1.rgb / max(s1.a, 1e-3), vec3(0.0)), vec3(2.2));
    s0.a = (1.0 - s0.a) * 24.0;
    s1.a = (1.0 - s1.a) * 24.0;
    return mix(s0, s1, fy);
}

// -----------------------------------------------------------------------------
// H1 Asymmetric 4-Cascade 3D Clipmap (1024x1024)
//   LOD 0 (0.25m): 192x16x192 (4x4 tiles of 192x192 at [0..768, 0..768])
//   LOD 1 (1.00m):  96x16x96  (8x2 tiles of 96x96   at [0..768, 768..960])
//   LOD 2 (3.00m):  64x16x64  (4x4 tiles of 64x64   at [768..1024, 0..256])
//   LOD 3 (8.00m):  64x16x64  (4x4 tiles of 64x64   at [768..1024, 256..512])
// -----------------------------------------------------------------------------
#define H1_MAX_SDF 24.0
#define H1_ATLAS_DIM 1024.0

ivec3 h1_cascade_ivec3_dim(int lod) {
    return (lod == 0) ? ivec3(192, 16, 192) : (lod == 1) ? ivec3(96, 16, 96) : ivec3(64, 16, 64);
}

vec3 h1_cascade_dim(int lod) {
    return (lod == 0) ? vec3(192.0, 16.0, 192.0) : (lod == 1) ? vec3(96.0, 16.0, 96.0) : vec3(64.0, 16.0, 64.0);
}

vec4 h1_pick_origin(int lod, vec4 o0, vec4 o1, vec4 o2, vec4 o3) {
    return (lod == 0) ? o0 : (lod == 1) ? o1 : (lod == 2) ? o2 : o3;
}

vec3 h1_voxel_to_world(ivec3 v, vec4 org) {
    return org.xyz + (vec3(v) + vec3(0.5)) * org.w;
}

ivec2 h1_cascade_ivec3_to_px(int lod, ivec3 v) {
    ivec3 d = h1_cascade_ivec3_dim(lod);
    ivec3 c = clamp(v, ivec3(0), d - ivec3(1));
    int tiles_x = (lod == 1) ? 8 : 4;
    int tile_x = c.y - (c.y / tiles_x) * tiles_x;
    int tile_y = c.y / tiles_x;
    ivec2 base = (lod == 0) ? ivec2(0, 0) : (lod == 1) ? ivec2(0, 768) : (lod == 2) ? ivec2(768, 0) : ivec2(768, 256);
    return base + ivec2(tile_x * d.x + c.x, tile_y * d.z + c.z);
}

vec2 h1_cascade_ivec3_to_uv(int lod, ivec3 v) {
    return (vec2(h1_cascade_ivec3_to_px(lod, v)) + vec2(0.5)) / H1_ATLAS_DIM;
}

ivec3 h1_uv_to_cascade_ivec3(vec2 uv, out int lod) {
    ivec2 px = clamp(ivec2(floor(uv * H1_ATLAS_DIM)), ivec2(0), ivec2(1023));
    if (px.x < 768) {
        if (px.y < 768) {
            lod = 0;
            ivec2 tile = px / 192;
            ivec2 loc = px - tile * 192;
            return ivec3(loc.x, tile.y * 4 + tile.x, loc.y);
        } else if (px.y < 960) {
            lod = 1;
            ivec2 qpx = px - ivec2(0, 768);
            ivec2 tile = qpx / 96;
            ivec2 loc = qpx - tile * 96;
            return ivec3(loc.x, tile.y * 8 + tile.x, loc.y);
        }
    } else {
        if (px.y < 256) {
            lod = 2;
            ivec2 qpx = px - ivec2(768, 0);
            ivec2 tile = qpx / 64;
            ivec2 loc = qpx - tile * 64;
            return ivec3(loc.x, tile.y * 4 + tile.x, loc.y);
        } else if (px.y < 512) {
            lod = 3;
            ivec2 qpx = px - ivec2(768, 256);
            ivec2 tile = qpx / 64;
            ivec2 loc = qpx - tile * 64;
            return ivec3(loc.x, tile.y * 4 + tile.x, loc.y);
        }
    }
    lod = -1;
    return ivec3(0);
}

vec2 h1_cascade_slice_uv(int lod, vec2 vxz, float slice_y) {
    float dim_xz = (lod == 0) ? 192.0 : (lod == 1) ? 96.0 : 64.0;
    float tiles_x = (lod == 1) ? 8.0 : 4.0;
    vec2 base = (lod == 0) ? vec2(0.0, 0.0) : (lod == 1) ? vec2(0.0, 768.0) : (lod == 2) ? vec2(768.0, 0.0) : vec2(768.0, 256.0);
    float sy = clamp(slice_y, 0.0, 15.0);
    float tile_x = mod(sy, tiles_x);
    float tile_y = floor(sy / tiles_x);
    vec2 local = clamp(vxz, vec2(0.5), vec2(dim_xz - 0.5));
    vec2 px = base + vec2(tile_x, tile_y) * dim_xz + local;
    return px / H1_ATLAS_DIM;
}

vec4 h1_sample_single_cascade(sampler2D atlas, int lod, vec3 world_pos, vec4 origin_size, out float bw) {
    vec3 dim = h1_cascade_dim(lod);
    vec3 vf = (world_pos - origin_size.xyz) / origin_size.w;
    if (vf.x < 0.0 || vf.x >= dim.x || vf.y < 0.0 || vf.y >= dim.y || vf.z < 0.0 || vf.z >= dim.z) {
        bw = 0.0;
        return vec4(0.0);
    }
    vec3 u = vf / dim;
    vec3 d = min(u, 1.0 - u);
    vec3 w = smoothstep(vec3(0.0), vec3(0.12, 0.18, 0.12), d);
    bw = w.x * w.y * w.z;

    float y_coord = clamp(vf.y - 0.5, 0.0, 14.999);
    float y0 = floor(y_coord);
    float y1 = min(y0 + 1.0, 15.0);
    float fy = fract(y_coord);
    fy = fy * fy * (3.0 - 2.0 * fy);

    vec4 s0 = textureLod(atlas, h1_cascade_slice_uv(lod, vf.xz, y0), 0.0);
    vec4 s1 = textureLod(atlas, h1_cascade_slice_uv(lod, vf.xz, y1), 0.0);
    if (any(isnan(s0)) || any(isinf(s0))) s0 = vec4(0.0);
    if (any(isnan(s1)) || any(isinf(s1))) s1 = vec4(0.0);
    return mix(s0, s1, fy);
}

vec4 h1_sample_radiance(sampler2D atlas, vec3 world_pos, vec4 origins[4]) {
    float bw0;
    vec4 s0 = h1_sample_single_cascade(atlas, 0, world_pos, origins[0], bw0);
    if (bw0 >= 0.99) return s0;
    if (bw0 > 0.01) {
        float bw1;
        vec4 s1 = h1_sample_single_cascade(atlas, 1, world_pos, origins[1], bw1);
        return (bw1 > 0.01) ? mix(s1, s0, bw0) : s0;
    }
    float bw1;
    vec4 s1 = h1_sample_single_cascade(atlas, 1, world_pos, origins[1], bw1);
    if (bw1 >= 0.99) return s1;
    if (bw1 > 0.01) {
        float bw2;
        vec4 s2 = h1_sample_single_cascade(atlas, 2, world_pos, origins[2], bw2);
        return (bw2 > 0.01) ? mix(s2, s1, bw1) : s1;
    }
    float bw2;
    vec4 s2 = h1_sample_single_cascade(atlas, 2, world_pos, origins[2], bw2);
    if (bw2 >= 0.99) return s2;
    if (bw2 > 0.01) {
        float bw3;
        vec4 s3 = h1_sample_single_cascade(atlas, 3, world_pos, origins[3], bw3);
        return (bw3 > 0.01) ? mix(s3, s2, bw2) : s2;
    }
    float bw3;
    vec4 s3 = h1_sample_single_cascade(atlas, 3, world_pos, origins[3], bw3);
    return s3 * bw3;
}

vec4 h1_sample_geo_sdf(sampler2D tex_sdf, vec3 world_pos, vec4 origins[4]) {
    float bw0;
    vec4 s0 = h1_sample_single_cascade(tex_sdf, 0, world_pos, origins[0], bw0);
    if (bw0 >= 0.99) return s0;
    if (bw0 > 0.01) {
        float bw1;
        vec4 s1 = h1_sample_single_cascade(tex_sdf, 1, world_pos, origins[1], bw1);
        return (bw1 > 0.01) ? mix(s1, s0, bw0) : s0;
    }
    float bw1;
    vec4 s1 = h1_sample_single_cascade(tex_sdf, 1, world_pos, origins[1], bw1);
    if (bw1 >= 0.99) return s1;
    if (bw1 > 0.01) {
        float bw2;
        vec4 s2 = h1_sample_single_cascade(tex_sdf, 2, world_pos, origins[2], bw2);
        return (bw2 > 0.01) ? mix(s2, s1, bw1) : s1;
    }
    float bw2;
    vec4 s2 = h1_sample_single_cascade(tex_sdf, 2, world_pos, origins[2], bw2);
    if (bw2 >= 0.99) return s2;
    if (bw2 > 0.01) {
        float bw3;
        vec4 s3 = h1_sample_single_cascade(tex_sdf, 3, world_pos, origins[3], bw3);
        return (bw3 > 0.01) ? mix(s3, s2, bw2) : s2;
    }
    float bw3;
    vec4 s3 = h1_sample_single_cascade(tex_sdf, 3, world_pos, origins[3], bw3);
    if (bw3 > 0.01) return vec4(s3.rgb, mix(H1_MAX_SDF, s3.a, bw3));
    return vec4(0.0, 0.0, 0.0, H1_MAX_SDF);
}

float h1_trace_sdf_shadow(sampler2D tex_sdf, vec3 ro, vec3 rd, float t_start, float t_max, float softness, vec4 origins[4]) {
    float vis = 1.0;
    float t = t_start;
    for (int i = 0; i < 12; ++i) {
        if (t >= t_max) break;
        vec3 p = ro + rd * t;
        float d = h1_sample_geo_sdf(tex_sdf, p, origins).a;
        float vox_s = (t < 4.0) ? origins[0].w : (t < 16.0) ? origins[1].w : (t < 48.0) ? origins[2].w : origins[3].w;
        float start_ramp = smoothstep(t_start, t_start + 0.75 * vox_s, t);
        float cone_r = max(t * softness, 0.35 * vox_s);
        float step_vis = smoothstep(-0.05 * vox_s, cone_r, d);
        vis = min(vis, mix(1.0, step_vis, start_ramp));
        if (vis < 0.02) return 0.0;
        t += clamp(d * 0.85, max(0.35 * vox_s, 0.15), 4.0);
    }
    return clamp(vis, 0.0, 1.0);
}

vec4 h1_trace_radiance_cone(sampler2D tex_sdf, sampler2D tex_rad, vec3 ro, vec3 rd, float cone_tan, vec4 sdf_origins[4], vec4 rad_origins[4]) {
    vec3 accum_rgb = vec3(0.0);
    float accum_a = 0.0;
    float t = 0.25;
    for (int i = 0; i < 12; ++i) {
        vec3 p = ro + rd * t;
        vec4 sdf = h1_sample_geo_sdf(tex_sdf, p, sdf_origins);
        float vox_s = (t < 4.0) ? sdf_origins[0].w : (t < 16.0) ? sdf_origins[1].w : (t < 48.0) ? sdf_origins[2].w : sdf_origins[3].w;
        float cone_d = max(vox_s * 1.25, 2.0 * t * cone_tan);
        float prox = clamp(1.0 - sdf.a / max(cone_d * 1.15, 1.25 * vox_s), 0.0, 1.0);
        if (prox > 0.005 || sdf.a < cone_d * 1.40) {
            vec4 rad = h1_sample_radiance(tex_rad, p, rad_origins);
            vec3 geo_tinted = rad.rgb * mix(vec3(1.0), sdf.rgb * 1.65, 0.70);
            float lum = dot(geo_tinted, vec3(0.2126, 0.7152, 0.0722));
            float emit_a = clamp(lum * 0.08, 0.0, 0.35) * prox;
            float occ_proxy = 1.0 - smoothstep(0.15 * vox_s, 0.90 * vox_s, sdf.a);
            float sample_alpha = clamp(max(emit_a, prox * max(occ_proxy, 0.75)), 0.0, 0.95);
            float weight = (1.0 - accum_a) * sample_alpha;
            accum_rgb += geo_tinted * weight;
            accum_a += weight;
            if (accum_a > 0.92) break;
        }
        float advance = max(sdf.a * 0.95, cone_d * 0.45);
        t += clamp(advance, max(vox_s * 0.50, 0.15), 8.0);
    }
    return vec4(accum_rgb, clamp(accum_a, 0.0, 1.0));
}

vec4 h1_trace_diffuse_cone(sampler2D tex_sdf, sampler2D tex_rad, vec3 ro, vec3 rd, float cone_tan, vec4 sdf_origins[4], vec4 rad_origins[4]) {
    vec3 accum_rgb = vec3(0.0);
    float accum_a = 0.0;
    float t = 0.65;
    for (int i = 0; i < 3; ++i) {
        vec3 p = ro + rd * t;
        vec4 rad = h1_sample_radiance(tex_rad, p, rad_origins);
        vec4 sdf = h1_sample_geo_sdf(tex_sdf, p, sdf_origins);
        float vox_s = (t < 4.0) ? sdf_origins[0].w : (t < 16.0) ? sdf_origins[1].w : sdf_origins[2].w;
        float cone_d = max(vox_s, 2.0 * t * cone_tan);
        float prox = clamp(1.0 - sdf.a / max(cone_d * 0.85, 0.65 * vox_s), 0.0, 1.0);
        vec3 geo_tinted = rad.rgb * mix(vec3(1.0), sdf.rgb * 1.65, 0.70);
        float lum = dot(geo_tinted, vec3(0.2126, 0.7152, 0.0722));
        float emit_a = clamp(lum * 0.08, 0.0, 0.35) * prox;
        float occ_proxy = 1.0 - smoothstep(0.15 * vox_s, 0.90 * vox_s, sdf.a);
        float sample_alpha = clamp(max(emit_a, prox * max(occ_proxy, 0.65)), 0.0, 0.95);
        float weight = (1.0 - accum_a) * sample_alpha;
        accum_rgb += geo_tinted * weight;
        accum_a += weight;
        if (accum_a > 0.90) break;
        float advance = max(sdf.a * 0.85, cone_d * 0.65);
        t += clamp(advance, max(vox_s * 1.0, 0.5), 6.0);
    }
    return vec4(accum_rgb, clamp(accum_a, 0.0, 1.0));
}

#endif // CHIMERA_SDF_VOLUME_GLSL
