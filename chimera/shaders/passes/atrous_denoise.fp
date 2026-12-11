#version 140

#include "/chimera/shaders/include/common.glsl"

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_input;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_depth;
uniform sampler2D tex_variance;
uniform sampler2D tex_gbuffer_pbr;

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

uniform atrous_params_ubo {
    vec4 u_atrous_params; // x = phi_color, y = depth_sigma, z = normal_power, w = step_size
};

uniform stage_params_ubo {
    vec4 u_stage_params; // x = mode (0=SVGF, 1=Roughness, 2=Shadow), y = var_ch, z = var_phi, w = 0.0
};

uniform rt_texel_ubo {
    vec4 u_rt_texel; // x = inv_rt_w, y = inv_rt_h, z = 0.0, w = 0.0
};

float select_variance(vec4 v, int ch) {
    return (ch == 0) ? v.r : ((ch == 1) ? v.g : v.b);
}

float compute_spatial_variance(vec2 uv, vec2 texel, int var_ch) {
    float sum = 0.0;
    float w_sum = 0.0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            float kw = ((dx == 0 ? 2.0 : 1.0) * (dy == 0 ? 2.0 : 1.0)) / 16.0;
            vec2 s_uv = clamp(uv + vec2(float(dx), float(dy)) * texel, vec2(0.0), vec2(1.0));
            sum += select_variance(textureLod(tex_variance, s_uv, 0.0), var_ch) * kw;
            w_sum += kw;
        }
    }
    return max(sum / max(w_sum, 1e-5), 0.0);
}

void main() {
    vec2 uv = var_texcoord0;
    vec2 texel = max(u_rt_texel.xy, vec2(1e-5));

    vec4 c_val = textureLod(tex_input, uv, 0.0);
    float raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    if (raw_d >= 0.99999) {
        out_color = c_val;
        return;
    }

    float c_depth = linearize_depth(raw_d, u_proj_params);
    vec3 c_norm = oct_decode(textureLod(tex_gbuffer_normal, uv, 0.0).rg);
    float roughness = textureLod(tex_gbuffer_pbr, uv, 0.0).g;

    int mode = int(u_stage_params.x + 0.5);
    int var_ch = int(u_stage_params.y + 0.5);
    float filtered_var = compute_spatial_variance(uv, texel, var_ch);
    float std_dev = sqrt(filtered_var);

    float phi_c = max(u_atrous_params.x, 1e-4);
    float depth_sigma = max(u_atrous_params.y, 0.005);
    float norm_pow = max(u_atrous_params.z, 1.0);
    float step_px = max(u_atrous_params.w, 1.0);

    if (mode == 0) {
        // SVGF variance-guided
        phi_c = max(phi_c * (0.25 + u_stage_params.z * std_dev), 1e-4);
    } else if (mode == 1) {
        // Roughness-guided (preserves mirror reflections, relaxes glossy)
        float r_scale = mix(0.15, 1.65, clamp(roughness, 0.0, 1.0));
        phi_c = max(phi_c * r_scale * (0.35 + u_stage_params.z * std_dev), 1e-4);
        norm_pow *= mix(1.8, 0.85, clamp(roughness, 0.0, 1.0));
    } else {
        // Mode 2: Intense normal-guided shadows
        phi_c = max(phi_c * (0.4 + u_stage_params.z * std_dev), 1e-4);
        norm_pow *= 2.0;
    }

    float c_luma = (mode == 2) ? c_val.r : luma(c_val.rgb);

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
            vec3 s_norm = oct_decode(textureLod(tex_gbuffer_normal, s_uv, 0.0).rg);
            float s_raw_d = textureLod(tex_gbuffer_depth, s_uv, 0.0).r;
            if (s_raw_d >= 0.99999) {
                continue;
            }
            float s_depth = linearize_depth(s_raw_d, u_proj_params);

            float w_n = pow(max(dot(c_norm, s_norm), 0.0), norm_pow);
            float d_diff = abs(c_depth - s_depth) / max(c_depth * depth_sigma, 0.01);
            float w_z = exp(-d_diff * d_diff);

            float s_luma = (mode == 2) ? s_val.r : luma(s_val.rgb);
            float c_diff = abs(c_luma - s_luma);
            if (mode == 0) {
                c_diff += abs(c_val.a - s_val.a);
            }
            float w_c = exp(-c_diff / phi_c);

            float w = k_w * w_n * w_z * w_c;
            accum += s_val * w;
            w_sum += w;
        }
    }

    out_color = (w_sum > 1e-5) ? (accum / w_sum) : c_val;
}
