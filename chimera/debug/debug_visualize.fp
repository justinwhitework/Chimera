#version 140

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_lit;
uniform sampler2D tex_debug_a;
uniform sampler2D tex_debug_b;
uniform sampler2D tex_sdf_baked;
uniform sampler2D tex_sdf_dyn;
uniform sampler2D tex_light_probes;
uniform sampler2D tex_voxel_rad;

uniform chimera_camera_ubo {
    vec4 u_camera_pos;
    vec4 u_screen_params;
    vec4 u_proj_params;
    vec4 u_frame_params;
    mat4 u_mtx_view;
    mat4 u_mtx_inv_view;
    mat4 u_mtx_view_proj;
    mat4 u_mtx_prev_view_proj;
};

uniform debug_params_ubo {
    vec4 u_debug_params; // x = mode (0..15), y = cascade_idx (0..7), z = exposure, w = gamma
};

bool dbg_ray_box(vec3 ro, vec3 rd, vec3 bmin, vec3 bmax, out float t_near, out float t_far) {
    vec3 inv_rd = 1.0 / (rd + sign(rd) * 1e-6 + vec3(1e-7));
    vec3 t0 = (bmin - ro) * inv_rd;
    vec3 t1 = (bmax - ro) * inv_rd;
    vec3 tmin = min(t0, t1);
    vec3 tmax = max(t0, t1);
    t_near = max(max(tmin.x, tmin.y), tmin.z);
    t_far = min(min(tmax.x, tmax.y), tmax.z);
    return t_far > max(t_near, 0.0);
}

vec3 colorize_shading_id(int id) {
    if (id == 0) return vec3(0.25, 0.65, 1.00); // Stylized PBR + Halftone
    if (id == 1) return vec3(0.25, 0.85, 0.45); // Standard PBR
    if (id == 2) return vec3(0.95, 0.75, 0.20); // Subsurface / Foliage
    if (id == 3) return vec3(0.85, 0.30, 0.90); // Clearcoat / Metal
    if (id == 4) return vec3(1.00, 0.30, 0.20); // Unlit Emissive
    float h = fract(float(id) * 0.61803398875);
    return clamp(abs(fract(h + vec3(0.0, 0.6667, 0.3333)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
}

vec3 compute_world_ray(vec2 uv) {
    vec2 ndc = uv * 2.0 - 1.0;
    vec3 view_dir = normalize(vec3(
        ndc.x / max(u_proj_params.x, 1e-4),
        ndc.y / max(u_proj_params.y, 1e-4),
        -1.0
    ));
    return normalize((u_mtx_inv_view * vec4(view_dir, 0.0)).xyz);
}

float sample_single_cascade(int cas, int dyn_idx, vec3 p) {
    if (cas == dyn_idx) {
        return sample_cascade_trilinear(tex_sdf_dyn, cas, p).r;
    }
    return sample_cascade_trilinear(tex_sdf_baked, cas, p).r;
}

vec3 estimate_cascade_normal(int cas, int dyn_idx, vec3 p, float eps) {
    vec2 e = vec2(eps, 0.0);
    float dx = sample_single_cascade(cas, dyn_idx, p + e.xyy) - sample_single_cascade(cas, dyn_idx, p - e.xyy);
    float dy = sample_single_cascade(cas, dyn_idx, p + e.yxy) - sample_single_cascade(cas, dyn_idx, p - e.yxy);
    float dz = sample_single_cascade(cas, dyn_idx, p + e.yyx) - sample_single_cascade(cas, dyn_idx, p - e.yyx);
    return normalize(vec3(dx, dy, dz) + vec3(1e-6));
}

void main() {
    vec2 uv = var_texcoord0;
    int mode = int(u_debug_params.x + 0.5);
    float exposure = max(u_debug_params.z, 0.001);
    float inv_gamma = 1.0 / max(u_debug_params.w, 0.1);

    // Keep unused samplers referenced so unit indices 0..6 never strip out
    float guard = (textureLod(tex_lit, uv, 0.0).a + textureLod(tex_debug_b, uv, 0.0).a) * 0.0;

    if (mode <= 0) {
        // Mode 0: Final passthrough
        out_color = textureLod(tex_lit, uv, 0.0);
        return;
    }

    vec4 da = textureLod(tex_debug_a, uv, 0.0);

    if (mode == 1) {
        // Mode 1: G-Buffer Albedo
        out_color = vec4(pow(clamp(da.rgb, 0.0, 1.0), vec3(inv_gamma)), 1.0);
        return;
    }
    if (mode == 2) {
        // Mode 2: Octahedral World Normals unpacked
        vec3 n = oct_decode(da.rg);
        out_color = vec4(n * 0.5 + 0.5 + guard, 1.0);
        return;
    }
    if (mode == 3) {
        // Mode 3: PBR ORM (R=AO, G=Roughness, B=Metallic)
        out_color = vec4(da.rgb + guard, 1.0);
        return;
    }
    if (mode == 4) {
        // Mode 4: Screen-Space Motion Vectors
        vec2 mv = da.ba;
        out_color = vec4(clamp(abs(mv) * 40.0, 0.0, 1.0), clamp(-mv.x - mv.y, 0.0, 1.0) * 16.0, 1.0);
        return;
    }
    if (mode == 5) {
        // Mode 5: Shading Model IDs colorized
        int id = unpack_shading_id(da.a);
        out_color = vec4(colorize_shading_id(id) + guard, 1.0);
        return;
    }
    if (mode == 6) {
        // Mode 6: Linear Depth
        float raw_d = da.r;
        if (raw_d >= 0.99999) {
            out_color = vec4(0.02, 0.02, 0.04, 1.0);
            return;
        }
        float lin_d = linearize_depth(raw_d, u_proj_params);
        float vis = 1.0 - exp(-lin_d * 0.04);
        out_color = vec4(vec3(vis), 1.0);
        return;
    }
    if (mode == 7) {
        // Mode 7: Hi-Z Min Depth
        float hiz_d = da.r;
        float lin_d = (hiz_d <= 1.0) ? linearize_depth(hiz_d, u_proj_params) : hiz_d;
        float vis = (hiz_d >= 0.99999 && hiz_d <= 1.0) ? 0.0 : (1.0 - exp(-lin_d * 0.04));
        out_color = vec4(vec3(vis, vis * 0.95, vis * 0.85), 1.0);
        return;
    }
    if (mode == 8) {
        // Mode 8: Shadows
        out_color = vec4(vec3(clamp(da.r, 0.0, 1.0)), 1.0);
        return;
    }
    if (mode == 9) {
        // Mode 9: Diffuse GI + SSAO
        vec3 gi_vis = (da.rgb * 0.85 + vec3(0.2)) * clamp(da.a, 0.0, 1.0) * exposure;
        out_color = vec4(pow(clamp(gi_vis / (vec3(1.0) + gi_vis), 0.0, 1.0), vec3(inv_gamma)), 1.0);
        return;
    }
    if (mode == 10) {
        // Mode 10: Reflections
        vec3 refl = max(da.rgb, vec3(0.0)) * exposure;
        out_color = vec4(pow(clamp(refl / (vec3(1.0) + refl), 0.0, 1.0), vec3(inv_gamma)), 1.0);
        return;
    }
    if (mode == 11) {
        // Mode 11: SVGF Shared Variance (R=sh, G=df, B=sp)
        out_color = vec4(clamp(da.rgb * 12.0, 0.0, 1.0), 1.0);
        return;
    }

    vec3 ro = u_camera_pos.xyz;
    vec3 rd = compute_world_ray(uv);

    if (mode == 12) {
        // Mode 12: 3D SDF Raycast for selectable cascade (0..7)
        int max_cas = int(clamp(u_sdf_meta.x - 0.5, 0.0, float(CHIMERA_MAX_SDF_CASCADES - 1)));
        int cas = int(clamp(u_debug_params.y + 0.5, 0.0, float(max_cas)));
        int dyn_idx = int(floor(u_sdf_meta.w + 0.5));

        vec3 bmin = u_sdf_bounds_min[cas].xyz;
        vec3 bmax = u_sdf_bounds_max[cas].xyz;
        float vs = max(u_sdf_bounds_min[cas].w, 0.02);

        float t_near, t_far;
        if (!dbg_ray_box(ro, rd, bmin, bmax, t_near, t_far)) {
            out_color = vec4(0.03, 0.03, 0.05 + guard, 1.0);
            return;
        }

        float t = max(t_near, 0.02);
        bool hit = false;
        vec3 hit_p = ro;
        for (int i = 0; i < 96; i++) {
            if (t > t_far) break;
            vec3 p = ro + rd * t;
            float d = sample_single_cascade(cas, dyn_idx, p);
            if (d < vs * 0.25) {
                hit = true;
                hit_p = p;
                break;
            }
            t += max(d * 0.85, vs * 0.35);
        }

        if (hit) {
            vec3 n = estimate_cascade_normal(cas, dyn_idx, hit_p, vs * 0.75);
            vec3 light_dir = normalize(vec3(0.45, 0.8, 0.35));
            float ndl = max(dot(n, light_dir), 0.15);
            vec3 grid = abs(fract(hit_p / vs) - 0.5);
            float line = smoothstep(0.42, 0.48, max(grid.x, max(grid.y, grid.z)));
            vec3 base_c = (n * 0.5 + 0.5) * ndl;
            base_c = mix(base_c, base_c * 0.65, line * 0.5);
            out_color = vec4(clamp(base_c, 0.0, 1.0), 1.0);
        } else {
            out_color = vec4(0.06, 0.09, 0.14, 1.0);
        }
        return;
    }

    if (mode == 13) {
        // Mode 13: 3D Lightfield (tex_light_probes) raycast/slice
        vec3 hit_p;
        if (trace_scene_sdf(tex_sdf_baked, tex_sdf_dyn, ro, rd, 0.05, max(u_sdf_meta.z, 16.0), 64, hit_p)) {
            vec3 lf = sample_lightfield(tex_light_probes, hit_p).rgb * exposure;
            out_color = vec4(pow(clamp(lf / (vec3(1.0) + lf), 0.0, 1.0), vec3(inv_gamma)), 1.0);
            return;
        }
        float t_near, t_far;
        if (dbg_ray_box(ro, rd, u_lum_bounds_min.xyz, u_lum_bounds_max.xyz, t_near, t_far)) {
            float t0 = max(t_near, 0.05);
            float step_len = max((t_far - t0) / 24.0, 0.1);
            vec3 accum = vec3(0.0);
            for (int i = 0; i < 24; i++) {
                vec3 p = ro + rd * (t0 + (float(i) + 0.5) * step_len);
                accum += sample_lightfield(tex_light_probes, p).rgb * (1.0 / 24.0);
            }
            accum *= exposure;
            out_color = vec4(pow(clamp(accum / (vec3(1.0) + accum), 0.0, 1.0), vec3(inv_gamma)), 1.0);
            return;
        }
        out_color = vec4(0.03, 0.03, 0.05 + guard, 1.0);
        return;
    }

    if (mode == 14) {
        // Mode 14: 3D Luminance Volume (tex_voxel_rad)
        float t_near, t_far;
        if (!dbg_ray_box(ro, rd, u_lum_bounds_min.xyz, u_lum_bounds_max.xyz, t_near, t_far)) {
            out_color = vec4(0.02, 0.02, 0.04 + guard, 1.0);
            return;
        }
        float t0 = max(t_near, 0.05);
        float step_len = max((t_far - t0) / 48.0, 0.05);
        vec3 accum = vec3(0.0);
        float trans = 1.0;
        for (int i = 0; i < 48; i++) {
            vec3 p = ro + rd * (t0 + (float(i) + 0.5) * step_len);
            vec4 rad = sample_lum_grid(tex_voxel_rad, p);
            float a = clamp(rad.a * 0.25, 0.0, 1.0);
            accum += trans * rad.rgb * a;
            trans *= (1.0 - a);
            if (trans < 0.02) break;
        }
        accum *= exposure;
        out_color = vec4(pow(clamp(accum / (vec3(1.0) + accum), 0.0, 1.0), vec3(inv_gamma)), 1.0);
        return;
    }

    // Mode 15: Filter Chain / Custom RT (tex_debug_a)
    vec3 custom_c = max(da.rgb, vec3(0.0)) * exposure;
    out_color = vec4(pow(clamp(custom_c / (vec3(1.0) + custom_c), 0.0, 1.0), vec3(inv_gamma)) + guard, 1.0);
}
