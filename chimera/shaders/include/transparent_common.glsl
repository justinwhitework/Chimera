#ifndef CHIMERA_TRANSPARENT_COMMON_GLSL
#define CHIMERA_TRANSPARENT_COMMON_GLSL

#include "/chimera/shaders/include/common.glsl"

bool ray_box_intersect(vec3 ro, vec3 rd, vec3 bmin, vec3 bmax, out float t_near, out float t_far) {
    vec3 inv_rd = 1.0 / (rd + sign(rd) * 1e-6 + vec3(1e-7));
    vec3 t0 = (bmin - ro) * inv_rd;
    vec3 t1 = (bmax - ro) * inv_rd;
    vec3 tmin = min(t0, t1);
    vec3 tmax = max(t0, t1);
    t_near = max(max(tmin.x, tmin.y), tmin.z);
    t_far = min(min(tmax.x, tmax.y), tmax.z);
    return t_far > max(t_near, 0.0);
}

void clip_depth_interval(float t_enter, float t_exit, float scene_dist, out float t_min, out float t_max) {
    t_min = max(0.0, t_enter);
    t_max = min(t_exit, scene_dist);
}

float henyey_greenstein(float cos_theta, float g) {
    float g2 = g * g;
    float denom = max(1.0 + g2 - 2.0 * g * cos_theta, 0.001);
    return (1.0 - g2) / (4.0 * CHIMERA_PI * pow(denom, 1.5));
}

// Analytical height-exponential + distance fog: fog_params = vec4(density, height_falloff, base_height, start_dist)
vec3 eval_analytic_height_fog(vec3 cam_pos, vec3 hit_pos, vec4 fog_color, vec4 fog_params, out float out_transmittance) {
    vec3 diff = hit_pos - cam_pos;
    float dist = length(diff);
    float eff_dist = max(dist - fog_params.w, 0.0);
    if (eff_dist <= 0.0001 || fog_params.x <= 0.0001) {
        out_transmittance = 1.0;
        return vec3(0.0);
    }

    float dy = diff.y;
    float falloff = max(fog_params.y, 0.001);
    float h0 = cam_pos.y - fog_params.z;
    float c = fog_params.x * eff_dist * exp(-falloff * max(h0, -10.0));
    float optical_depth = (abs(dy * falloff) > 0.001)
        ? c * (1.0 - exp(-dy * falloff)) / (dy * falloff)
        : c;

    out_transmittance = exp(-clamp(optical_depth, 0.0, 25.0));
    return fog_color.rgb * (1.0 - out_transmittance);
}

vec2 compute_refraction_uv(vec2 screen_uv, vec3 N_view, float ior_offset, float thickness) {
    vec2 offset = N_view.xy * ior_offset * clamp(thickness, 0.02, 2.0);
    return clamp(screen_uv - offset, vec2(0.002), vec2(0.998));
}

vec3 sample_frosted_background(sampler2D tex_bg, vec2 uv, vec2 texel_size, float roughness, float seed) {
    if (roughness <= 0.02) {
        return textureLod(tex_bg, uv, 0.0).rgb;
    }
    float radius = roughness * roughness * 18.0;
    float ang = seed * 6.2831853;
    float cs = cos(ang);
    float sn = sin(ang);
    vec2 d0 = vec2(cs, sn) * texel_size * radius;
    vec2 d1 = vec2(-sn, cs) * texel_size * radius;

    vec3 c = textureLod(tex_bg, uv, 0.0).rgb * 0.36;
    c += textureLod(tex_bg, clamp(uv + d0, vec2(0.002), vec2(0.998)), 0.0).rgb * 0.16;
    c += textureLod(tex_bg, clamp(uv - d0, vec2(0.002), vec2(0.998)), 0.0).rgb * 0.16;
    c += textureLod(tex_bg, clamp(uv + d1, vec2(0.002), vec2(0.998)), 0.0).rgb * 0.16;
    c += textureLod(tex_bg, clamp(uv - d1, vec2(0.002), vec2(0.998)), 0.0).rgb * 0.16;
    return c;
}

vec3 beer_lambert_transmittance(vec3 absorption_rgb, float thickness) {
    return exp(-max(absorption_rgb, vec3(0.0)) * max(thickness, 0.0));
}

float noise3d(vec3 p) {
    vec3 i = floor(p);
    vec3 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);

    float n000 = hash13(i + vec3(0.0, 0.0, 0.0));
    float n100 = hash13(i + vec3(1.0, 0.0, 0.0));
    float n010 = hash13(i + vec3(0.0, 1.0, 0.0));
    float n110 = hash13(i + vec3(1.0, 1.0, 0.0));
    float n001 = hash13(i + vec3(0.0, 0.0, 1.0));
    float n101 = hash13(i + vec3(1.0, 0.0, 1.0));
    float n011 = hash13(i + vec3(0.0, 1.0, 1.0));
    float n111 = hash13(i + vec3(1.0, 1.0, 1.0));

    float nx00 = mix(n000, n100, f.x);
    float nx10 = mix(n010, n110, f.x);
    float nx01 = mix(n001, n101, f.x);
    float nx11 = mix(n011, n111, f.x);
    return mix(mix(nx00, nx10, f.y), mix(nx01, nx11, f.y), f.z);
}

float fbm3d(vec3 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 3; i++) {
        v += a * noise3d(p);
        p = p * 2.03 + vec3(17.1, 31.7, 11.3);
        a *= 0.5;
    }
    return v;
}

#endif // CHIMERA_TRANSPARENT_COMMON_GLSL
