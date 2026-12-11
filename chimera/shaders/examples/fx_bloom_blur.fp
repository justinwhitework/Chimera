#version 140

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_input;

uniform blur_dir_ubo {
    vec4 u_blur_dir; // x = dx, y = dy, z = spread, w = 0.0
};

void main() {
    vec2 uv = var_texcoord0;
    float spread = (u_blur_dir.z > 0.001) ? u_blur_dir.z : 1.0;
    vec2 step_uv = u_blur_dir.xy * spread;

    float w0 = 0.2270270;
    float w1 = 0.1945946;
    float w2 = 0.1216216;
    float w3 = 0.0540541;
    float w4 = 0.0162162;

    vec3 accum = texture(tex_input, uv).rgb * w0;
    accum += texture(tex_input, clamp(uv + step_uv * 1.0, vec2(0.0), vec2(1.0))).rgb * w1;
    accum += texture(tex_input, clamp(uv - step_uv * 1.0, vec2(0.0), vec2(1.0))).rgb * w1;
    accum += texture(tex_input, clamp(uv + step_uv * 2.0, vec2(0.0), vec2(1.0))).rgb * w2;
    accum += texture(tex_input, clamp(uv - step_uv * 2.0, vec2(0.0), vec2(1.0))).rgb * w2;
    accum += texture(tex_input, clamp(uv + step_uv * 3.0, vec2(0.0), vec2(1.0))).rgb * w3;
    accum += texture(tex_input, clamp(uv - step_uv * 3.0, vec2(0.0), vec2(1.0))).rgb * w3;
    accum += texture(tex_input, clamp(uv + step_uv * 4.0, vec2(0.0), vec2(1.0))).rgb * w4;
    accum += texture(tex_input, clamp(uv - step_uv * 4.0, vec2(0.0), vec2(1.0))).rgb * w4;

    out_color = vec4(max(accum, vec3(0.0)), 1.0);
}
