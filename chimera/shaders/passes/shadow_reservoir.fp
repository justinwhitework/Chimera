#version 140

#define CHIMERA_SKIP_SDF_UBO
#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"

in vec2 var_texcoord0;
out vec4 frag_color; // R = sun_vis, G = hit_dist_norm, B = weight_sum, A = linear_depth

uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_prev_shadow_res;
uniform sampler2D tex_sdf_dyn;

uniform u_shadow_res_ubo {
    mat4 u_mtx_view;
    mat4 u_mtx_view_proj;
    vec4 u_frame_params;  // x = frame_idx, y = time, z = dt, w = history_valid
    vec4 u_sun_dir;       // xyz = light travel dir, w = cone_angle
    vec4 u_h1_cascades[4];
    vec4 u_rt_budget;     // x = ray_count, y = hiz_steps, z = sdf_steps, w = temporal_max_M
    vec4 u_shadow_params; // x = max_dist, y = step_size, z = thickness, w = cone_angle
};

float trace_ssrt_shadow_ray(vec3 origin, vec3 world_pos, vec3 N, vec3 dir, float jitter, float max_sdf_dist, float cone_ang, out float hit_t) {
    hit_t = 1.0;
    float max_ss_dist = 2.8;
    float t = 0.05 + jitter * 0.08;
    float step_len = max(u_shadow_params.y, 0.25);
    bool ss_hit = false;
    bool went_offscreen = false;
    float ss_hit_t = max_ss_dist;
    float t_ss_end = t;
    float border_fade = 1.0;

    for (int i = 0; i < 6; ++i) {
        if (t > max_ss_dist) break;
        vec3 p = origin + dir * t;
        float clip_w;
        vec3 proj = project_world_to_uv(p, u_mtx_view_proj, clip_w);
        if (clip_w <= 0.0 || !uv_in_bounds(proj.xy)) {
            went_offscreen = true;
            border_fade = 0.0;
            t_ss_end = t;
            break;
        }

        float ray_depth = -(u_mtx_view * vec4(p, 1.0)).z;
        float scene_d = textureLod(tex_gbuffer_pos, proj.xy, 0.0).a;
        if (scene_d > 0.001) {
            float thickness = max(u_shadow_params.z, 0.30) + t * 0.06;
            float diff = ray_depth - scene_d;
            if (diff > 0.04 && diff < thickness) {
                vec2 edge = min(proj.xy, 1.0 - proj.xy);
                border_fade = smoothstep(0.0, 0.06, min(edge.x, edge.y));
                ss_hit = true;
                ss_hit_t = t;
                hit_t = clamp(t / max_ss_dist, 0.0, 1.0);
                break;
            }
        }
        t += step_len;
        step_len *= 1.25;
        t_ss_end = t;
    }

    float ss_vis = 1.0;
    if (ss_hit) {
        float range_fade = 1.0 - smoothstep(1.8, max_ss_dist, ss_hit_t);
        float penumbra = smoothstep(0.8, max_ss_dist, ss_hit_t) * 0.06;
        ss_vis = mix(1.0, penumbra, range_fade * border_fade);
    }

    if (!ss_hit || border_fade < 0.99 || ss_hit_t > 1.8) {
        float vox_w = u_h1_cascades[0].w;
        vec3 sdf_ro = world_pos + N * (0.85 * vox_w);
        float t_sdf_start = went_offscreen
            ? max(t_ss_end, 1.15 * vox_w)
            : max(min(t_ss_end, 2.2), 1.15 * vox_w);
        float sdf_vis = h1_trace_sdf_shadow(tex_sdf_dyn, sdf_ro, dir, t_sdf_start, max_sdf_dist, cone_ang * 1.5, u_h1_cascades);
        if (sdf_vis < ss_vis) {
            hit_t = min(hit_t, clamp(t_sdf_start / max_sdf_dist, 0.0, 1.0));
        }
        return min(ss_vis, sdf_vis);
    }

    return ss_vis;
}

void main() {
    vec4 g3 = textureLod(tex_gbuffer_pos, var_texcoord0, 0.0);
    float depth = g3.a;
    if (depth <= 0.001) {
        frag_color = vec4(1.0, 1.0, 1.0, 0.0);
        return;
    }

    vec4 g1 = textureLod(tex_gbuffer_normal, var_texcoord0, 0.0);
    vec3 N = oct_decode(g1.rg);
    vec2 velocity = g1.ba;
    vec3 world_pos = g3.rgb;

    float sun_len = length(u_sun_dir.xyz);
    if (sun_len < 0.0001) {
        frag_color = vec4(1.0, 1.0, 1.0, depth);
        return;
    }
    vec3 sun_dir = -u_sun_dir.xyz / sun_len;

    if (dot(N, sun_dir) <= 0.001) {
        frag_color = vec4(0.0, 0.0, 8.0, depth);
        return;
    }

    float frame = u_frame_params.x;
    mat3 sun_basis = build_onb(sun_dir);
    vec3 ray_origin = world_pos + N * (0.04 + depth * 0.004);
    float max_dist = max(u_shadow_params.x, 8.0);
    float cone_ang = max(u_shadow_params.w > 0.0 ? u_shadow_params.w : u_sun_dir.w, 0.02);
    float temp_cap = max(u_rt_budget.w, 1.0);
    int ray_count = clamp(int(u_rt_budget.x + 0.5), 1, 2);

    float vis_sum = 0.0;
    float dist_sum = 0.0;
    for (int r = 0; r < 2; ++r) {
        if (r >= ray_count) break;
        float j0 = ign(gl_FragCoord.xy + vec2(float(r) * 19.0, 0.0) + vec2(frame * 1.73, frame * 0.91));
        float j1 = hash12(gl_FragCoord.xy + vec2(frame * 3.17 + float(r) * 7.0, 29.3));
        float angle = j1 * 6.2831853;
        float rad = sqrt(j0) * cone_ang;
        vec3 jittered_dir = normalize(sun_basis * vec3(cos(angle) * rad, sin(angle) * rad, 1.0));
        float rd_dist;
        vis_sum += trace_ssrt_shadow_ray(ray_origin, world_pos, N, jittered_dir, j0, max_dist, cone_ang, rd_dist);
        dist_sum += rd_dist;
    }

    float curr_vis = vis_sum / float(ray_count);
    float curr_dist = dist_sum / float(ray_count);
    float curr_w = float(ray_count);

    if (u_frame_params.w > 0.5) {
        vec2 prev_uv = var_texcoord0 - velocity;
        if (uv_in_bounds(prev_uv)) {
            vec4 prev = textureLod(tex_prev_shadow_res, prev_uv, 0.0);
            float prev_depth = prev.a;
            float rel_depth = abs(depth - prev_depth) / max(depth, 0.5);
            if (prev_depth > 0.001 && rel_depth < 0.08) {
                float prev_w = min(prev.b, temp_cap);
                float total_w = prev_w + curr_w;
                curr_vis = (prev.r * prev_w + curr_vis * curr_w) / total_w;
                curr_dist = (prev.g * prev_w + curr_dist * curr_w) / total_w;
                curr_w = total_w;
            }
        }
    }

    frag_color = vec4(curr_vis, curr_dist, curr_w, depth);
}
