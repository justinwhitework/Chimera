#version 140

#define CHIMERA_SKIP_SDF_UBO
#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"
#include "/chimera/shaders/include/lighting_common.glsl"

in vec2 var_texcoord0;
out vec4 out_fragColor; // rgb = direct lightfield irradiance, a = fuzzy SDF distance (m)

uniform sampler2D tex_sdf_dyn;

uniform chimera_area_lights_ubo {
    vec4 u_area_pos[4];
    vec4 u_area_ext[4];
    vec4 u_area_color[4];
};

uniform u_probe_ubo {
    vec4 u_h1_cascades[4];
    vec4 u_probe_params; // x = shadow_steps, yzw = unused
};

void main() {
    int lod;
    ivec3 v = h1_uv_to_cascade_ivec3(var_texcoord0, lod);
    if (lod < 0) {
        out_fragColor = vec4(0.0);
        return;
    }

    vec4 org = h1_pick_origin(lod, u_h1_cascades[0], u_h1_cascades[1], u_h1_cascades[2], u_h1_cascades[3]);
    vec3 world_pos = h1_voxel_to_world(v, org);

    vec3 sky_amb = mix(u_sky_horizon.rgb, u_sky_zenith.rgb, 0.45) * u_ambient_color.a + u_ambient_color.rgb * u_ambient_color.a * 0.25;
    vec3 irradiance = sky_amb;

    // Directional Sun with SDF cone shadow
    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L_sun = -u_sun_dir.xyz / sun_len;
        float sun_vis = h1_trace_sdf_shadow(
            tex_sdf_dyn, world_pos, L_sun,
            max(0.75 * org.w, 0.25), 36.0, 0.09, u_h1_cascades
        );
        irradiance += u_sun_color.rgb * u_sun_color.a * sun_vis * 0.42;
    }

    // Point Lights
    for (int i = 0; i < CHIMERA_MAX_POINT_LIGHTS; ++i) {
        float radius = u_point_pos[i].w;
        if (radius <= 0.0) continue;
        float dist = length(u_point_pos[i].xyz - world_pos);
        if (dist < radius) {
            float att = point_light_attenuation(dist, radius);
            irradiance += u_point_color[i].rgb * u_point_color[i].a * att * 0.65;
        }
    }

    // Spot Lights
    for (int i = 0; i < CHIMERA_MAX_SPOT_LIGHTS; ++i) {
        float radius = u_spot_pos[i].w;
        if (radius <= 0.0) continue;
        vec3 to_l = u_spot_pos[i].xyz - world_pos;
        float dist = length(to_l);
        if (dist < radius && dist > 1e-4) {
            float att = point_light_attenuation(dist, radius);
            float cos_theta = dot(-to_l / dist, normalize(u_spot_dir[i].xyz));
            float cos_outer = u_spot_dir[i].w;
            float cos_inner = max(u_spot_params[i].x, cos_outer + 0.001);
            float spot = smoothstep(cos_outer, cos_inner, cos_theta);
            irradiance += u_spot_color[i].rgb * u_spot_color[i].a * att * spot * 0.65;
        }
    }

    // Area Box Lights
    for (int i = 0; i < 4; ++i) {
        if (u_area_pos[i].w <= 0.5) continue;
        vec3 to_l;
        float att = eval_area_box_attenuation(world_pos, u_area_pos[i].xyz, u_area_ext[i].xyz, u_area_ext[i].w, to_l);
        irradiance += u_area_color[i].rgb * u_area_color[i].a * att * 0.55;
    }

    float fuzzy_sdf = h1_sample_geo_sdf(tex_sdf_dyn, world_pos, u_h1_cascades).a;
    out_fragColor = vec4(irradiance, fuzzy_sdf + min(u_probe_params.x, 0.0));
}
