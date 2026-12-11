#version 140

#include "/chimera/shaders/include/common.glsl"

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_input;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_depth;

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

uniform filter_params_ubo {
    vec4 u_filter_params; // x = phi_color, y = depth_sigma, z = normal_power, w = step_size
};

uniform filter_texel_ubo {
    vec4 u_filter_texel; // x = inv_w, y = inv_h, z = 0.0, w = 0.0
};

void main() {
    vec2 uv = var_texcoord0;
    vec2 texel = max(u_filter_texel.xy, vec2(1e-5));

    vec4 c_val = textureLod(tex_input, uv, 0.0);
    float raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    if (raw_d >= 0.99999) {
        out_color = c_val;
        return;
    }

    float c_depth = linearize_depth(raw_d, u_proj_params);
    vec3 c_norm = oct_decode(textureLod(tex_gbuffer_normal, uv, 0.0).rg);
    float c_luma = luma(c_val.rgb);

    float phi_c = max(u_filter_params.x, 1e-4);
    float depth_sigma = max(u_filter_params.y, 0.005);
    float norm_pow = max(u_filter_params.z, 1.0);
    float step_px = max(u_filter_params.w, 1.0);

    vec4 accum = vec4(0.0);
    float w_sum = 0.0;

    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            vec2 s_uv = uv + vec2(float(dx), float(dy)) * step_px * texel;
            if (s_uv.x < 0.0 || s_uv.x > 1.0 || s_uv.y < 0.0 || s_uv.y > 1.0) {
                continue;
            }

            float k_w = ((dx == 0 ? 2.0 : 1.0) * (dy == 0 ? 2.0 : 1.0)) / 16.0;
            vec4 s_val = textureLod(tex_input, s_uv, 0.0);
            float s_raw_d = textureLod(tex_gbuffer_depth, s_uv, 0.0).r;
            if (s_raw_d >= 0.99999) {
                continue;
            }

            vec3 s_norm = oct_decode(textureLod(tex_gbuffer_normal, s_uv, 0.0).rg);
            float s_depth = linearize_depth(s_raw_d, u_proj_params);

            float w_n = pow(max(dot(c_norm, s_norm), 0.0), norm_pow);
            float d_diff = abs(c_depth - s_depth) / max(c_depth * depth_sigma, 0.01);
            float w_z = exp(-d_diff * d_diff);

            float c_diff = abs(c_luma - luma(s_val.rgb)) + abs(c_val.a - s_val.a);
            float w_c = exp(-c_diff / phi_c);

            float w = k_w * w_n * w_z * w_c;
            accum += s_val * w;
            w_sum += w;
        }
    }

    out_color = (w_sum > 1e-5) ? (accum / w_sum) : c_val;
}
