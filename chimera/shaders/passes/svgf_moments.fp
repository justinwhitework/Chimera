#version 140
#extension GL_ARB_explicit_attrib_location : require

#include "/chimera/shaders/include/common.glsl"

in vec2 var_texcoord0;

layout(location = 0) out vec4 out_m1;
layout(location = 1) out vec4 out_m2;
layout(location = 2) out vec4 out_variance;
layout(location = 3) out vec4 out_prev_normal;

uniform sampler2D tex_shadow;
uniform sampler2D tex_diffuse;
uniform sampler2D tex_specular;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_prev_m1;
uniform sampler2D tex_prev_m2;
uniform sampler2D tex_prev_normal;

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

uniform svgf_params_ubo {
    vec4 u_svgf_params; // x = alpha_min, y = depth_thresh, z = norm_thresh, w = relax_boost
};

uniform rt_texel_ubo {
    vec4 u_rt_texel; // x = inv_rt_w, y = inv_rt_h, z = 0.0, w = 0.0
};

vec3 sample_signal_moments(vec2 uv) {
    float sh = textureLod(tex_shadow, uv, 0.0).r;
    vec4 df_s = textureLod(tex_diffuse, uv, 0.0);
    float df = luma(df_s.rgb) + df_s.a * 0.5;
    float sp = luma(textureLod(tex_specular, uv, 0.0).rgb);
    return max(vec3(sh, df, sp), vec3(0.0));
}

void main() {
    vec2 uv = var_texcoord0;
    vec2 texel = max(u_rt_texel.xy, vec2(1e-5));

    vec4 gpos = textureLod(tex_gbuffer_pos, uv, 0.0);
    float curr_depth = gpos.a;
    vec4 gnorm = textureLod(tex_gbuffer_normal, uv, 0.0);
    vec3 curr_normal = oct_decode(gnorm.rg);
    vec2 motion = gnorm.ba;

    vec3 curr_m1 = sample_signal_moments(uv);
    vec3 curr_m2 = curr_m1 * curr_m1;

    // Sky / invalid depth early out
    if (curr_depth <= 0.0001) {
        out_m1 = vec4(curr_m1, 1.0);
        out_m2 = vec4(curr_m2, curr_depth);
        out_variance = vec4(0.0, 0.0, 0.0, 1.0);
        out_prev_normal = vec4(gnorm.rg, 0.0, 1.0);
        return;
    }

    vec2 prev_uv = uv - motion;
    vec3 accum_m1 = vec3(0.0);
    vec3 accum_m2 = vec3(0.0);
    float accum_hist = 0.0;
    float w_sum = 0.0;

    if (prev_uv.x >= 0.0 && prev_uv.x <= 1.0 && prev_uv.y >= 0.0 && prev_uv.y <= 1.0) {
        vec2 rt_size = 1.0 / texel;
        vec2 prev_px = prev_uv * rt_size - 0.5;
        vec2 base_px = floor(prev_px);
        vec2 f = fract(prev_px);

        float bw[4];
        bw[0] = (1.0 - f.x) * (1.0 - f.y);
        bw[1] = f.x * (1.0 - f.y);
        bw[2] = (1.0 - f.x) * f.y;
        bw[3] = f.x * f.y;

        vec2 offs[4];
        offs[0] = vec2(0.0, 0.0);
        offs[1] = vec2(1.0, 0.0);
        offs[2] = vec2(0.0, 1.0);
        offs[3] = vec2(1.0, 1.0);

        float depth_thresh = max(u_svgf_params.y, 0.001);
        float norm_thresh = u_svgf_params.z;

        for (int i = 0; i < 4; i++) {
            vec2 tap_uv = (base_px + offs[i] + 0.5) * texel;
            if (tap_uv.x < 0.0 || tap_uv.x > 1.0 || tap_uv.y < 0.0 || tap_uv.y > 1.0) {
                continue;
            }
            vec4 pm1 = textureLod(tex_prev_m1, tap_uv, 0.0);
            if (pm1.a < 0.5) {
                continue;
            }
            vec4 pm2 = textureLod(tex_prev_m2, tap_uv, 0.0);
            float prev_depth = pm2.a;
            if (prev_depth <= 0.0001) {
                continue;
            }
            float rel_depth = abs(prev_depth - curr_depth) / max(curr_depth, 0.1);
            if (rel_depth > depth_thresh) {
                continue;
            }
            vec3 prev_n = oct_decode(textureLod(tex_prev_normal, tap_uv, 0.0).rg);
            if (dot(prev_n, curr_normal) < norm_thresh) {
                continue;
            }

            float w = bw[i];
            accum_m1 += pm1.rgb * w;
            accum_m2 += pm2.rgb * w;
            accum_hist += pm1.a * w;
            w_sum += w;
        }
    }

    vec3 out_m1_rgb;
    vec3 out_m2_rgb;
    vec3 variance;
    float hist_len;

    if (w_sum > 0.001) {
        vec3 prev_m1 = accum_m1 / w_sum;
        vec3 prev_m2 = accum_m2 / w_sum;
        hist_len = min((accum_hist / w_sum) + 1.0, 32.0);

        float alpha = max(u_svgf_params.x, 1.0 / hist_len);
        out_m1_rgb = mix(prev_m1, curr_m1, alpha);
        out_m2_rgb = mix(prev_m2, curr_m2, alpha);
        variance = max(out_m2_rgb - out_m1_rgb * out_m1_rgb, vec3(0.0));

        if (hist_len < 4.0) {
            variance += u_svgf_params.w * ((4.0 - hist_len) / 3.0);
        }
    } else {
        // Disoccluded pixel: initialize moments with 3x3 spatial estimate
        vec3 sum_m1 = vec3(0.0);
        vec3 sum_m2 = vec3(0.0);
        float sp_w = 0.0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                vec2 s_uv = clamp(uv + vec2(float(dx), float(dy)) * texel, vec2(0.0), vec2(1.0));
                float s_depth = textureLod(tex_gbuffer_pos, s_uv, 0.0).a;
                vec3 s_n = oct_decode(textureLod(tex_gbuffer_normal, s_uv, 0.0).rg);
                float d_ok = step(abs(s_depth - curr_depth) / max(curr_depth, 0.1), max(u_svgf_params.y * 2.0, 0.05));
                float n_w = pow(max(dot(s_n, curr_normal), 0.0), 8.0) * d_ok;
                if (n_w > 0.001) {
                    vec3 m = sample_signal_moments(s_uv);
                    sum_m1 += m * n_w;
                    sum_m2 += (m * m) * n_w;
                    sp_w += n_w;
                }
            }
        }
        if (sp_w > 0.001) {
            sum_m1 /= sp_w;
            sum_m2 /= sp_w;
            variance = max(sum_m2 - sum_m1 * sum_m1, vec3(0.0)) + u_svgf_params.w;
        } else {
            variance = vec3(u_svgf_params.w);
        }
        hist_len = 1.0;
        out_m1_rgb = curr_m1;
        out_m2_rgb = curr_m2;
    }

    // Keep camera UBO referenced cleanly
    float cam_guard = u_frame_params.x * 0.0;

    out_m1 = vec4(out_m1_rgb + cam_guard, hist_len);
    out_m2 = vec4(out_m2_rgb, curr_depth);
    out_variance = vec4(variance, hist_len);
    out_prev_normal = vec4(gnorm.rg, 0.0, 1.0);
}
