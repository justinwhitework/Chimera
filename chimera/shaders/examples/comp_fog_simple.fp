#version 140

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/transparent_common.glsl"

in vec3 var_world_pos;
in vec3 var_box_min;
in vec3 var_box_max;
in vec3 var_box_center;
in vec3 var_box_half;

out vec4 out_color;

// 0..3: Material texture slots
uniform sampler2D tex_albedo;
uniform sampler2D tex_orm;
uniform sampler2D tex_normal;
uniform sampler2D tex_mask;

// 4..10: Pass 4B pipeline buffer slots
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_lit_bg;
uniform sampler2D tex_light_probes;
uniform sampler2D tex_voxel_rad;
uniform sampler2D tex_sdf_baked;
uniform sampler2D tex_sdf_dyn;

uniform chimera_camera_ubo {
    vec4 u_camera_pos;        // xyz = camera world position, w = 1.0
    vec4 u_screen_params;     // x = 1/full_w, y = 1/full_h, z = near_z, w = far_z
    vec4 u_proj_params;       // x = P[0][0], y = P[1][1], z = P[2][2], w = P[3][2]
    vec4 u_frame_params;      // x = frame_index, y = time_sec, z = dt, w = profile_flags
    mat4 u_mtx_view;
    mat4 u_mtx_inv_view;
    mat4 u_mtx_view_proj;
    mat4 u_mtx_prev_view_proj;
};

uniform u_fog_simple_ubo {
    vec4 u_fog_color;         // rgb = fog color, a = density_scale
    vec4 u_fog_params;        // x = height_falloff, y = base_height, z = start_dist, w = max_opacity
};

void main() {
    vec2 screen_uv = gl_FragCoord.xy * u_screen_params.xy;
    vec3 ro = u_camera_pos.xyz;
    vec3 ray_vec = var_world_pos - ro;
    float ray_len = length(ray_vec);
    if (ray_len < 0.0001) {
        out_color = vec4(0.0);
        return;
    }
    vec3 rd = ray_vec / ray_len;

    float t_enter = 0.0;
    float t_exit = 0.0;
    if (!ray_box_intersect(ro, rd, var_box_min, var_box_max, t_enter, t_exit)) {
        out_color = vec4(0.0);
        return;
    }

    float raw_d = textureLod(tex_gbuffer_depth, screen_uv, 0.0).r;
    float scene_dist = (raw_d >= 0.9999)
        ? t_exit
        : length(reconstruct_view_pos(screen_uv, raw_d, u_proj_params));

    float t_min = 0.0;
    float t_max = 0.0;
    clip_depth_interval(t_enter, t_exit, scene_dist, t_min, t_max);

    float eff_t_min = max(t_min, max(u_fog_params.z, 0.0));
    if (t_max <= eff_t_min) {
        out_color = vec4(0.0);
        return;
    }

    vec3 entry_pos = ro + rd * eff_t_min;
    vec3 exit_pos = ro + rd * t_max;

    float transmittance = 1.0;
    vec4 analytic_params = vec4(u_fog_color.a, u_fog_params.x, u_fog_params.y, 0.0);
    vec3 inscatter = eval_analytic_height_fog(entry_pos, exit_pos, u_fog_color, analytic_params, transmittance);

    float raw_alpha = clamp(1.0 - transmittance, 0.0, 1.0);
    float max_opacity = clamp(u_fog_params.w, 0.0, 1.0);
    float alpha = min(raw_alpha, max_opacity);
    if (raw_alpha > 0.0001 && alpha < raw_alpha) {
        inscatter *= (alpha / raw_alpha);
    }

    out_color = vec4(inscatter, alpha);
}
