#version 140
#extension GL_ARB_explicit_attrib_location : require

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/procedural_normal.glsl"

uniform sampler2D tex_albedo;
uniform sampler2D tex_orm;
uniform sampler2D tex_normal;

uniform u_gbuffer_params {
    vec4 u_albedo_tint;        // rgb = tint, a = shading_model_id (0..15)
    vec4 u_pbr_params;         // x = AO, y = Roughness, z = Metallic, w = Emissive
    vec4 u_gbuffer_flags;      // x = double_sided normal flip (0/1), y = normal_map_strength, z = proc_normal_strength, w = alpha_cutoff
    vec4 u_proc_normal_params; // x = strength, y = texel_step, z = posterize_steps, w = rim_bevel
};

in vec3 var_world_pos;
in vec3 var_world_normal;
in float var_view_z;
in vec2 var_texcoord0;
in vec4 var_curr_clip;
in vec4 var_prev_clip;

layout(location = 0) out vec4 out_color0;
layout(location = 1) out vec4 out_color1;
layout(location = 2) out vec4 out_color2;
layout(location = 3) out vec4 out_color3;

vec3 apply_cotangent_normal_map(
    vec3 N, vec3 map_sample, float strength,
    vec3 dp1, vec3 dp2, vec2 duv1, vec2 duv2
) {
    vec3 t_n = map_sample * 2.0 - 1.0;
    t_n.xy *= strength;
    t_n = normalize(t_n);

    vec3 dp2perp = cross(dp2, N);
    vec3 dp1perp = cross(N, dp1);
    vec3 T = dp2perp * duv1.x + dp1perp * duv2.x;
    vec3 B = dp2perp * duv1.y + dp1perp * duv2.y;
    float invmax = inversesqrt(max(dot(T, T), dot(B, B)) + 1e-8);
    return normalize(mat3(T * invmax, B * invmax, N) * t_n);
}

void main() {
    vec3 dp1 = dFdx(var_world_pos);
    vec3 dp2 = dFdy(var_world_pos);
    vec2 duv1 = dFdx(var_texcoord0);
    vec2 duv2 = dFdy(var_texcoord0);

    vec4 albedo_sample = texture(tex_albedo, var_texcoord0);
    if (u_gbuffer_flags.w > 0.0 && albedo_sample.a < u_gbuffer_flags.w) {
        discard;
    }

    vec4 orm_sample = texture(tex_orm, var_texcoord0);
    vec3 n_map = texture(tex_normal, var_texcoord0).xyz;

    vec3 N = normalize(var_world_normal);
    if (u_gbuffer_flags.x > 0.5 && !gl_FrontFacing) {
        N = -N;
    }

    if (u_gbuffer_flags.y > 0.01) {
        N = apply_cotangent_normal_map(N, n_map, u_gbuffer_flags.y, dp1, dp2, duv1, duv2);
    }

    if (u_gbuffer_flags.z > 0.01 && var_view_z < 28.0) {
        vec4 proc_params = u_proc_normal_params;
        proc_params.x = (proc_params.x > 0.001) ? (proc_params.x * u_gbuffer_flags.z) : u_gbuffer_flags.z;
        N = perturb_normal_procedural_deriv(tex_albedo, N, var_texcoord0, proc_params, dp1, dp2, duv1, duv2);
    }

    vec2 motion = vec2(0.0);
    if (abs(var_curr_clip.w) > 1e-5 && abs(var_prev_clip.w) > 1e-5) {
        vec2 curr_uv = (var_curr_clip.xy / var_curr_clip.w) * 0.5 + 0.5;
        vec2 prev_uv = (var_prev_clip.xy / var_prev_clip.w) * 0.5 + 0.5;
        motion = curr_uv - prev_uv;
    }

    // Convert sRGB albedo texture to linear space for physically consistent lighting
    vec3 albedo = pow(max(albedo_sample.rgb, vec3(0.0)), vec3(2.2)) * u_albedo_tint.rgb;
    float shading_id = pack_shading_id(u_albedo_tint.a);

    float lum_var = luma(albedo_sample.rgb);
    float ao = clamp(orm_sample.r * u_pbr_params.x, 0.0, 1.0);
    float roughness = clamp(orm_sample.g * u_pbr_params.y + (0.5 - lum_var) * 0.14, 0.05, 0.98);
    float metallic = clamp(orm_sample.b * u_pbr_params.z, 0.0, 1.0);
    float emissive = clamp((orm_sample.a * u_pbr_params.w) / 16.0, 0.0, 1.0);

    out_color0 = vec4(albedo, shading_id);
    out_color1 = vec4(oct_encode(N), motion);
    out_color2 = vec4(ao, roughness, metallic, emissive);
    out_color3 = vec4(var_world_pos, var_view_z);
}
