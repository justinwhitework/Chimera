#ifndef CHIMERA_PROCEDURAL_NORMAL_GLSL
#define CHIMERA_PROCEDURAL_NORMAL_GLSL

float chimera_sample_height(sampler2D tex_albedo, vec2 uv) {
    vec4 c = textureLod(tex_albedo, uv, 0.0);
    return mix(dot(c.rgb, vec3(0.2126, 0.7152, 0.0722)), c.b, 0.35);
}

// proc_params: x = strength (0 disables), y = texel_step (e.g. 1/512), z = posterize_steps (0 = smooth), w = rim_bevel
vec3 perturb_normal_procedural_deriv(
    sampler2D tex_albedo, vec3 N, vec2 uv, vec4 proc_params,
    vec3 dp1, vec3 dp2, vec2 duv1, vec2 duv2
) {
    float strength = proc_params.x;
    if (strength <= 0.001) {
        return normalize(N);
    }

    float px = max(proc_params.y, 1.0 / 2048.0);
    float step_uv = px * 1.5;

    // 5-tap cross-gradient height derivative
    float h_l = chimera_sample_height(tex_albedo, uv - vec2(step_uv, 0.0));
    float h_r = chimera_sample_height(tex_albedo, uv + vec2(step_uv, 0.0));
    float h_d = chimera_sample_height(tex_albedo, uv - vec2(0.0, step_uv));
    float h_u = chimera_sample_height(tex_albedo, uv + vec2(0.0, step_uv));

    float gx = h_r - h_l;
    float gy = h_u - h_d;
    vec3 t_n = normalize(vec3(-gx * strength, -gy * strength, 1.0));

    float steps = proc_params.z;
    if (steps >= 1.0) {
        t_n.xy = floor(t_n.xy * steps + 0.5) / steps;
        t_n = normalize(t_n);
    }

    float rim_w = proc_params.w;
    if (rim_w > 0.001) {
        float a_l = textureLod(tex_albedo, uv - vec2(px, 0.0), 0.0).a;
        float a_r = textureLod(tex_albedo, uv + vec2(px, 0.0), 0.0).a;
        float a_d = textureLod(tex_albedo, uv - vec2(0.0, px), 0.0).a;
        float a_u = textureLod(tex_albedo, uv + vec2(0.0, px), 0.0).a;
        vec2 rim_bias = vec2(
            (a_l < 0.1 ? -1.0 : 0.0) + (a_r < 0.1 ? 1.0 : 0.0),
            (a_d < 0.1 ? -1.0 : 0.0) + (a_u < 0.1 ? 1.0 : 0.0)
        );
        if (dot(rim_bias, rim_bias) > 0.01) {
            t_n = normalize(vec3(t_n.xy + rim_bias * rim_w, t_n.z));
        }
    }

    vec3 dp2perp = cross(dp2, N);
    vec3 dp1perp = cross(N, dp1);
    vec3 T = dp2perp * duv1.x + dp1perp * duv2.x;
    vec3 B = dp2perp * duv1.y + dp1perp * duv2.y;
    float invmax = inversesqrt(max(dot(T, T), dot(B, B)) + 1e-8);
    return normalize(mat3(T * invmax, B * invmax, N) * t_n);
}

vec3 perturb_normal_procedural(sampler2D tex_albedo, vec3 N, vec3 world_pos, vec2 uv, vec4 proc_params) {
    vec3 dp1 = dFdx(world_pos);
    vec3 dp2 = dFdy(world_pos);
    vec2 duv1 = dFdx(uv);
    vec2 duv2 = dFdy(uv);
    return perturb_normal_procedural_deriv(tex_albedo, N, uv, proc_params, dp1, dp2, duv1, duv2);
}

#endif // CHIMERA_PROCEDURAL_NORMAL_GLSL
