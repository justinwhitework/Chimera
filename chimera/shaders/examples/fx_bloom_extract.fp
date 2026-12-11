#version 140

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_input;

uniform bloom_params_ubo {
    vec4 u_bloom_params; // x = threshold, y = knee, z = inv_w, w = inv_h
};

float karis_luma(vec3 c) {
    return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

float karis_weight(vec3 c) {
    return 1.0 / (1.0 + max(karis_luma(c), 0.0));
}

void main() {
    vec2 uv = var_texcoord0;
    vec2 texel = max(u_bloom_params.zw, vec2(1e-5));

    // 5-tap box filter with Karis averaging to suppress single-pixel HDR fireflies
    vec3 c0 = max(texture(tex_input, uv).rgb, vec3(0.0));
    vec3 c1 = max(texture(tex_input, clamp(uv + vec2(-1.0, -1.0) * texel, vec2(0.0), vec2(1.0))).rgb, vec3(0.0));
    vec3 c2 = max(texture(tex_input, clamp(uv + vec2( 1.0, -1.0) * texel, vec2(0.0), vec2(1.0))).rgb, vec3(0.0));
    vec3 c3 = max(texture(tex_input, clamp(uv + vec2(-1.0,  1.0) * texel, vec2(0.0), vec2(1.0))).rgb, vec3(0.0));
    vec3 c4 = max(texture(tex_input, clamp(uv + vec2( 1.0,  1.0) * texel, vec2(0.0), vec2(1.0))).rgb, vec3(0.0));

    float w0 = karis_weight(c0) * 0.5;
    float w1 = karis_weight(c1) * 0.125;
    float w2 = karis_weight(c2) * 0.125;
    float w3 = karis_weight(c3) * 0.125;
    float w4 = karis_weight(c4) * 0.125;

    float w_sum = max(w0 + w1 + w2 + w3 + w4, 1e-5);
    vec3 col = (c0 * w0 + c1 * w1 + c2 * w2 + c3 * w3 + c4 * w4) / w_sum;

    // Soft-knee HDR threshold extraction
    float br = max(col.r, max(col.g, col.b));
    float threshold = max(u_bloom_params.x, 0.0);
    float knee = max(threshold * max(u_bloom_params.y, 0.0), 1e-5);
    float soft = clamp(br - threshold + knee, 0.0, 2.0 * knee);
    soft = (soft * soft) / (4.0 * knee + 1e-5);
    float contrib = max(soft, br - threshold) / max(br, 1e-5);

    out_color = vec4(max(col * contrib, vec3(0.0)), 1.0);
}
