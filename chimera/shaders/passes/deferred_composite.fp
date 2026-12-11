#version 140

in vec2 var_texcoord0;
out vec4 frag_color;

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/lighting_common.glsl"

uniform u_composite_ubo {
    mat4 u_mtx_inv_view_proj;
    vec4 u_camera_pos;
    vec4 u_proj_params;
    vec4 u_composite_params; // x = halftone_cell_px, y = halftone_thresh, z = halftone_strength, w = ssr_enabled (0/1)
};

uniform chimera_area_lights_ubo {
    vec4 u_area_pos[4];   // xyz = box center, w = active (> 0.5)
    vec4 u_area_ext[4];   // xyz = half extents, w = falloff
    vec4 u_area_color[4]; // rgb = color, a = intensity
};

uniform sampler2D tex_gbuffer_albedo; // COLOR0: rgb = linear albedo, a = shading_id
uniform sampler2D tex_gbuffer_pbr;    // COLOR2: r = ao, g = roughness, b = metallic, a = emissive / 16
uniform sampler2D tex_gbuffer_depth;  // DEPTH
uniform sampler2D tex_diffuse;        // QUARTER RGBA8: rgb = Reinhard SSGI, a = SSAO
uniform sampler2D tex_specular;       // HALF RGBA16F: SSRT/SDFRT reflections
uniform sampler2D tex_shadow;         // QUARTER RGBA8: r = denoised sun shadow visibility
uniform sampler2D tex_gbuffer_normal; // COLOR1: rg = oct normal
uniform sampler2D tex_gbuffer_pos;    // COLOR3: rgb = world pos, a = linear depth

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
    vec4 pos_depth = textureLod(tex_gbuffer_pos, uv, 0.0);
    float exposure = max(u_sky_zenith.a, 0.001);

    // Transfer hardware depth buffer to lit RT for Pass 4B forward composite depth testing
    gl_FragDepth = raw_d;

    if (raw_d >= 0.9999 || pos_depth.a <= 0.001) {
        vec3 world_ray = reconstruct_view_ray(uv, u_mtx_inv_view_proj, u_camera_pos.xyz);
        vec3 sky = eval_sky_radiance(world_ray) * exposure;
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
    float emissive = pbr.a * 16.0;

    // Unlit / Emissive override (H1 shading_id == 3, plus 4 for legacy compatibility)
    if (shading_id == 3 || shading_id == 4) {
        float boost = max(emissive, 1.0);
        frag_color = vec4(albedo * boost * exposure, 1.0);
        return;
    }

    vec3 N = oct_decode(textureLod(tex_gbuffer_normal, uv, 0.0).rg);
    vec3 world_pos = pos_depth.rgb;
    float lin_depth = pos_depth.a;
    vec3 V = normalize(u_camera_pos.xyz - world_pos);

    // 4-tap joint bilateral upsample of quarter-res diffuse/AO & sun visibility
    vec4 diff_ao = bilateral_upsample_vec4(tex_diffuse, uv, lin_depth, N);
    // Invert Reinhard tone-pack applied in diffuse_gi.fp for RGBA8 storage
    vec3 gi_hdr = diff_ao.rgb / max(vec3(1.0) - diff_ao.rgb, vec3(0.05));
    float shadow_vis = clamp(bilateral_upsample_vec4(tex_shadow, uv, lin_depth, N).r, 0.0, 1.0);

    // Selective reflections + rough matte fallback (properly Fresnel-weighted)
    vec3 F0 = mix(vec3(0.04), albedo, metallic);
    vec3 F_env = fresnel_schlick_roughness(max(dot(N, V), 0.0), F0, roughness);
    vec3 R = reflect(-V, N);
    vec3 fallback_env = eval_sky_radiance(R) * 0.25;

    vec3 spec_env;
    if (u_composite_params.w > 0.5) {
        vec4 spec_s = textureLod(tex_specular, uv, 0.0);
        float matte_w = smoothstep(0.45, 0.65, roughness);
        float valid_w = clamp(spec_s.a, 0.0, 1.0);
        spec_env = mix(fallback_env, spec_s.rgb, valid_w * (1.0 - matte_w));
    } else {
        spec_env = fallback_env;
    }
    vec3 spec_ibl = spec_env * F_env * (1.0 - roughness * 0.55);

    float ao = clamp(baked_ao * diff_ao.a, 0.0, 1.0);
    vec3 kD_env = (vec3(1.0) - F_env) * (1.0 - metallic);
    vec3 sky_amb = mix(u_sky_horizon.rgb, u_sky_zenith.rgb, 0.4) * (u_ambient_color.a * 0.05)
                 + u_ambient_color.rgb * (u_ambient_color.a * 0.08);
    vec3 indirect_diff = (gi_hdr * CHIMERA_INV_PI + sky_amb) * albedo * kD_env * ao;
    vec3 emissive_col = albedo * emissive;

    // Direct Directional, Point & Spot lights
    DirectLightResult d = eval_pbr_direct(world_pos, N, V, albedo, roughness, metallic, shadow_vis);

    // Direct Area Box lights
    for (int i = 0; i < 4; ++i) {
        if (u_area_pos[i].w <= 0.5) continue;
        vec3 L_area;
        float att = eval_area_box_attenuation(
            world_pos, u_area_pos[i].xyz, u_area_ext[i].xyz, u_area_ext[i].w, L_area
        );
        if (att > 0.0001) {
            vec3 rad = u_area_color[i].rgb * u_area_color[i].a * att;
            chimera_accum_pbr_light(N, V, L_area, rad, albedo, roughness, metallic, F0, d.diffuse, d.specular);
        }
    }

    vec3 out_color;
    if (shading_id == 0) {
        // Stylized Halftone PBR
        float cell_px = max(u_composite_params.x, 3.0);
        float ht_strength = clamp(u_composite_params.z, 0.0, 1.0);
        float sun_len = length(u_sun_dir.xyz);
        vec3 L_sun = (sun_len > 0.0001) ? (-u_sun_dir.xyz / sun_len) : vec3(0.0, 1.0, 0.0);
        float lit_term = clamp(dot(N, L_sun), 0.0, 1.0) * shadow_vis;
        float ht_factor = eval_halftone_factor(gl_FragCoord.xy, lit_term, ht_strength, cell_px);
        float mod_scale = (lit_term > 0.001) ? (ht_factor / max(lit_term, 0.001)) : 1.0;
        out_color = d.diffuse * clamp(mod_scale, 0.35, 1.15) + indirect_diff + d.specular + spec_ibl * ao + emissive_col;
    } else if (shading_id == 2) {
        // Subsurface / Foliage
        vec3 sss_tint = albedo * vec3(0.45, 0.85, 0.35);
        vec3 sss = eval_subsurface_direct(world_pos, N, V, albedo, sss_tint, 0.45, shadow_vis);
        out_color = d.diffuse + sss * 0.65 + indirect_diff + d.specular + spec_ibl * ao + emissive_col;
    } else {
        // 1: Standard GGX PBR
        out_color = d.diffuse + indirect_diff + d.specular + spec_ibl * ao + emissive_col;
    }

    frag_color = vec4(max(out_color, vec3(0.0)) * exposure, 1.0);
}
