#version 140

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_input;

uniform tonemap_params_ubo {
    vec4 u_tonemap_params; // x = exposure, y = curve (0=ACES, 1=Reinhard, 2=AgX), z = vignette, w = gamma
};

vec3 tonemap_aces(vec3 x) {
    float a = 2.51;
    float b = 0.03;
    float c = 2.43;
    float d = 0.59;
    float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

vec3 tonemap_reinhard(vec3 x) {
    return x / (vec3(1.0) + x);
}

vec3 agx_contrast_approx(vec3 x) {
    vec3 x2 = x * x;
    vec3 x4 = x2 * x2;
    return 15.5 * x4 * x2
         - 40.14 * x4 * x
         + 31.96 * x4
         - 6.868 * x2 * x
         + 0.4298 * x2
         + 0.1191 * x
         - 0.00232;
}

vec3 tonemap_agx(vec3 val) {
    const mat3 agx_mat = mat3(
        vec3(0.84247906, 0.04232824, 0.04237565),
        vec3(0.07843360, 0.87846864, 0.07843360),
        vec3(0.07922375, 0.07916613, 0.87914297)
    );
    const mat3 agx_mat_inv = mat3(
        vec3( 1.19687900, -0.05289685, -0.05297163),
        vec3(-0.09802088,  1.15190313, -0.09804345),
        vec3(-0.09902974, -0.09896118,  1.15107367)
    );
    const float min_ev = -12.47393;
    const float max_ev = 4.026069;

    val = agx_mat * max(val, vec3(1e-6));
    val = clamp(log2(max(val, vec3(1e-6))), min_ev, max_ev);
    val = (val - min_ev) / (max_ev - min_ev);
    val = agx_contrast_approx(val);
    val = agx_mat_inv * val;
    // Convert AgX sRGB curve back to linear so final gamma step applies uniformly
    return pow(clamp(val, 0.0, 1.0), vec3(2.2));
}

void main() {
    vec2 uv = var_texcoord0;
    vec4 src = texture(tex_input, uv);
    vec3 col = max(src.rgb, vec3(0.0)) * max(u_tonemap_params.x, 0.0);

    // Optional radial vignette in linear space
    float vig_strength = max(u_tonemap_params.z, 0.0);
    if (vig_strength > 0.0001) {
        vec2 d = uv - vec2(0.5);
        float vig = clamp(1.0 - dot(d, d) * 2.2 * vig_strength, 0.0, 1.0);
        col *= vig;
    }

    int curve = int(u_tonemap_params.y + 0.5);
    if (curve == 1) {
        col = tonemap_reinhard(col);
    } else if (curve == 2) {
        col = tonemap_agx(col);
    } else {
        col = tonemap_aces(col);
    }

    float inv_gamma = 1.0 / max(u_tonemap_params.w, 0.1);
    col = pow(clamp(col, 0.0, 1.0), vec3(inv_gamma));

    out_color = vec4(col, src.a);
}
