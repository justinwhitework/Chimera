#version 140

in vec2 var_texcoord0;
out vec4 frag_color;

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/lighting_common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"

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

uniform u_composite_ubo {
    vec4 u_composite_params; // x = halftone_cell_px, y = halftone_thresh, z = halftone_strength, w = ssr_enabled (0/1)
};

uniform sampler2D tex_gbuffer_albedo;
uniform sampler2D tex_gbuffer_pbr;
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_diffuse;
uniform sampler2D tex_specular;
uniform sampler2D tex_shadow;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_light_probes;

vec4 bilateral_upsample_vec4(sampler2D tex_src, vec2 uv, float center_d, vec3 center_N) {
    vec2 dim = vec2(textureSize(tex_src, 0));
    vec2 inv_dim = 1.0 / max(dim, vec2(1.0));
    vec2 f = uv * dim - 0.5;
    vec2 base = floor(f);
    vec2 frac = clamp(f - base, vec2(0.0), vec2(1.0));

    vec2 uv00 = clamp((base + vec2(0.5, 0.5)) * inv_dim, vec2(0.001), vec2(0.999));
    vec2 uv10 = clamp((base + vec2(1.5, 0.5)) * inv_dim, vec2(0.001), vec2(0.999));
    vec2 uv01 = clamp((base + vec2(0.5, 1.5)) * inv_dim, vec2(0.001), vec2(0.999));
    vec2 uv11 = clamp((base + vec2(1.5, 1.5)) * inv_dim, vec2(0.001), vec2(0.999));

    vec2 uvs[4] = vec2[4](uv00, uv10, uv01, uv11);
    float bws[4] = float[4](
        (1.0 - frac.x) * (1.0 - frac.y),
        frac.x * (1.0 - frac.y),
        (1.0 - frac.x) * frac.y,
        frac.x * frac.y
    );

    vec4 accum = vec4(0.0);
    float w_sum = 0.0;
    for (int i = 0; i < 4; i++) {
        float tap_raw = textureLod(tex_gbuffer_depth, uvs[i], 0.0).r;
        if (tap_raw >= 0.9999) continue;
        float tap_d = linearize_depth(tap_raw, u_proj_params);
        vec3 tap_N = oct_decode(textureLod(tex_gbuffer_normal, uvs[i], 0.0).rg);

        float w_d = exp(-abs(tap_d - center_d) / max(center_d * 0.08, 0.04));
        float w_n = pow(max(dot(center_N, tap_N), 0.0), 16.0);
        float w = max(bws[i], 0.001) * w_d * w_n;

        accum += textureLod(tex_src, uvs[i], 0.0) * w;
        w_sum += w;
    }

    if (w_sum < 1e-5) {
        return textureLod(tex_src, uv, 0.0);
    }
    return accum / w_sum;
}

void main() {
    vec2 uv = var_texcoord0;
    float raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    float exposure = max(u_sky_zenith.a, 0.001);

    if (raw_d >= 0.9999) {
        vec3 view_ray = normalize(reconstruct_view_pos(uv, 0.5, u_proj_params));
        vec3 world_ray = normalize((u_mtx_inv_view * vec4(view_ray, 0.0)).xyz);
        vec3 sky = eval_hemisphere_sky(world_ray) * exposure;
        frag_color = vec4(sky, 1.0);
        return;
    }

    vec4 albedo_id = textureLod(tex_gbuffer_albedo, uv, 0.0);
    vec3 albedo = albedo_id.rgb;
    int shading_id = unpack_shading_id(albedo_id.a);

    vec4 pbr = textureLod(tex_gbuffer_pbr, uv, 0.0);
    float baked_ao = pbr.r;
    float roughness = clamp(pbr.g, 0.04, 1.0);
    float metallic = clamp(pbr.b, 0.0, 1.0);
    float emissive = pbr.a;

    vec3 N = oct_decode(textureLod(tex_gbuffer_normal, uv, 0.0).rg);
    vec4 pos_depth = textureLod(tex_gbuffer_pos, uv, 0.0);
    vec3 world_pos = pos_depth.rgb;
    float lin_depth = pos_depth.a > 0.0 ? pos_depth.a : linearize_depth(raw_d, u_proj_params);
    vec3 V = normalize(u_camera_pos.xyz - world_pos);

    // Unlit Emissive fast-path
    if (shading_id == 4) {
        float boost = max(1.0, 1.0 + emissive * 7.0);
        frag_color = vec4(albedo * boost * exposure, 1.0);
        return;
    }

    // Bilateral depth/oct-normal upsampling of diffuse GI+AO and shadows
    vec4 diff_ao = bilateral_upsample_vec4(tex_diffuse, uv, lin_depth, N);
    float shadow_vis = clamp(bilateral_upsample_vec4(tex_shadow, uv, lin_depth, N).r, 0.0, 1.0);

    vec3 spec_ibl;
    if (u_composite_params.w > 0.5) {
        spec_ibl = bilateral_upsample_vec4(tex_specular, uv, lin_depth, N).rgb;
    } else {
        vec3 R = reflect(-V, N);
        vec3 lf_irr = sample_lightfield(tex_light_probes, world_pos + R * 1.5).rgb;
        vec3 sky_refl = eval_hemisphere_sky(R);
        vec3 env_refl = mix(sky_refl, lf_irr + sky_refl * 0.35, clamp(1.0 - roughness * 0.3, 0.3, 0.85));
        vec3 F0 = mix(vec3(0.04), albedo, metallic);
        vec3 F = fresnel_schlick_roughness(max(dot(N, V), 0.0), F0, roughness);
        spec_ibl = env_refl * F * (1.0 - roughness * 0.55);
    }

    float ao = clamp(baked_ao * diff_ao.a, 0.0, 1.0);
    vec3 lightfield_irr = sample_lightfield(tex_light_probes, world_pos + N * 0.25).rgb;
    vec3 indirect_diff = (diff_ao.rgb + lightfield_irr * 0.35) * albedo * (1.0 - metallic) * ao;
    vec3 emissive_col = albedo * (emissive * 4.0);

    DirectLightResult d = eval_pbr_direct(world_pos, N, V, albedo, roughness, metallic, shadow_vis);
    vec3 out_color = vec3(0.0);

    if (shading_id == 0) {
        // Stylized PBR + 45deg Halftone
        float cell_px = max(u_composite_params.x, 2.0);
        float ht_thresh = u_composite_params.y;
        float ht_strength = clamp(u_composite_params.z, 0.0, 1.0);

        vec2 p45 = vec2(gl_FragCoord.x + gl_FragCoord.y, gl_FragCoord.y - gl_FragCoord.x) * 0.70710678 / cell_px;
        vec2 grid = fract(p45) - 0.5;
        float dist_dot = length(grid);

        float shade = clamp(luma(d.diffuse) / max(luma(albedo) + 0.01, 0.1), 0.0, 1.0);
        float dot_radius = clamp((ht_thresh - shade) / max(ht_thresh, 0.01), 0.0, 1.0) * 0.45;
        float ht_mask = 1.0 - smoothstep(dot_radius - 0.06, dot_radius + 0.06, dist_dot);
        float ht_factor = mix(1.0, 1.0 - ht_mask * 0.65, ht_strength);

        out_color = (d.diffuse + indirect_diff) * ht_factor + d.specular + spec_ibl * ao + emissive_col;
    } else if (shading_id == 2) {
        // Subsurface / Foliage
        vec3 sss_tint = albedo * vec3(0.45, 0.85, 0.35);
        vec3 sss = eval_subsurface_direct(world_pos, N, V, albedo, sss_tint, 0.45, shadow_vis);
        out_color = d.diffuse + sss * 0.65 + indirect_diff + d.specular + spec_ibl * ao + emissive_col;
    } else if (shading_id == 3) {
        // Clearcoat / Metal
        float coat_f = fresnel_schlick(max(dot(N, V), 0.0), vec3(0.04)).r;
        vec3 coat_sun = vec3(0.0);
        float sun_len = length(u_sun_dir.xyz);
        if (sun_len > 0.0001 && u_sun_color.a > 0.0 && shadow_vis > 0.0001) {
            vec3 L_sun = -u_sun_dir.xyz / sun_len;
            float NdotL = max(dot(N, L_sun), 0.0);
            if (NdotL > 0.0) {
                vec3 H = normalize(V + L_sun);
                float coat_ndf = distribution_ggx(N, H, 0.06);
                float coat_g = geometry_smith(N, V, L_sun, 0.06);
                float coat_spec = (coat_ndf * coat_g * coat_f) / max(4.0 * max(dot(N, V), 0.001) * NdotL, 0.001);
                coat_sun = u_sun_color.rgb * u_sun_color.a * shadow_vis * coat_spec * NdotL;
            }
        }
        out_color = d.diffuse + indirect_diff + d.specular + coat_sun + spec_ibl * (ao + coat_f * 0.5) + emissive_col;
    } else {
        // 1: Standard GGX PBR (and safe default)
        out_color = d.diffuse + indirect_diff + d.specular + spec_ibl * ao + emissive_col;
    }

    frag_color = vec4(max(out_color, vec3(0.0)) * exposure, 1.0);
}
