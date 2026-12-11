#version 140

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_scene;
uniform sampler2D tex_bloom;

uniform bloom_comp_ubo {
    vec4 u_bloom_comp; // x = intensity, yzw = 0.0
};

void main() {
    vec4 scene = texture(tex_scene, var_texcoord0);
    vec3 bloom = texture(tex_bloom, var_texcoord0).rgb;
    out_color = vec4(scene.rgb + bloom * max(u_bloom_comp.x, 0.0), scene.a);
}
