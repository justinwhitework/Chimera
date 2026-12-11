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

uniform u_diffuse_gi_ubo {
    vec4 u_ao_params; // x = ao_strength, y = ao_radius, z = ao_bias, w = ao_max_dist
    vec4 u_gi_params; // x = gi_strength, y = gi_radius, z = gi_max_dist, w = ray_count
};

uniform sampler2D tex_gbuffer_albedo;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_pbr;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_voxel_rad;
uniform sampler2D tex_light_probes;

void build_basis(vec3 n, out vec3 t, out vec3 b) {
    vec3 up = abs(n.y) < 0.999 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    t = normalize(cross(up, n));
    b = cross(n, t);
}

void main() {
    vec2 uv = var_texcoord0;
    float raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    if (raw_d >= 0.9999) {
        frag_color = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }

    vec3 center_albedo = textureLod(tex_gbuffer_albedo, uv, 0.0).rgb;
    vec3 center_pbr = textureLod(tex_gbuffer_pbr, uv, 0.0).rgb;
    vec3 N = oct_decode(textureLod(tex_gbuffer_normal, uv, 0.0).rg);
    vec4 pos_depth = textureLod(tex_gbuffer_pos, uv, 0.0);
    vec3 world_pos = pos_depth.rgb;
    float lin_depth = pos_depth.a > 0.0 ? pos_depth.a : linearize_depth(raw_d, u_proj_params);

    vec3 T, B;
    build_basis(N, T, B);

    float ao_strength = u_ao_params.x;
    float ao_radius = max(u_ao_params.y, 0.10);
    float ao_bias = max(u_ao_params.z, 0.005);
    float ao_max_dist = max(u_ao_params.w, ao_radius);

    float gi_strength = u_gi_params.x;
    float gi_radius = max(u_gi_params.y, 0.25);
    float gi_max_dist = max(u_gi_params.z, gi_radius);
    int ray_count = clamp(int(u_gi_params.w + 0.5), 1, 8);

    float sun_len = length(u_sun_dir.xyz);
    vec3 L_sun = (sun_len > 0.0001) ? (-u_sun_dir.xyz / sun_len) : vec3(0.0, 1.0, 0.0);

    float ao_sum = 0.0;
    vec3 gi_sum = vec3(0.0);

    for (int r = 0; r < 8; r++) {
        if (r >= ray_count) break;

        float u1 = fract(ign(gl_FragCoord.xy + vec2(float(r) * 11.3, u_frame_params.x * 5.7)) + (float(r) + 0.5) / float(ray_count));
        float u2 = hash13(vec3(gl_FragCoord.xy, u_frame_params.x * 3.1 + float(r) * 19.7));
        float phi = 2.0 * CHIMERA_PI * u1;
        float r_xy = sqrt(u2);
        float z_local = sqrt(max(1.0 - u2, 0.0));
        vec3 rd_world = normalize(T * (cos(phi) * r_xy) + B * (sin(phi) * r_xy) + N * z_local);

        // SSAO check along hemisphere ray
        float ray_occ = 0.0;
        for (int a_step = 0; a_step < 3; a_step++) {
            float t_ao = ao_radius * (0.25 + 0.35 * float(a_step));
            vec3 p_ao_view = (u_mtx_view * vec4(world_pos + rd_world * t_ao, 1.0)).xyz;
            if (p_ao_view.z >= -u_screen_params.z) continue;
            vec2 s_uv = project_to_uv(p_ao_view, u_proj_params);
            if (s_uv.x <= 0.001 || s_uv.x >= 0.999 || s_uv.y <= 0.001 || s_uv.y >= 0.999) continue;

            float s_raw_d = textureLod(tex_gbuffer_depth, s_uv, 0.0).r;
            if (s_raw_d >= 0.9999) continue;

            float s_lin_d = linearize_depth(s_raw_d, u_proj_params);
            float ray_lin_d = -p_ao_view.z;
            if (ray_lin_d > s_lin_d + ao_bias && (ray_lin_d - s_lin_d) < ao_max_dist) {
                float range_check = smoothstep(0.0, 1.0, ao_radius / max(abs(lin_depth - s_lin_d), 0.01));
                ray_occ = max(ray_occ, range_check);
            }
        }
        ao_sum += ray_occ;

        // 1-bounce SSGI raymarch with Luminance SDF / Lightfield fallback
        bool hit_ss = false;
        vec3 ray_gi = vec3(0.0);
        vec3 ro_gi = world_pos + N * max(0.04, lin_depth * 0.003);

        for (int s = 0; s < 6; s++) {
            float frac = (float(s) + 0.6) / 6.0;
            float t_gi = mix(gi_radius * 0.2, gi_max_dist, frac * frac);
            vec3 p_gi_view = (u_mtx_view * vec4(ro_gi + rd_world * t_gi, 1.0)).xyz;
            if (p_gi_view.z >= -u_screen_params.z) break;

            vec2 s_uv = project_to_uv(p_gi_view, u_proj_params);
            if (s_uv.x <= 0.001 || s_uv.x >= 0.999 || s_uv.y <= 0.001 || s_uv.y >= 0.999) break;

            float hit_raw_d = textureLod(tex_gbuffer_depth, s_uv, 0.0).r;
            if (hit_raw_d >= 0.9999) continue;

            float hit_lin_d = linearize_depth(hit_raw_d, u_proj_params);
            float ray_lin_d = -p_gi_view.z;
            if (ray_lin_d > hit_lin_d + 0.04 && (ray_lin_d - hit_lin_d) < gi_radius) {
                vec3 hit_N = oct_decode(textureLod(tex_gbuffer_normal, s_uv, 0.0).rg);
                if (dot(hit_N, -rd_world) > -0.25) {
                    vec3 hit_albedo = textureLod(tex_gbuffer_albedo, s_uv, 0.0).rgb;
                    vec4 hit_pbr = textureLod(tex_gbuffer_pbr, s_uv, 0.0);
                    vec3 hit_pos = textureLod(tex_gbuffer_pos, s_uv, 0.0).rgb;

                    float sun_ndotl = max(dot(hit_N, L_sun), 0.0);
                    vec3 sun_bounce = u_sun_color.rgb * u_sun_color.a * sun_ndotl * CHIMERA_INV_PI;
                    vec3 multi_bounce = sample_luminance_sdf(tex_voxel_rad, tex_light_probes, hit_pos + hit_N * 0.35).rgb;
                    ray_gi = hit_albedo * (sun_bounce + multi_bounce) + hit_albedo * (hit_pbr.a * 3.0);
                    hit_ss = true;
                    break;
                }
            }
        }

        if (!hit_ss) {
            vec3 probe_pos = world_pos + rd_world * (gi_radius * 0.85);
            vec3 lum_fb = sample_luminance_sdf(tex_voxel_rad, tex_light_probes, probe_pos).rgb;
            vec3 sky_fb = eval_hemisphere_sky(rd_world) * 0.25;
            ray_gi = lum_fb + sky_fb * (1.0 - ray_occ * 0.5);
        }

        gi_sum += ray_gi;
    }

    float ao = clamp(1.0 - (ao_sum / float(ray_count)) * ao_strength, 0.0, 1.0);
    // Keep center_albedo/center_pbr subtly bounded so inputs remain valid and energy-conserving
    float rough_tint = mix(1.0, 0.92, center_pbr.g * 0.25);
    vec3 gi = (gi_sum / float(ray_count)) * gi_strength * rough_tint * max(vec3(0.0), mix(vec3(1.0), center_albedo, 0.0));

    frag_color = vec4(max(gi, vec3(0.0)), ao);
}
