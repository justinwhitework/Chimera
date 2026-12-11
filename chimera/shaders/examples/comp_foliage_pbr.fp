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

uniform comp_foliage_pbr_ubo {
    vec4 u_albedo_tint;     // rgb = tint, a = opacity
    vec4 u_pbr_params;      // x = AO, y = roughness, z = metallic, w = normal_map_strength
    vec4 u_subsurface_tint; // rgb = SSS tint, a = SSS strength
    vec4 u_foliage_params;  // x = wrap factor, y = alpha_cutoff, z = double_sided_flip, w = soft_fade_dist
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
    vec3 dp1 = dFdx(v_world_pos);
    vec3 dp2 = dFdy(v_world_pos);
    vec2 duv1 = dFdx(v_uv);
    vec2 duv2 = dFdy(v_uv);

    vec4 albedo_tex = texture(tex_albedo, v_uv);
    vec4 orm_tex = texture(tex_orm, v_uv);
    float mask_val = texture(tex_mask, v_uv).r;

    float alpha = albedo_tex.a * mask_val * u_albedo_tint.a;
    if (alpha <= max(u_foliage_params.y, 0.001)) {
        discard;
    }

    vec2 screen_uv = gl_FragCoord.xy * u_screen_params.xy;
    float raw_scene_d = textureLod(tex_gbuffer_depth, screen_uv, 0.0).r;
    if (u_foliage_params.w > 0.0001) {
        float scene_lin_d = (raw_scene_d < 0.99999)
            ? linearize_depth(raw_scene_d, u_proj_params)
            : u_screen_params.w;
        float frag_lin_d = linearize_depth(gl_FragCoord.z, u_proj_params);
        alpha *= clamp((scene_lin_d - frag_lin_d) / max(u_foliage_params.w, 0.001), 0.0, 1.0);
        if (alpha <= 0.001) {
            discard;
        }
    }

    vec3 N = normalize(v_world_normal);
    if (u_foliage_params.z >= 0.5 && !gl_FrontFacing) {
        N = -N;
    }

    float n_str = clamp(u_pbr_params.w, 0.0, 1.0);
    vec3 tn = texture(tex_normal, v_uv).xyz * 2.0 - 1.0;
    if (n_str > 0.001) {
        vec3 dp2perp = cross(dp2, N);
        vec3 dp1perp = cross(N, dp1);
        vec3 T = dp2perp * duv1.x + dp1perp * duv2.x;
        vec3 B = dp2perp * duv1.y + dp1perp * duv2.y;
        float invmax = inversesqrt(max(dot(T, T), dot(B, B)) + 1e-8);
        N = normalize(mat3(T * invmax, B * invmax, N) * vec3(tn.xy * n_str, max(tn.z, 0.01)));
    }

    vec3 V = normalize(u_camera_pos.xyz - v_world_pos);
    vec3 albedo = albedo_tex.rgb * u_albedo_tint.rgb;
    float ao = clamp(orm_tex.r * u_pbr_params.x, 0.0, 1.0);
    float roughness = clamp(orm_tex.g * u_pbr_params.y, 0.04, 1.0);
    float metallic = clamp(orm_tex.b * u_pbr_params.z, 0.0, 1.0);
    float sss_mask = orm_tex.a * max(u_subsurface_tint.a, 0.0);
    float wrap = clamp(u_foliage_params.x, 0.0, 1.0);

    float sun_vis = 1.0;
    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L_sun = -u_sun_dir.xyz / sun_len;
        sun_vis = trace_sdf_cone_shadow(
            tex_sdf_baked, tex_sdf_dyn,
            v_world_pos + N * 0.06, L_sun,
            0.1, 24.0, 16, max(u_sun_dir.w, 0.05)
        );
    }

    DirectLightResult direct = eval_pbr_direct(v_world_pos, N, V, albedo, roughness, metallic, sun_vis);
    vec3 sss = eval_subsurface_direct(v_world_pos, N, V, albedo, u_subsurface_tint.rgb, wrap, sun_vis) * sss_mask;
    vec4 lum_sdf = sample_luminance_sdf(tex_voxel_rad, tex_light_probes, v_world_pos);

    vec3 indirect = (albedo * lum_sdf.rgb + u_subsurface_tint.rgb * sss_mask * lum_sdf.rgb * 0.25) * ao;
    vec3 color = direct.total + sss + indirect;

    color += (vec3(raw_scene_d) + textureLod(tex_gbuffer_normal, screen_uv, 0.0).rgb + textureLod(tex_lit_bg, screen_uv, 0.0).rgb) * min(u_screen_params.x, 0.0);

    out_frag_color = vec4(color, alpha);
}
