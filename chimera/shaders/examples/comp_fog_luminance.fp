#version 140

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"
#include "/chimera/shaders/include/lighting_common.glsl"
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

uniform u_fog_vol_ubo {
    vec4 u_fog_color;         // rgb = fog tint, a = albedo_boost
    vec4 u_fog_vol_params;    // x = density, y = height_falloff, z = hg_anisotropy, w = step_count
    vec4 u_fog_noise;         // x = noise_scale, y = wind_speed, z = edge_softness, w = time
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

    float march_len = t_max - t_min;
    if (march_len <= 0.001 || u_fog_vol_params.x <= 0.0001) {
        out_color = vec4(0.0);
        return;
    }

    int steps = int(clamp(u_fog_vol_params.w + 0.5, 4.0, 24.0));
    float dt = march_len / float(steps);
    float jitter = fract(ign(gl_FragCoord.xy) + u_frame_params.x * 0.61803398875);

    float anim_time = (abs(u_fog_noise.w) > 0.0001) ? u_fog_noise.w : u_frame_params.y;
    vec3 wind_offset = vec3(anim_time * u_fog_noise.y, anim_time * u_fog_noise.y * 0.25, anim_time * u_fog_noise.y * 0.6);

    float sun_len = length(u_sun_dir.xyz);
    bool has_sun = (sun_len > 0.0001 && u_sun_color.a > 0.0);
    vec3 L_sun = has_sun ? (-u_sun_dir.xyz / sun_len) : vec3(0.0, 1.0, 0.0);
    float hg_g = clamp(u_fog_vol_params.z, -0.9, 0.9);
    float hg_phase = has_sun ? (henyey_greenstein(dot(rd, L_sun), hg_g) * 4.0 * CHIMERA_PI) : 0.0;
    vec3 sun_rad = has_sun ? (u_sun_color.rgb * u_sun_color.a * hg_phase) : vec3(0.0);

    vec3 fog_albedo = u_fog_color.rgb * max(u_fog_color.a, 0.0);
    float base_density = max(u_fog_vol_params.x, 0.0);
    float height_falloff = max(u_fog_vol_params.y, 0.0);
    float noise_scale = max(u_fog_noise.x, 0.0);
    float edge_soft = max(u_fog_noise.z, 0.001);

    vec3 accum_radiance = vec3(0.0);
    float transmittance = 1.0;

    for (int i = 0; i < 24; i++) {
        if (i >= steps || transmittance < 0.01) break;

        float t = t_min + (float(i) + jitter) * dt;
        vec3 p = ro + rd * t;

        // Soft box boundary fade
        vec3 rel = abs(p - var_box_center) / max(var_box_half, vec3(0.001));
        float edge_dist = 1.0 - max(rel.x, max(rel.y, rel.z));
        float edge_fade = smoothstep(0.0, edge_soft, edge_dist);
        if (edge_fade <= 0.001) continue;

        // Carve/modulate around SDF geometry when inside SDF cascade bounds
        bool in_sdf = scene_sdf_in_outer_bounds(p);
        float sdf_fade = 1.0;
        if (in_sdf) {
            float d_sdf = sample_scene_sdf(tex_sdf_baked, tex_sdf_dyn, p);
            sdf_fade = smoothstep(-0.05, 0.35, d_sdf);
            if (sdf_fade <= 0.001) continue;
        }

        // Height falloff relative to volume bottom
        float height_rel = max(p.y - var_box_min.y, 0.0);
        float height_atten = exp(-height_falloff * height_rel);

        // Optional animated 3D FBM density modulation
        float noise_mul = 1.0;
        if (noise_scale > 0.0001) {
            float n = fbm3d(p * noise_scale + wind_offset);
            noise_mul = smoothstep(0.20, 0.85, n);
        }

        float sigma_t = base_density * edge_fade * height_atten * noise_mul * sdf_fade;
        if (sigma_t <= 0.0001) continue;

        // Volumetric irradiance: 3D Luminance SDF with automatic 3D Lightfield fallback
        vec3 lum_irr = sample_luminance_sdf(tex_voxel_rad, tex_light_probes, p).rgb;

        // Sun in-scattering with Henyey-Greenstein phase + 2-tap directional SDF shadow probe
        vec3 direct_sun = vec3(0.0);
        if (has_sun) {
            float sun_vis = 1.0;
            if (in_sdf) {
                float d1 = sample_scene_sdf(tex_sdf_baked, tex_sdf_dyn, p + L_sun * 1.5);
                float d2 = sample_scene_sdf(tex_sdf_baked, tex_sdf_dyn, p + L_sun * 4.5);
                float vis1 = smoothstep(0.0, 0.55, d1);
                float vis2 = smoothstep(0.0, 1.35, d2);
                sun_vis = min(vis1, vis2);
            }
            direct_sun = sun_rad * sun_vis;
        }

        vec3 total_light = lum_irr + direct_sun;
        float step_trans = exp(-sigma_t * dt);

        accum_radiance += transmittance * fog_albedo * total_light * (1.0 - step_trans);
        transmittance *= step_trans;
    }

    float alpha = clamp(1.0 - transmittance, 0.0, 1.0);
    out_color = vec4(accum_radiance, alpha);
}
