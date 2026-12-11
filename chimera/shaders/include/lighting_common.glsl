#ifndef CHIMERA_LIGHTING_COMMON_GLSL
#define CHIMERA_LIGHTING_COMMON_GLSL

#include "/chimera/shaders/include/common.glsl"

#define CHIMERA_MAX_POINT_LIGHTS 16
#define CHIMERA_MAX_SPOT_LIGHTS 8

uniform chimera_lights_ubo {
    vec4 u_ambient_color;                         // rgb = color, a = intensity
    vec4 u_sky_zenith;                            // rgb = zenith, a = exposure
    vec4 u_sky_horizon;                           // rgb = horizon, a = unused
    vec4 u_sky_ground;                            // rgb = ground, a = unused
    vec4 u_sun_dir;                               // xyz = normalized light travel dir, w = cone_angle
    vec4 u_sun_color;                             // rgb = color, a = intensity
    vec4 u_point_pos[CHIMERA_MAX_POINT_LIGHTS];   // xyz = world pos, w = radius
    vec4 u_point_color[CHIMERA_MAX_POINT_LIGHTS]; // rgb = color, a = intensity
    vec4 u_spot_pos[CHIMERA_MAX_SPOT_LIGHTS];     // xyz = world pos, w = radius
    vec4 u_spot_dir[CHIMERA_MAX_SPOT_LIGHTS];     // xyz = normalized forward dir, w = cos_outer
    vec4 u_spot_color[CHIMERA_MAX_SPOT_LIGHTS];   // rgb = color, a = intensity
    vec4 u_spot_params[CHIMERA_MAX_SPOT_LIGHTS];  // x = cos_inner, yzw = unused
};

struct DirectLightResult {
    vec3 diffuse;
    vec3 specular;
    vec3 total;
};

vec3 eval_hemisphere_sky(vec3 dir) {
    vec3 d = normalize(dir);
    vec3 sky_col = (d.y >= 0.0)
        ? mix(u_sky_horizon.rgb, u_sky_zenith.rgb, pow(clamp(d.y, 0.0, 1.0), 0.65))
        : mix(u_sky_horizon.rgb, u_sky_ground.rgb, pow(clamp(-d.y, 0.0, 1.0), 0.75));

    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L = -u_sun_dir.xyz / sun_len;
        float sun_dot = max(dot(d, L), 0.0);
        sky_col += u_sun_color.rgb * u_sun_color.a * pow(sun_dot, 32.0) * 0.35;
    }
    return sky_col + u_ambient_color.rgb * u_ambient_color.a * 0.25;
}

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
        float att = clamp(1.0 - (dist / radius), 0.0, 1.0);
        att *= att;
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

        float att = clamp(1.0 - (dist / radius), 0.0, 1.0);
        att = att * att * cone * cone;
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

#endif // CHIMERA_LIGHTING_COMMON_GLSL
