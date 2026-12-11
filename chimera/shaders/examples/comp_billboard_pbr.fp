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

uniform comp_billboard_pbr_ubo {
    vec4 u_albedo_tint; // rgb = tint, a = opacity
    vec4 u_pbr_params;  // x = AO, y = roughness, z = metallic, w = emissive
    vec4 u_soft_fade;   // x = depth_fade_dist, y = normal_map_strength, z = alpha_cutoff, w = unused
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
in vec3 v_world_tangent;
in vec3 v_world_bitangent;
in vec2 v_uv;

out vec4 out_frag_color;

void main() {
    vec4 albedo_tex = texture(tex_albedo, v_uv);
    vec4 orm_tex = texture(tex_orm, v_uv);
    float mask_val = texture(tex_mask, v_uv).r;

    float alpha = albedo_tex.a * mask_val * u_albedo_tint.a;
    if (alpha <= max(u_soft_fade.z, 0.001)) {
        discard;
    }

    vec2 screen_uv = gl_FragCoord.xy * u_screen_params.xy;
    float raw_scene_d = texture(tex_gbuffer_depth, screen_uv).r;
    float scene_lin_d = (raw_scene_d < 0.99999)
        ? linearize_depth(raw_scene_d, u_proj_params)
        : u_screen_params.w;
    float frag_lin_d = linearize_depth(gl_FragCoord.z, u_proj_params);

    if (u_soft_fade.x > 0.0001) {
        alpha *= clamp((scene_lin_d - frag_lin_d) / max(u_soft_fade.x, 0.001), 0.0, 1.0);
    }
    if (alpha <= 0.001) {
        discard;
    }

    vec3 N = normalize(v_world_normal);
    float n_str = clamp(u_soft_fade.y, 0.0, 1.0);
    vec3 tn = texture(tex_normal, v_uv).xyz * 2.0 - 1.0;
    if (n_str > 0.001) {
        vec3 mapped = normalize(
            normalize(v_world_tangent) * tn.x +
            normalize(v_world_bitangent) * tn.y +
            N * max(tn.z, 0.01)
        );
        N = normalize(mix(N, mapped, n_str));
    }

    vec3 V = normalize(u_camera_pos.xyz - v_world_pos);
    vec3 albedo = albedo_tex.rgb * u_albedo_tint.rgb;
    float ao = clamp(orm_tex.r * u_pbr_params.x, 0.0, 1.0);
    float roughness = clamp(orm_tex.g * u_pbr_params.y, 0.04, 1.0);
    float metallic = clamp(orm_tex.b * u_pbr_params.z, 0.0, 1.0);
    float emissive = orm_tex.a * u_pbr_params.w;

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

    DirectLightResult direct = eval_pbr_direct(v_world_pos, N, V, albedo, roughness, metallic, sun_vis);
    vec4 lum_sdf = sample_luminance_sdf(tex_voxel_rad, tex_light_probes, v_world_pos);

    vec3 F0 = mix(vec3(0.04), albedo, metallic);
    vec3 kS = fresnel_schlick_roughness(max(dot(N, V), 0.0), F0, roughness);
    vec3 kD = (vec3(1.0) - kS) * (1.0 - metallic);
    vec3 indirect_diff = kD * albedo * lum_sdf.rgb * ao;
    vec3 R = reflect(-V, N);
    vec3 indirect_spec = kS * mix(eval_hemisphere_sky(R), lum_sdf.rgb, 0.5) * ao * (1.0 - roughness * 0.6);

    vec3 color = direct.total + indirect_diff + indirect_spec + albedo * emissive;
    color += (texture(tex_gbuffer_normal, screen_uv).rgb + texture(tex_lit_bg, screen_uv).rgb) * min(u_screen_params.x, 0.0);

    out_frag_color = vec4(color, alpha);
}
