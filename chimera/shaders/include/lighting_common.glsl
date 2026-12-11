#ifndef CHIMERA_LIGHTING_COMMON_GLSL
#define CHIMERA_LIGHTING_COMMON_GLSL

#include "/chimera/shaders/include/common.glsl"

#define CHIMERA_MAX_POINT_LIGHTS 16
#define CHIMERA_MAX_SPOT_LIGHTS 8

uniform chimera_lights_ubo {
#ifndef CHIMERA_SKY_ONLY
    vec4 u_ambient_color;                         // rgb = color, a = intensity
#endif
    vec4 u_sky_zenith;                            // rgb = zenith, a = exposure
    vec4 u_sky_horizon;                           // rgb = horizon, a = unused
    vec4 u_sky_ground;                            // rgb = ground, a = unused
    vec4 u_sun_dir;                               // xyz = normalized light travel dir, w = cone_angle
    vec4 u_sun_color;                             // rgb = color, a = intensity
#ifndef CHIMERA_SKY_ONLY
    vec4 u_point_pos[CHIMERA_MAX_POINT_LIGHTS];   // xyz = world pos, w = radius
    vec4 u_point_color[CHIMERA_MAX_POINT_LIGHTS]; // rgb = color, a = intensity
    vec4 u_spot_pos[CHIMERA_MAX_SPOT_LIGHTS];     // xyz = world pos, w = radius
    vec4 u_spot_dir[CHIMERA_MAX_SPOT_LIGHTS];     // xyz = normalized forward dir, w = cos_outer
    vec4 u_spot_color[CHIMERA_MAX_SPOT_LIGHTS];   // rgb = color, a = intensity
    vec4 u_spot_params[CHIMERA_MAX_SPOT_LIGHTS];  // x = cos_inner, yzw = unused
#endif
};

struct DirectLightResult {
    vec3 diffuse;
    vec3 specular;
    vec3 total;
};

vec3 eval_sky_radiance(vec3 rd) {
    vec3 d = normalize(rd);
    float up = clamp(d.y, 0.0, 1.0);
    float horizon_pow = pow(1.0 - up, 2.6);
    vec3 sky = mix(u_sky_zenith.rgb, u_sky_horizon.rgb, horizon_pow);

    if (d.y < 0.0) {
        sky = mix(u_sky_horizon.rgb * 0.55, u_sky_ground.rgb, clamp(-d.y * 3.0, 0.0, 1.0));
    }

    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L = -u_sun_dir.xyz / sun_len;
        float sun_cos = max(dot(d, L), 0.0);
        sky += u_sun_color.rgb * pow(sun_cos, 12.0) * 0.38;
        sky += u_sun_color.rgb * smoothstep(0.9975, 0.9994, sun_cos) * 6.0;
    }
    return sky;
}

#ifndef CHIMERA_SKY_ONLY
vec3 eval_hemisphere_sky(vec3 dir) {
    return eval_sky_radiance(dir) + u_ambient_color.rgb * u_ambient_color.a * 0.20;
}
#endif

float point_light_attenuation(float dist, float radius) {
    float r = max(radius, 0.01);
    float ratio = clamp(dist / r, 0.0, 1.0);
    float window = 1.0 - ratio * ratio;
    window = window * window;
    return window / (dist * dist + 0.35);
}

float eval_area_box_attenuation(
    vec3 world_pos, vec3 box_center, vec3 half_extents, float falloff, out vec3 out_to_light
) {
    vec3 rel = world_pos - box_center;
    vec3 clamped = clamp(rel, -half_extents, half_extents);
    vec3 closest = box_center + clamped;
    vec3 delta = closest - world_pos;
    float dist = length(delta);
    if (dist > 1e-4) {
        out_to_light = delta / dist;
    } else {
        out_to_light = vec3(0.0, 1.0, 0.0);
    }
    return 1.0 - smoothstep(0.0, max(falloff, 0.05), dist);
}

float eval_halftone_factor(vec2 frag_coord, float lit_term, float strength, float cell_px) {
    if (strength <= 0.001) return lit_term;
    const float c = 0.70710678;
    vec2 rot_p = vec2(frag_coord.x * c - frag_coord.y * c, frag_coord.x * c + frag_coord.y * c);
    vec2 cell = fract(rot_p / max(cell_px, 3.0)) - 0.5;
    float dist = length(cell);

    float band = smoothstep(0.04, 0.22, lit_term) * (1.0 - smoothstep(0.45, 0.70, lit_term));
    float dot_radius = mix(0.44, 0.08, clamp(lit_term * 1.45, 0.0, 1.0));
    float dot_mask = smoothstep(dot_radius - 0.06, dot_radius + 0.06, dist);

    float stylized = mix(lit_term, lit_term * mix(0.42, 1.12, dot_mask), band * strength);
    return clamp(stylized, 0.0, 1.0);
}

#ifndef CHIMERA_SKY_ONLY
void chimera_accum_pbr_light(
    vec3 N, vec3 V, vec3 L, vec3 radiance,
    vec3 albedo, float roughness, float metallic, vec3 F0,
    inout vec3 out_diff, inout vec3 out_spec
) {
    float NdotL = max(dot(N, L), 0.0);
    if (NdotL <= 0.0) return;

    vec3 H = normalize(V + L);
    float NDF = distribution_ggx(N, H, roughness);
    float G = geometry_smith(N, V, L, roughness);
    vec3 F = fresnel_schlick(max(dot(H, V), 0.0), F0);

    vec3 kS = F;
    vec3 kD = (vec3(1.0) - kS) * (1.0 - metallic);

    float denom = 4.0 * max(dot(N, V), 0.001) * NdotL + 0.001;
    vec3 spec_brdf = (NDF * G * F) / denom;

    out_diff += kD * (albedo * CHIMERA_INV_PI) * radiance * NdotL;
    out_spec += spec_brdf * radiance * NdotL;
}

DirectLightResult eval_pbr_direct(
    vec3 world_pos, vec3 N, vec3 V,
    vec3 albedo, float roughness, float metallic,
    float sun_shadow_vis
) {
    DirectLightResult res;
    res.diffuse = vec3(0.0);
    res.specular = vec3(0.0);

    float r = clamp(roughness, 0.04, 1.0);
    float m = clamp(metallic, 0.0, 1.0);
    vec3 F0 = mix(vec3(0.04), albedo, m);

    // Directional Sun
    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0 && sun_shadow_vis > 0.0001) {
        vec3 L_sun = -u_sun_dir.xyz / sun_len;
        vec3 sun_rad = u_sun_color.rgb * u_sun_color.a * sun_shadow_vis;
        chimera_accum_pbr_light(N, V, L_sun, sun_rad, albedo, r, m, F0, res.diffuse, res.specular);
    }

    // Point Lights
    for (int i = 0; i < CHIMERA_MAX_POINT_LIGHTS; i++) {
        float radius = u_point_pos[i].w;
        if (radius <= 0.0) continue;

        vec3 to_light = u_point_pos[i].xyz - world_pos;
        float dist = length(to_light);
        if (dist >= radius || dist < 0.0001) continue;

        vec3 L = to_light / dist;
        float att = point_light_attenuation(dist, radius);
        vec3 rad = u_point_color[i].rgb * u_point_color[i].a * att;
        chimera_accum_pbr_light(N, V, L, rad, albedo, r, m, F0, res.diffuse, res.specular);
    }

    // Spot Lights
    for (int i = 0; i < CHIMERA_MAX_SPOT_LIGHTS; i++) {
        float radius = u_spot_pos[i].w;
        if (radius <= 0.0) continue;

        vec3 to_light = u_spot_pos[i].xyz - world_pos;
        float dist = length(to_light);
        if (dist >= radius || dist < 0.0001) continue;

        vec3 L = to_light / dist;
        float cos_theta = dot(-L, normalize(u_spot_dir[i].xyz));
        float cos_outer = u_spot_dir[i].w;
        float cos_inner = max(u_spot_params[i].x, cos_outer + 0.001);
        float cone = clamp((cos_theta - cos_outer) / (cos_inner - cos_outer), 0.0, 1.0);
        if (cone <= 0.0) continue;

        float att = point_light_attenuation(dist, radius) * cone * cone;
        vec3 rad = u_spot_color[i].rgb * u_spot_color[i].a * att;
        chimera_accum_pbr_light(N, V, L, rad, albedo, r, m, F0, res.diffuse, res.specular);
    }

    res.total = res.diffuse + res.specular;
    return res;
}

vec3 eval_subsurface_direct(vec3 world_pos, vec3 N, vec3 V, vec3 albedo, vec3 sss_tint, float wrap, float sun_shadow_vis) {
    vec3 out_sss = vec3(0.0);
    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L = -u_sun_dir.xyz / sun_len;
        float wrap_n = clamp((dot(N, L) + wrap) / (1.0 + wrap), 0.0, 1.0);
        float back = pow(clamp(dot(V, -L), 0.0, 1.0), 3.0);
        vec3 sun_rad = u_sun_color.rgb * u_sun_color.a * sun_shadow_vis;
        out_sss += sun_rad * (albedo * wrap_n * 0.35 + sss_tint * back * 0.65);
    }
    for (int i = 0; i < CHIMERA_MAX_POINT_LIGHTS; i++) {
        float radius = u_point_pos[i].w;
        if (radius <= 0.0) continue;
        vec3 to_light = u_point_pos[i].xyz - world_pos;
        float dist = length(to_light);
        if (dist >= radius || dist < 0.0001) continue;
        vec3 L = to_light / dist;
        float att = clamp(1.0 - (dist / radius), 0.0, 1.0);
        att *= att;
        float wrap_n = clamp((dot(N, L) + wrap) / (1.0 + wrap), 0.0, 1.0);
        float back = pow(clamp(dot(V, -L), 0.0, 1.0), 3.0);
        out_sss += u_point_color[i].rgb * u_point_color[i].a * att * (albedo * wrap_n * 0.25 + sss_tint * back * 0.5);
    }
    return out_sss;
}

vec3 eval_probe_irradiance(vec3 world_pos, float sun_vis) {
    vec3 irr = u_ambient_color.rgb * u_ambient_color.a + eval_hemisphere_sky(vec3(0.0, 1.0, 0.0)) * 0.35;
    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L = -u_sun_dir.xyz / sun_len;
        float up_n = clamp(L.y * 0.5 + 0.5, 0.15, 1.0);
        irr += u_sun_color.rgb * u_sun_color.a * sun_vis * up_n * CHIMERA_INV_PI;
    }
    for (int i = 0; i < CHIMERA_MAX_POINT_LIGHTS; i++) {
        float radius = u_point_pos[i].w;
        if (radius <= 0.0) continue;
        float dist = length(u_point_pos[i].xyz - world_pos);
        if (dist >= radius) continue;
        float att = clamp(1.0 - (dist / radius), 0.0, 1.0);
        irr += u_point_color[i].rgb * u_point_color[i].a * (att * att) * 0.5;
    }
    for (int i = 0; i < CHIMERA_MAX_SPOT_LIGHTS; i++) {
        float radius = u_spot_pos[i].w;
        if (radius <= 0.0) continue;
        vec3 to_p = world_pos - u_spot_pos[i].xyz;
        float dist = length(to_p);
        if (dist >= radius || dist < 0.0001) continue;
        float cos_theta = dot(to_p / dist, normalize(u_spot_dir[i].xyz));
        float cos_outer = u_spot_dir[i].w;
        float cos_inner = max(u_spot_params[i].x, cos_outer + 0.001);
        float cone = clamp((cos_theta - cos_outer) / (cos_inner - cos_outer), 0.0, 1.0);
        float att = clamp(1.0 - (dist / radius), 0.0, 1.0);
        irr += u_spot_color[i].rgb * u_spot_color[i].a * (att * att * cone) * 0.5;
    }
    return irr;
}
#endif // CHIMERA_SKY_ONLY

#endif // CHIMERA_LIGHTING_COMMON_GLSL
