#version 140

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_input;

uniform blit_params_ubo {
    vec4 u_blit_params; // x = scale, yzw = unused
};

void main() {
    vec4 src = texture(tex_input, var_texcoord0);
    out_color = vec4(src.rgb * u_blit_params.x, src.a);
}
