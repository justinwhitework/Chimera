#version 140

in vec2 var_texcoord0;
out vec4 frag_color;

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"
#include "/chimera/shaders/include/lighting_common.glsl"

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

uniform u_shadow_res_ubo {
    vec4 u_rt_budget;     // x = ray_count, y = hiz_steps, z = sdf_steps, w = temporal_max_M
    vec4 u_shadow_params; // x = max_dist, y = step_size, z = thickness, w = cone_angle
};

uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_hiz;
uniform sampler2D tex_prev_shadow_res;
uniform sampler2D tex_sdf_baked;
uniform sampler2D tex_sdf_dyn;

void build_basis(vec3 n, out vec3 t, out vec3 b) {
    vec3 up = abs(n.y) < 0.999 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    t = normalize(cross(up, n));
    b = cross(n, t);
}

float trace_hiz_shadow(vec3 ro_world, vec3 rd_world, int hiz_steps, float step_size, float thickness, float max_dist) {
    vec3 ro_view = (u_mtx_view * vec4(ro_world, 1.0)).xyz;
    vec3 rd_view = normalize((u_mtx_view * vec4(rd_world, 0.0)).xyz);

    float t = step_size;
    float ss_max = min(max_dist, 16.0);
    for (int i = 0; i < 16; i++) {
        if (i >= hiz_steps || t > ss_max) break;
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
                if (ray_d > scene_d + 0.03 && ray_d < scene_d + eff_thick) {
                    return 0.0;
                }
            }
        }

        t += step_size * (1.0 + float(i) * 0.30);
    }
    return 1.0;
}

void main() {
    vec2 uv = var_texcoord0;
    float raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    if (raw_d >= 0.9999) {
        frag_color = vec4(1.0, 1.0, 0.0, 0.0);
        return;
    }

    vec4 norm_motion = textureLod(tex_gbuffer_normal, uv, 0.0);
    vec3 N = oct_decode(norm_motion.rg);
    vec4 pos_depth = textureLod(tex_gbuffer_pos, uv, 0.0);
    vec3 world_pos = pos_depth.rgb;
    float lin_depth = pos_depth.a > 0.0 ? pos_depth.a : linearize_depth(raw_d, u_proj_params);

    float sun_len = length(u_sun_dir.xyz);
    if (sun_len < 0.0001 || u_sun_color.a <= 0.0) {
        frag_color = vec4(1.0, 1.0, 1.0, lin_depth);
        return;
    }

    vec3 L_sun = -u_sun_dir.xyz / sun_len;
    float NdotL = dot(N, L_sun);

    int ray_count = clamp(int(u_rt_budget.x + 0.5), 1, 4);
    int hiz_steps = clamp(int(u_rt_budget.y + 0.5), 1, 16);
    int sdf_steps = clamp(int(u_rt_budget.z + 0.5), 1, 16);
    float temporal_max_M = max(u_rt_budget.w, 1.0);

    float max_dist = max(u_shadow_params.x, 1.0);
    float step_size = max(u_shadow_params.y, 0.02);
    float thickness = max(u_shadow_params.z, 0.05);
    float cone_angle = max(u_shadow_params.w > 0.0 ? u_shadow_params.w : u_sun_dir.w, 0.005);

    float curr_vis = 0.0;
    if (NdotL > 0.0) {
        vec3 T, B;
        build_basis(L_sun, T, B);
        vec3 ray_origin = world_pos + N * max(0.03, lin_depth * 0.003);

        float vis_sum = 0.0;
        for (int r = 0; r < 4; r++) {
            if (r >= ray_count) break;
            float j1 = ign(gl_FragCoord.xy + vec2(float(r) * 17.0, u_frame_params.x * 7.0));
            float j2 = hash13(vec3(gl_FragCoord.xy, u_frame_params.x * 11.3 + float(r) * 29.1));
            float phi = 2.0 * CHIMERA_PI * j1;
            float rad = cone_angle * sqrt(j2);
            vec3 rd = normalize(L_sun + (T * cos(phi) + B * sin(phi)) * rad);

            float ss_vis = trace_hiz_shadow(ray_origin, rd, hiz_steps, step_size, thickness, max_dist);
            float ray_vis = ss_vis;
            if (ss_vis > 0.001) {
                float sdf_vis = trace_sdf_cone_shadow(
                    tex_sdf_baked, tex_sdf_dyn,
                    ray_origin, rd, 0.10, max_dist, sdf_steps, cone_angle
                );
                ray_vis = min(ss_vis, sdf_vis);
            }
            vis_sum += ray_vis;
        }
        curr_vis = vis_sum / float(ray_count);
    }

    // Reproject via G-Buffer COLOR1.ba motion vectors (fallback to u_mtx_prev_view_proj)
    vec2 motion = norm_motion.ba;
    vec2 prev_uv;
    if (dot(motion, motion) >= 1e-10) {
        prev_uv = uv - motion;
    } else {
        vec4 prev_clip = u_mtx_prev_view_proj * vec4(world_pos, 1.0);
        prev_uv = (prev_clip.xy / max(prev_clip.w, 0.0001)) * 0.5 + 0.5;
    }

    float out_vis = curr_vis;
    float M_curr = float(ray_count);
    float M_new = min(M_curr, temporal_max_M);

    if (prev_uv.x >= 0.0 && prev_uv.x <= 1.0 && prev_uv.y >= 0.0 && prev_uv.y <= 1.0) {
        vec4 prev_res = textureLod(tex_prev_shadow_res, prev_uv, 0.0);
        float prev_M = prev_res.b;
        float prev_depth = prev_res.a;
        bool depth_ok = (prev_M > 0.0) && (abs(prev_depth - lin_depth) / max(lin_depth, 0.1) < 0.12);
        if (depth_ok) {
            float M_prev = min(prev_M, temporal_max_M);
            M_new = min(M_prev + M_curr, temporal_max_M);
            float alpha = clamp(M_curr / max(M_new, 1.0), 0.04, 1.0);
            out_vis = mix(prev_res.r, curr_vis, alpha);
        }
    }

    // R = reservoir visibility, G = weight sum, B = M sample count, A = linear depth for disocclusion
    frag_color = vec4(clamp(out_vis, 0.0, 1.0), M_new, M_new, lin_depth);
}
