#version 140

#include "/chimera/shaders/include/common.glsl"

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_curr;
uniform sampler2D tex_history;
uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_variance;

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

uniform reproj_params_ubo {
    vec4 u_reproj_params; // x = channel (0/1/2), y = min_alpha, z = clamp_sigma, w = 0.0
};

uniform rt_texel_ubo {
    vec4 u_rt_texel; // x = inv_rt_w, y = inv_rt_h, z = 0.0, w = 0.0
};

void main() {
    vec2 uv = var_texcoord0;
    vec2 texel = max(u_rt_texel.xy, vec2(1e-5));

    vec4 curr = textureLod(tex_curr, uv, 0.0);
    vec4 gnorm = textureLod(tex_gbuffer_normal, uv, 0.0);
    vec2 prev_uv = uv - gnorm.ba;

    vec4 var_s = textureLod(tex_variance, uv, 0.0);
    float hist_len = max(var_s.a, 1.0);

    if (prev_uv.x < 0.0 || prev_uv.x > 1.0 || prev_uv.y < 0.0 || prev_uv.y > 1.0 || hist_len <= 1.05) {
        out_color = curr + u_frame_params.x * 0.0;
        return;
    }

    int ch = int(u_reproj_params.x + 0.5);
    float ch_var = (ch == 0) ? var_s.r : ((ch == 1) ? var_s.g : var_s.b);
    float std_dev = sqrt(max(ch_var, 0.0));

    // 5-tap neighborhood min/max on current signal
    vec4 c_l = textureLod(tex_curr, clamp(uv - vec2(texel.x, 0.0), vec2(0.0), vec2(1.0)), 0.0);
    vec4 c_r = textureLod(tex_curr, clamp(uv + vec2(texel.x, 0.0), vec2(0.0), vec2(1.0)), 0.0);
    vec4 c_d = textureLod(tex_curr, clamp(uv - vec2(0.0, texel.y), vec2(0.0), vec2(1.0)), 0.0);
    vec4 c_u = textureLod(tex_curr, clamp(uv + vec2(0.0, texel.y), vec2(0.0), vec2(1.0)), 0.0);

    vec4 n_min = min(curr, min(min(c_l, c_r), min(c_d, c_u)));
    vec4 n_max = max(curr, max(max(c_l, c_r), max(c_d, c_u)));

    vec4 relax = vec4(std_dev * max(u_reproj_params.z, 0.0));
    vec4 clamp_min = max(vec4(0.0), n_min - relax);
    vec4 clamp_max = n_max + relax;

    vec4 hist = clamp(textureLod(tex_history, prev_uv, 0.0), clamp_min, clamp_max);
    float alpha = clamp(max(u_reproj_params.y, 1.0 / hist_len), 0.0, 1.0);

    out_color = mix(hist, curr, alpha) + u_frame_params.x * 0.0;
}
