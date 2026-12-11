#version 140

uniform sampler2D tex_src;

uniform chimera_hiz_ubo {
    vec4 u_hiz_params; // x = 1/src_w, y = 1/src_h, z = 0.0 if hardware depth else 1.0, w = 0.0
};

in vec2 var_texcoord0;

out vec4 out_color;

void main() {
    vec2 inv_src = u_hiz_params.xy;
    vec2 half_px = inv_src * 0.5;
    vec2 uv_min = half_px;
    vec2 uv_max = vec2(1.0) - half_px;

    vec4 s0 = texture(tex_src, clamp(var_texcoord0 + vec2(-half_px.x, -half_px.y), uv_min, uv_max));
    vec4 s1 = texture(tex_src, clamp(var_texcoord0 + vec2( half_px.x, -half_px.y), uv_min, uv_max));
    vec4 s2 = texture(tex_src, clamp(var_texcoord0 + vec2(-half_px.x,  half_px.y), uv_min, uv_max));
    vec4 s3 = texture(tex_src, clamp(var_texcoord0 + vec2( half_px.x,  half_px.y), uv_min, uv_max));

    float d_min = min(min(s0.r, s1.r), min(s2.r, s3.r));
    float d_max;
    if (u_hiz_params.z < 0.5) {
        d_max = max(max(s0.r, s1.r), max(s2.r, s3.r));
    } else {
        d_max = max(max(s0.g, s1.g), max(s2.g, s3.g));
    }

    out_color = vec4(d_min, d_max, 0.0, 1.0);
}
