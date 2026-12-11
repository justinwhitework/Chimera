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

uniform u_reflections_ubo {
    vec4 u_ssr_params; // x = strength, y = fresnel_pow, z = spatial_radius_px, w = max_roughness
};

uniform sampler2D tex_gbuffer_albedo;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_pbr;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_reservoir;
uniform sampler2D tex_sdf_baked;
uniform sampler2D tex_sdf_dyn;
uniform sampler2D tex_voxel_rad;
uniform sampler2D tex_light_probes;

const vec2 CARDINAL_4[4] = vec2[4](
    vec2(-1.0,  0.0),
    vec2( 1.0,  0.0),
    vec2( 0.0, -1.0),
    vec2( 0.0,  1.0)
);

const vec2 SPATIAL_4[4] = vec2[4](
    vec2(-0.866, -0.500),
    vec2( 0.866, -0.500),
    vec2(-0.500,  0.866),
    vec2( 0.500,  0.866)
);

vec3 shade_ss_hit(vec2 hit_uv, out float edge_fade) {
    vec2 suv = clamp(hit_uv, vec2(0.001), vec2(0.999));
    edge_fade = smoothstep(0.0, 0.06, hit_uv.x)
              * smoothstep(1.0, 0.94, hit_uv.x)
              * smoothstep(0.0, 0.06, hit_uv.y)
              * smoothstep(1.0, 0.94, hit_uv.y);

    vec4 hit_alb = textureLod(tex_gbuffer_albedo, suv, 0.0);
    vec4 hit_pbr = textureLod(tex_gbuffer_pbr, suv, 0.0);
    vec3 hit_N = oct_decode(textureLod(tex_gbuffer_normal, suv, 0.0).rg);
    vec3 hit_pos = textureLod(tex_gbuffer_pos, suv, 0.0).rgb;
    vec3 hit_V = normalize(u_camera_pos.xyz - hit_pos);

    if (unpack_shading_id(hit_alb.a) == 4) {
        return hit_alb.rgb * max(1.0, 1.0 + hit_pbr.a * 7.0);
    }

    float sun_vis = 1.0;
    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L_sun = -u_sun_dir.xyz / sun_len;
        if (dot(hit_N, L_sun) > 0.0) {
            sun_vis = trace_sdf_cone_shadow(tex_sdf_baked, tex_sdf_dyn, hit_pos + hit_N * 0.08, L_sun, 0.12, 16.0, 6, 0.04);
        } else {
            sun_vis = 0.0;
        }
    }

    DirectLightResult direct = eval_pbr_direct(hit_pos, hit_N, hit_V, hit_alb.rgb, hit_pbr.g, hit_pbr.b, sun_vis);
    vec3 indirect = hit_alb.rgb * (1.0 - hit_pbr.b) * sample_luminance_sdf(tex_voxel_rad, tex_light_probes, hit_pos + hit_N * 0.25).rgb;
    vec3 emissive = hit_alb.rgb * (hit_pbr.a * 4.0);
    return direct.total + indirect + emissive;
}

vec3 eval_offscreen_reflection(vec3 world_pos, vec3 N, vec3 R) {
    vec3 sdf_hit_pos;
    vec3 ro = world_pos + N * 0.10;
    if (trace_scene_sdf(tex_sdf_baked, tex_sdf_dyn, ro, R, 0.15, 24.0, 16, sdf_hit_pos)) {
        vec3 sdf_lum = sample_luminance_sdf(tex_voxel_rad, tex_light_probes, sdf_hit_pos).rgb;
        return sdf_lum + eval_hemisphere_sky(R) * 0.15;
    }
    vec3 probe_rad = sample_luminance_sdf(tex_voxel_rad, tex_light_probes, world_pos + R * 2.0).rgb;
    vec3 sky_rad = eval_hemisphere_sky(R);
    return mix(sky_rad, probe_rad + sky_rad * 0.25, 0.55);
}

void main() {
    vec2 uv = var_texcoord0;
    float raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    if (raw_d >= 0.9999) {
        frag_color = vec4(0.0);
        return;
    }

    vec4 albedo_id = textureLod(tex_gbuffer_albedo, uv, 0.0);
    vec4 pbr = textureLod(tex_gbuffer_pbr, uv, 0.0);
    float roughness = clamp(pbr.g, 0.04, 1.0);
    float metallic = clamp(pbr.b, 0.0, 1.0);
    vec3 N = oct_decode(textureLod(tex_gbuffer_normal, uv, 0.0).rg);
    vec4 pos_depth = textureLod(tex_gbuffer_pos, uv, 0.0);
    vec3 world_pos = pos_depth.rgb;
    float lin_depth = pos_depth.a > 0.0 ? pos_depth.a : linearize_depth(raw_d, u_proj_params);
    vec3 V = normalize(u_camera_pos.xyz - world_pos);
    vec3 R = reflect(-V, N);

    float strength = u_ssr_params.x;
    float fresnel_pow = max(u_ssr_params.y, 0.1);
    float spatial_radius_px = max(u_ssr_params.z, 1.0);
    float max_roughness = max(u_ssr_params.w, 0.05);

    vec3 F0 = mix(vec3(0.04), albedo_id.rgb, metallic);
    float NdotV = max(dot(N, V), 0.0);
    vec3 fresnel_w = mix(F0, vec3(1.0), pow(clamp(1.0 - NdotV, 0.0, 1.0), fresnel_pow)) * max(1.0 - roughness * 0.55, 0.15);

    vec3 offscreen_col = eval_offscreen_reflection(world_pos, N, R);
    if (roughness > max_roughness || unpack_shading_id(albedo_id.a) == 4) {
        vec3 fb = offscreen_col * fresnel_w * strength * max(1.0 - roughness, 0.0);
        frag_color = vec4(fb, 0.0);
        return;
    }

    vec4 res = textureLod(tex_reservoir, uv, 0.0);

    // Checkerboard neighbor fill when pixel was checkerboard-skipped (z ~= -1.0)
    if (res.z < -0.5 && res.z > -1.5) {
        float best_score = -1.0;
        vec4 best_res = vec4(0.0);
        for (int i = 0; i < 4; i++) {
            vec2 n_uv = clamp(uv + CARDINAL_4[i] * u_screen_params.xy, vec2(0.001), vec2(0.999));
            float n_raw_d = textureLod(tex_gbuffer_depth, n_uv, 0.0).r;
            if (n_raw_d >= 0.9999) continue;
            float n_d = linearize_depth(n_raw_d, u_proj_params);
            vec3 n_N = oct_decode(textureLod(tex_gbuffer_normal, n_uv, 0.0).rg);
            vec4 n_res = textureLod(tex_reservoir, n_uv, 0.0);
            if (n_res.z < 0.0) continue;

            float w_d = exp(-abs(n_d - lin_depth) / max(lin_depth * 0.10, 0.05));
            float w_n = max(dot(N, n_N), 0.0);
            float score = w_d * w_n * (n_res.z > 0.0 ? 2.0 : 0.5);
            if (score > best_score) {
                best_score = score;
                best_res = n_res;
            }
        }
        if (best_score > 0.05) {
            res = best_res;
        }
    }

    vec3 refl_radiance = offscreen_col;
    float confidence = 0.0;

    if (roughness < 0.15) {
        // Mirror surface: crisp center reservoir hit with offscreen fallback
        if (res.z > 0.0) {
            float edge_fade;
            vec3 ss_col = shade_ss_hit(res.xy, edge_fade);
            refl_radiance = mix(offscreen_col, ss_col, edge_fade);
            confidence = edge_fade;
        }
    } else {
        // Glossy surface: spatial ReSTIR reuse across rotated 4-tap neighborhood + center
        vec3 rad_sum = vec3(0.0);
        float w_sum = 0.0;
        float hit_w_sum = 0.0;

        if (res.z > 0.0) {
            float edge_fade;
            vec3 c_col = shade_ss_hit(res.xy, edge_fade);
            float wc = max(res.w, 1.0) * edge_fade;
            rad_sum += c_col * wc;
            w_sum += wc;
            hit_w_sum += edge_fade;
        } else {
            rad_sum += offscreen_col * 0.5;
            w_sum += 0.5;
        }

        float ang = ign(gl_FragCoord.xy + vec2(u_frame_params.x * 19.0, 3.0)) * 6.2831853;
        float cs = cos(ang);
        float sn = sin(ang);
        mat2 rot = mat2(cs, sn, -sn, cs);
        float rad_scale = spatial_radius_px * clamp(roughness * 1.5, 0.35, 1.0);

        for (int i = 0; i < 4; i++) {
            vec2 n_uv = clamp(uv + (rot * SPATIAL_4[i]) * rad_scale * u_screen_params.xy, vec2(0.001), vec2(0.999));
            float n_raw_d = textureLod(tex_gbuffer_depth, n_uv, 0.0).r;
            if (n_raw_d >= 0.9999) continue;

            float n_d = linearize_depth(n_raw_d, u_proj_params);
            vec3 n_N = oct_decode(textureLod(tex_gbuffer_normal, n_uv, 0.0).rg);
            vec4 n_res = textureLod(tex_reservoir, n_uv, 0.0);
            if (n_res.z < 0.0) continue;

            float w_d = exp(-abs(n_d - lin_depth) / max(lin_depth * 0.10, 0.05));
            float w_n = pow(max(dot(N, n_N), 0.0), 16.0);
            float w_geo = w_d * w_n;
            if (w_geo < 0.01) continue;

            if (n_res.z > 0.0) {
                float edge_fade;
                vec3 n_col = shade_ss_hit(n_res.xy, edge_fade);
                float wn = w_geo * clamp(n_res.w, 1.0, 8.0) * edge_fade;
                rad_sum += n_col * wn;
                w_sum += wn;
                hit_w_sum += w_geo * edge_fade;
            } else {
                float wn = w_geo * 0.35;
                rad_sum += offscreen_col * wn;
                w_sum += wn;
            }
        }

        refl_radiance = rad_sum / max(w_sum, 1e-5);
        confidence = clamp(hit_w_sum * 0.25, 0.0, 1.0);
    }

    vec3 out_spec = max(refl_radiance * fresnel_w * strength, vec3(0.0));
    frag_color = vec4(out_spec, confidence);
}
