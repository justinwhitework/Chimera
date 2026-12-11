#version 140

#include "/chimera/shaders/include/common.glsl"

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_input;
uniform sampler2D tex_gbuffer_pos;

uniform fx_aa_ubo {
    vec4 u_aa_params; // x = inv_w, y = inv_h, z = denoise_strength, w = fxaa_strength
};

float tm_luma(vec3 c) {
    float l = luma(max(c, vec3(0.0)));
    return l / (1.0 + l);
}

void main() {
    vec2 inv = max(u_aa_params.xy, vec2(1e-5));
    float denoise_mix = clamp(u_aa_params.z, 0.0, 1.0);
    float fxaa_mix = clamp(u_aa_params.w, 0.0, 1.0);

    vec3 rgbM = textureLod(tex_input, var_texcoord0, 0.0).rgb;
    float dM = textureLod(tex_gbuffer_pos, var_texcoord0, 0.0).a;

    // 4-tap cardinal neighborhood for depth-aware firefly suppression + FXAA
    vec3 rgbN = textureLod(tex_input, var_texcoord0 + vec2( 0.0,  1.0) * inv, 0.0).rgb;
    vec3 rgbS = textureLod(tex_input, var_texcoord0 + vec2( 0.0, -1.0) * inv, 0.0).rgb;
    vec3 rgbE = textureLod(tex_input, var_texcoord0 + vec2( 1.0,  0.0) * inv, 0.0).rgb;
    vec3 rgbW = textureLod(tex_input, var_texcoord0 + vec2(-1.0,  0.0) * inv, 0.0).rgb;

    float dN = textureLod(tex_gbuffer_pos, var_texcoord0 + vec2( 0.0,  1.0) * inv, 0.0).a;
    float dS = textureLod(tex_gbuffer_pos, var_texcoord0 + vec2( 0.0, -1.0) * inv, 0.0).a;
    float dE = textureLod(tex_gbuffer_pos, var_texcoord0 + vec2( 1.0,  0.0) * inv, 0.0).a;
    float dW = textureLod(tex_gbuffer_pos, var_texcoord0 + vec2(-1.0,  0.0) * inv, 0.0).a;

    float d_scale = max(dM * 0.08, 0.15);
    float wN = exp(-abs(dM - dN) / d_scale);
    float wS = exp(-abs(dM - dS) / d_scale);
    float wE = exp(-abs(dM - dE) / d_scale);
    float wW = exp(-abs(dM - dW) / d_scale);
    float wSum = max(wN + wS + wE + wW, 1e-4);
    vec3 avg4 = (rgbN * wN + rgbS * wS + rgbE * wE + rgbW * wW) / wSum;

    vec3 n_min = min(min(rgbN, rgbS), min(rgbE, rgbW));
    vec3 n_max = max(max(rgbN, rgbS), max(rgbE, rgbW));
    vec3 clamped = clamp(rgbM, n_min * 0.85, n_max * 1.15);
    vec3 denoised = mix(rgbM, mix(clamped, avg4, 0.18), denoise_mix);

    // Lightweight FXAA on tone-mapped luminance
    float lumaM = tm_luma(denoised);
    float lumaN = tm_luma(rgbN);
    float lumaS = tm_luma(rgbS);
    float lumaE = tm_luma(rgbE);
    float lumaW = tm_luma(rgbW);

    float lumaMin = min(lumaM, min(min(lumaN, lumaS), min(lumaE, lumaW)));
    float lumaMax = max(lumaM, max(max(lumaN, lumaS), max(lumaE, lumaW)));
    float lumaRange = lumaMax - lumaMin;

    if (lumaRange < max(0.0312, lumaMax * 0.125) || fxaa_mix <= 0.001) {
        out_color = vec4(denoised, 1.0);
        return;
    }

    float lumaNW = tm_luma(textureLod(tex_input, var_texcoord0 + vec2(-1.0,  1.0) * inv, 0.0).rgb);
    float lumaNE = tm_luma(textureLod(tex_input, var_texcoord0 + vec2( 1.0,  1.0) * inv, 0.0).rgb);
    float lumaSW = tm_luma(textureLod(tex_input, var_texcoord0 + vec2(-1.0, -1.0) * inv, 0.0).rgb);
    float lumaSE = tm_luma(textureLod(tex_input, var_texcoord0 + vec2( 1.0, -1.0) * inv, 0.0).rgb);

    vec2 dir;
    dir.x = -((lumaNW + lumaNE) - (lumaSW + lumaSE));
    dir.y =  ((lumaNW + lumaSW) - (lumaNE + lumaSE));

    float dirReduce = max((lumaNW + lumaNE + lumaSW + lumaSE) * 0.03125, 0.0078125);
    float rcpDirMin = 1.0 / (min(abs(dir.x), abs(dir.y)) + dirReduce);
    dir = clamp(dir * rcpDirMin, vec2(-4.0), vec2(4.0)) * inv;

    vec3 rgbA = 0.5 * (
        textureLod(tex_input, var_texcoord0 + dir * (1.0 / 3.0 - 0.5), 0.0).rgb +
        textureLod(tex_input, var_texcoord0 + dir * (2.0 / 3.0 - 0.5), 0.0).rgb
    );
    vec3 rgbB = rgbA * 0.5 + 0.25 * (
        textureLod(tex_input, var_texcoord0 + dir * -0.5, 0.0).rgb +
        textureLod(tex_input, var_texcoord0 + dir *  0.5, 0.0).rgb
    );

    float lumaB = tm_luma(rgbB);
    vec3 aa_rgb = (lumaB < lumaMin || lumaB > lumaMax) ? rgbA : rgbB;

    out_color = vec4(mix(denoised, aa_rgb, fxaa_mix), 1.0);
}
