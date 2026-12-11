#version 140

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"
#include "/chimera/shaders/include/lighting_common.glsl"
#include "/chimera/shaders/include/transparent_common.glsl"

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

uniform comp_glass_pbr_ubo {
    vec4 u_glass_params0; // x = ior, y = frost_roughness, z = thickness, w = opacity
    vec4 u_glass_params1; // x = rim_power, y = clearcoat, z = dispersion, w = tint_strength
    vec4 u_glass_tint;    // rgb = glass tint, a = absorption_scale
};

uniform sampler2D tex_albedo;
uniform sampler2D tex_orm;
uniform sampler2D tex_normal;
uniform sampler2D tex_mask;
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_lit_bg;
uniform sampler2D tex_light_probes;
uniform sampler2D tex_voxel_rad;
uniform sampler2D tex_sdf_baked;
uniform sampler2D tex_sdf_dyn;

in vec3 v_world_pos;
in vec3 v_world_normal;
in vec2 v_uv;

out vec4 out_frag_color;

void main() {
    vec4 albedo_tex = texture(tex_albedo, v_uv);
    vec4 orm_tex = texture(tex_orm, v_uv);
    float mask_val = texture(tex_mask, v_uv).r;

    vec3 N = normalize(v_world_normal);
    if (!gl_FrontFacing) {
        N = -N;
    }

    vec3 dp1 = dFdx(v_world_pos);
    vec3 dp2 = dFdy(v_world_pos);
    vec2 duv1 = dFdx(v_uv);
    vec2 duv2 = dFdy(v_uv);

    vec3 tn_raw = texture(tex_normal, v_uv).xyz;
    if (tn_raw.r + tn_raw.g + tn_raw.b < 2.95) {
        vec3 tn = tn_raw * 2.0 - 1.0;
        vec3 dp2perp = cross(dp2, N);
        vec3 dp1perp = cross(N, dp1);
        vec3 T = dp2perp * duv1.x + dp1perp * duv2.x;
        vec3 B = dp2perp * duv1.y + dp1perp * duv2.y;
        float invmax = inversesqrt(max(dot(T, T), dot(B, B)) + 1e-8);
        N = normalize(mat3(T * invmax, B * invmax, N) * vec3(tn.xy, max(tn.z, 0.01)));
    }

    vec3 V = normalize(u_camera_pos.xyz - v_world_pos);
    vec3 N_view = normalize(mat3(u_mtx_view) * N);

    vec2 screen_uv = gl_FragCoord.xy * u_screen_params.xy;
    float raw_scene_d = texture(tex_gbuffer_depth, screen_uv).r;
    float scene_lin_d = (raw_scene_d < 0.99999)
        ? linearize_depth(raw_scene_d, u_proj_params)
        : u_screen_params.w;
    float frag_lin_d = linearize_depth(gl_FragCoord.z, u_proj_params);
    float depth_diff = clamp(scene_lin_d - frag_lin_d, 0.0, 20.0);

    float eff_thickness = max(u_glass_params0.z, 0.02) * (0.25 + 0.75 * clamp(depth_diff, 0.0, 2.0));
    vec3 tint_rgb = clamp(u_glass_tint.rgb * albedo_tex.rgb, vec3(0.01), vec3(1.0));
    vec3 absorption = -log(tint_rgb) * max(u_glass_params1.w, 0.0) * max(u_glass_tint.a, 0.1);
    vec3 transmittance = beer_lambert_transmittance(absorption, eff_thickness);

    float ior = max(u_glass_params0.x, 1.0);
    float ior_offset = (ior - 1.0) * 0.08;
    float frost = clamp(u_glass_params0.y * orm_tex.g * mask_val, 0.0, 1.0);
    float disp = max(u_glass_params1.z, 0.0) * 0.5;
    float seed = ign(gl_FragCoord.xy + vec2(u_frame_params.x * 0.37, 0.0));

    vec2 uv_r = compute_refraction_uv(screen_uv, N_view, ior_offset * (1.0 - disp), eff_thickness);
    vec2 uv_g = compute_refraction_uv(screen_uv, N_view, ior_offset, eff_thickness);
    vec2 uv_b = compute_refraction_uv(screen_uv, N_view, ior_offset * (1.0 + disp), eff_thickness);

    float bg_r = sample_frosted_background(tex_lit_bg, uv_r, u_screen_params.xy, frost, seed).r;
    float bg_g = sample_frosted_background(tex_lit_bg, uv_g, u_screen_params.xy, frost, seed).g;
    float bg_b = sample_frosted_background(tex_lit_bg, uv_b, u_screen_params.xy, frost, seed).b;
    vec3 refracted = vec3(bg_r, bg_g, bg_b) * transmittance;

    float NdotV = max(dot(N, V), 0.0);
    float r0 = (ior - 1.0) / (ior + 1.0);
    float f0_scalar = r0 * r0;
    vec3 F = fresnel_schlick_roughness(NdotV, vec3(f0_scalar), frost);
    float rim = pow(clamp(1.0 - NdotV, 0.0, 1.0), max(u_glass_params1.x, 0.5));

    float sun_vis = 1.0;
    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L_sun = -u_sun_dir.xyz / sun_len;
        sun_vis = trace_sdf_cone_shadow(
            tex_sdf_baked, tex_sdf_dyn,
            v_world_pos + N * 0.05, L_sun,
            0.1, 24.0, 16, max(u_sun_dir.w, 0.04)
        );
    }

    DirectLightResult base_lit = eval_pbr_direct(v_world_pos, N, V, tint_rgb, max(frost, 0.05), 0.0, sun_vis);
    float coat_strength = clamp(u_glass_params1.y * orm_tex.a, 0.0, 2.0);
    DirectLightResult coat_lit = eval_pbr_direct(v_world_pos, N, V, vec3(1.0), 0.05, 0.0, sun_vis);

    vec3 R = reflect(-V, N);
    vec4 lum_sdf = sample_luminance_sdf(tex_voxel_rad, tex_light_probes, v_world_pos);
    vec3 env_refl = mix(eval_hemisphere_sky(R), lum_sdf.rgb, 0.35);

    float opacity = clamp(u_glass_params0.w, 0.0, 1.0);
    vec3 glass_body = mix(refracted, refracted * tint_rgb + base_lit.diffuse * 0.25, opacity * 0.35);
    vec3 specular_total = base_lit.specular
        + coat_lit.specular * coat_strength
        + env_refl * (F + vec3(rim * 0.25)) * (0.4 + 0.6 * coat_strength);

    vec3 final_color = mix(glass_body, env_refl, clamp(F.r * 0.65, 0.0, 0.85))
        + specular_total
        + tint_rgb * rim * 0.15 * opacity;

    final_color += textureLod(tex_gbuffer_normal, screen_uv, 0.0).rgb * min(u_screen_params.x, 0.0);

    float out_alpha = clamp(albedo_tex.a * mask_val, 0.0, 1.0);
    out_frag_color = vec4(final_color, out_alpha);
}
