#version 140

in vec2 var_texcoord0;
out vec4 frag_color;

#include "/chimera/shaders/include/common.glsl"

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

uniform u_shadow_resolve_ubo {
    vec4 u_resolve_params; // x = target_w, y = target_h, z = spatial_radius_px, w = 0.0
};

uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_shadow_res;

const vec2 POISSON_8[8] = vec2[8](
    vec2(-0.7071, -0.7071),
    vec2( 0.7071, -0.7071),
    vec2(-0.7071,  0.7071),
    vec2( 0.7071,  0.7071),
    vec2(-1.0000,  0.0000),
    vec2( 1.0000,  0.0000),
    vec2( 0.0000, -1.0000),
    vec2( 0.0000,  1.0000)
);

void main() {
    vec2 uv = var_texcoord0;
    float center_raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    if (center_raw_d >= 0.9999) {
        frag_color = vec4(1.0);
        return;
    }

    float center_d = linearize_depth(center_raw_d, u_proj_params);
    vec3 center_N = oct_decode(textureLod(tex_gbuffer_normal, uv, 0.0).rg);
    vec4 center_res = textureLod(tex_shadow_res, uv, 0.0);

    float w_center = max(center_res.b, 1.0);
    float vis_sum = center_res.r * w_center;
    float w_sum = w_center;

    vec2 inv_res = 1.0 / max(u_resolve_params.xy, vec2(1.0));
    float radius_px = max(u_resolve_params.z, 1.0);
    float angle = ign(gl_FragCoord.xy + vec2(u_frame_params.x * 13.0, 7.0)) * 6.2831853;
    float cs = cos(angle);
    float sn = sin(angle);
    mat2 rot = mat2(cs, sn, -sn, cs);

    for (int i = 0; i < 8; i++) {
        float ring = (i < 4) ? 0.55 : 1.0;
        vec2 offset_uv = (rot * POISSON_8[i]) * (radius_px * ring) * inv_res;
        vec2 tap_uv = clamp(uv + offset_uv, vec2(0.001), vec2(0.999));

        float tap_raw_d = textureLod(tex_gbuffer_depth, tap_uv, 0.0).r;
        if (tap_raw_d >= 0.9999) continue;

        float tap_d = linearize_depth(tap_raw_d, u_proj_params);
        vec3 tap_N = oct_decode(textureLod(tex_gbuffer_normal, tap_uv, 0.0).rg);
        vec4 tap_res = textureLod(tex_shadow_res, tap_uv, 0.0);

        float w_d = exp(-abs(tap_d - center_d) / max(center_d * 0.08, 0.05));
        float w_n = pow(max(dot(center_N, tap_N), 0.0), 24.0);
        float w_m = clamp(tap_res.b, 1.0, 16.0);
        float w = w_d * w_n * w_m;

        vis_sum += tap_res.r * w;
        w_sum += w;
    }

    float resolved = clamp(vis_sum / max(w_sum, 1e-5), 0.0, 1.0);
    frag_color = vec4(resolved, resolved, resolved, 1.0);
}
