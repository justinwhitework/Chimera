#version 140

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_sdf;

void main() {
    out_color = textureLod(tex_sdf, var_texcoord0, 0.0);
}
