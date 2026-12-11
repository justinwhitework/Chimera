#ifndef CHIMERA_SDF_VOLUME_GLSL
#define CHIMERA_SDF_VOLUME_GLSL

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

#endif // CHIMERA_SDF_VOLUME_GLSL
