#version 140

in vec2 var_texcoord0;
out vec4 frag_color;

#include "/chimera/shaders/include/common.glsl"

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

uniform u_ssr_reservoir_ubo {
    vec4 u_ssr_budget; // x = max_roughness, y = mirror_steps, z = glossy_steps, w = checkerboard_mode (0/1)
    vec4 u_ssr_params; // x = strength, y = step_size, z = thickness, w = temporal_max_M
};

uniform sampler2D tex_gbuffer_albedo;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_pbr;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_hiz;
uniform sampler2D tex_prev_reservoir;

void build_basis(vec3 n, out vec3 t, out vec3 b) {
    vec3 up = abs(n.y) < 0.999 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    t = normalize(cross(up, n));
    b = cross(n, t);
}

void main() {
    vec2 uv = var_texcoord0;
    float raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    if (raw_d >= 0.9999) {
        frag_color = vec4(0.0, 0.0, -2.0, 0.0);
        return;
    }

    vec4 albedo_id = textureLod(tex_gbuffer_albedo, uv, 0.0);
    int shading_id = unpack_shading_id(albedo_id.a);
    vec4 pbr = textureLod(tex_gbuffer_pbr, uv, 0.0);
    float roughness = clamp(pbr.g, 0.04, 1.0);
    float max_roughness = u_ssr_budget.x;

    if (roughness > max_roughness || shading_id == 4) {
        frag_color = vec4(0.0, 0.0, -2.0, 0.0);
        return;
    }

    bool is_glossy = (roughness >= 0.15);
    bool checker_en = (u_ssr_budget.w > 0.5);
    if (checker_en && is_glossy) {
        float parity = mod(floor(gl_FragCoord.x) + floor(gl_FragCoord.y) + floor(u_frame_params.x + 0.5), 2.0);
        if (parity > 0.5) {
            frag_color = vec4(0.0, 0.0, -1.0, 0.0);
            return;
        }
    }

    vec4 norm_motion = textureLod(tex_gbuffer_normal, uv, 0.0);
    vec3 N = oct_decode(norm_motion.rg);
    vec4 pos_depth = textureLod(tex_gbuffer_pos, uv, 0.0);
    vec3 world_pos = pos_depth.rgb;
    float lin_depth = pos_depth.a > 0.0 ? pos_depth.a : linearize_depth(raw_d, u_proj_params);
    vec3 V = normalize(u_camera_pos.xyz - world_pos);

    vec3 R;
    if (is_glossy) {
        vec3 T, B;
        build_basis(N, T, B);
        float a = roughness * roughness;
        float xi1 = ign(gl_FragCoord.xy + vec2(u_frame_params.x * 7.3, 13.1));
        float xi2 = hash13(vec3(gl_FragCoord.xy, u_frame_params.x * 11.9));
        float phi = 2.0 * CHIMERA_PI * xi1;
        float cos_theta = sqrt((1.0 - xi2) / max(1.0 + (a * a - 1.0) * xi2, 1e-4));
        float sin_theta = sqrt(max(1.0 - cos_theta * cos_theta, 0.0));
        vec3 H = normalize(T * (cos(phi) * sin_theta) + B * (sin(phi) * sin_theta) + N * cos_theta);
        R = reflect(-V, H);
        if (dot(R, N) <= 0.0) {
            R = reflect(-V, N);
        }
    } else {
        R = reflect(-V, N);
    }

    int steps = is_glossy
        ? clamp(int(u_ssr_budget.z + 0.5), 1, 64)
        : clamp(int(u_ssr_budget.y + 0.5), 1, 64);
    float step_size = max(u_ssr_params.y, 0.04);
    float thickness = max(u_ssr_params.z, 0.05);
    float temporal_max_M = max(u_ssr_params.w, 1.0);

    vec3 ro_world = world_pos + N * max(0.03, lin_depth * 0.002);
    vec3 ro_view = (u_mtx_view * vec4(ro_world, 1.0)).xyz;
    vec3 rd_view = normalize((u_mtx_view * vec4(R, 0.0)).xyz);

    bool hit_found = false;
    vec2 hit_uv = vec2(0.0);
    float hit_dist = 0.0;

    float prev_t = 0.0;
    float t = step_size;
    for (int i = 0; i < 64; i++) {
        if (i >= steps) break;
        vec3 p_view = ro_view + rd_view * t;
        if (p_view.z >= -u_screen_params.z) break;

        vec2 ray_uv = project_to_uv(p_view, u_proj_params);
        if (ray_uv.x <= 0.001 || ray_uv.x >= 0.999 || ray_uv.y <= 0.001 || ray_uv.y >= 0.999) {
            break;
        }

        float ray_d = -p_view.z;
        float hiz_min_raw = textureLod(tex_hiz, ray_uv, 0.0).r;
        float hiz_min_d = linearize_depth(hiz_min_raw, u_proj_params);

        if (ray_d > hiz_min_d) {
            float fine_raw = textureLod(tex_gbuffer_depth, ray_uv, 0.0).r;
            if (fine_raw < 0.9999) {
                float scene_d = linearize_depth(fine_raw, u_proj_params);
                float eff_thick = thickness * (1.0 + t * 0.12);
                if (ray_d > scene_d + 0.02 && ray_d < scene_d + eff_thick) {
                    // 3-step binary refinement
                    float lo = prev_t;
                    float hi = t;
                    vec2 best_uv = ray_uv;
                    float best_t = t;
                    for (int b = 0; b < 3; b++) {
                        float mid = 0.5 * (lo + hi);
                        vec3 mid_view = ro_view + rd_view * mid;
                        vec2 mid_uv = project_to_uv(mid_view, u_proj_params);
                        float mid_raw = textureLod(tex_gbuffer_depth, clamp(mid_uv, vec2(0.001), vec2(0.999)), 0.0).r;
                        float mid_scene_d = linearize_depth(mid_raw, u_proj_params);
                        if (-mid_view.z > mid_scene_d) {
                            hi = mid;
                            best_uv = mid_uv;
                            best_t = mid;
                        } else {
                            lo = mid;
                        }
                    }

                    vec3 hit_N = oct_decode(textureLod(tex_gbuffer_normal, clamp(best_uv, vec2(0.001), vec2(0.999)), 0.0).rg);
                    if (dot(hit_N, -R) > -0.25) {
                        hit_found = true;
                        hit_uv = best_uv;
                        hit_dist = max(best_t, 0.01);
                    }
                    break;
                }
            }
        }

        prev_t = t;
        t += step_size * (1.0 + float(i) * 0.15);
    }

    // Temporal reuse using G-Buffer COLOR1.ba motion vectors (with fallback to prev_view_proj)
    vec2 motion = norm_motion.ba;
    vec2 prev_uv;
    if (dot(motion, motion) >= 1e-10) {
        prev_uv = uv - motion;
    } else {
        vec4 prev_clip = u_mtx_prev_view_proj * vec4(world_pos, 1.0);
        prev_uv = (prev_clip.xy / max(prev_clip.w, 0.0001)) * 0.5 + 0.5;
    }

    vec4 out_res = hit_found ? vec4(hit_uv, hit_dist, 1.0) : vec4(0.0, 0.0, 0.0, 1.0);

    if (prev_uv.x >= 0.0 && prev_uv.x <= 1.0 && prev_uv.y >= 0.0 && prev_uv.y <= 1.0) {
        vec4 prev_res = textureLod(tex_prev_reservoir, prev_uv, 0.0);
        if (prev_res.w > 0.0 && prev_res.z >= 0.0) {
            float M_prev = min(prev_res.w, temporal_max_M);
            float M_new = min(M_prev + 1.0, temporal_max_M);

            if (hit_found) {
                // Mirror surfaces prefer fresh hit to avoid ghosting; glossy uses RIS reuse
                if (is_glossy && prev_res.z > 0.0) {
                    float rnd = hash13(vec3(gl_FragCoord.xy, u_frame_params.x * 17.7));
                    float keep_new_prob = 1.0 / max(M_new * 0.5, 1.0);
                    out_res = (rnd < keep_new_prob)
                        ? vec4(hit_uv, hit_dist, M_new)
                        : vec4(prev_res.xy, prev_res.z, M_new);
                } else {
                    out_res = vec4(hit_uv, hit_dist, M_new);
                }
            } else if (is_glossy && prev_res.z > 0.0) {
                out_res = vec4(prev_res.xy, prev_res.z, min(M_prev * 0.85, temporal_max_M));
            } else {
                out_res = vec4(0.0, 0.0, 0.0, M_new);
            }
        }
    }

    frag_color = out_res;
}
