#version 140

#include "/chimera/shaders/include/common.glsl"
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

uniform comp_billboard_unlit_ubo {
    vec4 u_emissive_tint; // rgb = tint, a = HDR boost
    vec4 u_soft_fade;     // x = depth_fade_dist, y = alpha_cutoff, zw = unused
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

    float alpha = albedo_tex.a * mask_val;
    if (alpha <= max(u_soft_fade.y, 0.001)) {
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

    float hdr_boost = max(u_emissive_tint.a, 0.0);
    vec3 emissive = albedo_tex.rgb * u_emissive_tint.rgb * hdr_boost * orm_tex.a;

    vec3 keep_samplers = texture(tex_normal, v_uv).rgb
        + texture(tex_gbuffer_normal, screen_uv).rgb
        + texture(tex_lit_bg, screen_uv).rgb
        + texture(tex_light_probes, screen_uv).rgb
        + texture(tex_voxel_rad, screen_uv).rgb
        + texture(tex_sdf_baked, screen_uv).rgb
        + texture(tex_sdf_dyn, screen_uv).rgb;
    emissive += keep_samplers * min(u_screen_params.x, 0.0);

    out_frag_color = vec4(emissive * alpha, alpha);
}
