#version 140

#define CHIMERA_SKIP_SDF_UBO
#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"

in vec2 var_texcoord0;
out vec4 out_color;

uniform sampler2D tex_prev_voxel_rad;
uniform sampler2D tex_lightfield;
uniform sampler2D tex_lit;
uniform sampler2D tex_gbuffer_pbr;
uniform sampler2D tex_gbuffer_pos;

uniform chimera_inject_ubo {
    mat4 u_mtx_view_proj;
    vec4 u_camera_pos;
    vec4 u_frame_params;
    vec4 u_h1_cascades[4];
    vec4 u_h1_rad_origins[4];
    vec4 u_h1_shifts[4];
    vec4 u_inject_params; // x = emissive_thresh, y = emissive_boost, z = decay, w = bounce_gain
};

void main() {
    int lod;
    ivec3 v = h1_uv_to_cascade_ivec3(var_texcoord0, lod);
    if (lod < 0) {
        out_color = vec4(0.0);
        return;
    }

    vec4 org = h1_pick_origin(lod, u_h1_cascades[0], u_h1_cascades[1], u_h1_cascades[2], u_h1_cascades[3]);
    vec3 world_pos = h1_voxel_to_world(v, org);
    vec4 lf = textureLod(tex_lightfield, var_texcoord0, 0.0);
    float decay = clamp(u_inject_params.z, 0.0, 1.0);

    // Reproject previous radiosity clipmap using integer voxel shift
    vec3 shift = h1_pick_origin(lod, u_h1_shifts[0], u_h1_shifts[1], u_h1_shifts[2], u_h1_shifts[3]).xyz;
    ivec3 cdim = h1_cascade_ivec3_dim(lod);
    ivec3 prev_v = v + ivec3(round(shift));
    bool prev_valid = (u_h1_shifts[0].w > 0.5)
        && prev_v.x >= 0 && prev_v.x < cdim.x
        && prev_v.y >= 0 && prev_v.y < cdim.y
        && prev_v.z >= 0 && prev_v.z < cdim.z;

    vec4 prev_rad = vec4(lf.rgb, lf.a);
    if (prev_valid) {
        vec4 p_sample = textureLod(tex_prev_voxel_rad, h1_cascade_ivec3_to_uv(lod, prev_v), 0.0);
        if (!any(isnan(p_sample)) && !any(isinf(p_sample))) {
            prev_rad = p_sample;
        }
    } else {
        vec4 fallback_rad = h1_sample_radiance(tex_prev_voxel_rad, world_pos, u_h1_rad_origins);
        prev_rad.rgb = mix(lf.rgb, fallback_rad.rgb, 0.5);
    }

    // Blend lightfield baseline + temporal radiosity decay
    vec3 base_rad = mix(prev_rad.rgb * decay, lf.rgb, 0.22);

    float clip_w;
    vec3 proj = project_world_to_uv(world_pos, u_mtx_view_proj, clip_w);
    if (clip_w <= 0.001 || !uv_in_bounds(proj.xy)) {
        out_color = vec4(max(base_rad, vec3(0.0)), lf.a);
        return;
    }

    // 7-tap neighborhood probe + jittered probe to match visible G-Buffer geometry and carve empty air
    float vs = org.w;
    float r_tap = (lod == 0) ? 0.004 : (lod == 1) ? 0.009 : 0.016;
    float jx = (hash12(var_texcoord0 * 997.0 + u_frame_params.x * 13.0) - 0.5) * r_tap;
    float jy = (hash12(var_texcoord0 * 641.0 + u_frame_params.x * 29.0) - 0.5) * r_tap;

    vec2 TAPS[8] = vec2[8](
        vec2( 0.0,  0.0),
        vec2( r_tap,  0.0), vec2(-r_tap,  0.0), vec2( 0.0,  r_tap), vec2( 0.0, -r_tap),
        vec2( r_tap,  r_tap), vec2(-r_tap, -r_tap),
        vec2( jx, jy )
    );

    float cam_to_vox = length(world_pos - u_camera_pos.xyz);
    float best_dist = 1e9;
    vec2 best_uv = proj.xy;
    float min_surf_dist = 1e9;

    for (int i = 0; i < 8; ++i) {
        vec2 suv = clamp(proj.xy + TAPS[i], vec2(0.001), vec2(0.999));
        vec4 gp = textureLod(tex_gbuffer_pos, suv, 0.0);
        if (any(isnan(gp)) || any(isinf(gp)) || gp.a <= 0.001 || gp.a > 175.0) continue;
        float d_vox = length(world_pos - gp.rgb);
        if (d_vox < best_dist) {
            best_dist = d_vox;
            best_uv = suv;
        }
        min_surf_dist = min(min_surf_dist, length(gp.rgb - u_camera_pos.xyz));
    }

    // Voxel overlaps visible surface -> inject HDR surface bounce & emissive boost
    if (best_dist <= vs * 1.25) {
        vec3 lit_col = textureLod(tex_lit, best_uv, 0.0).rgb;
        if (any(isnan(lit_col)) || any(isinf(lit_col))) lit_col = vec3(0.0);
        float emissive = textureLod(tex_gbuffer_pbr, best_uv, 0.0).a * 16.0;
        float lum = luma(lit_col);
        float em_thresh = max(u_inject_params.x, 0.0);
        float em_boost = max(u_inject_params.y, 0.0);
        if (lum > em_thresh || emissive > 0.05) {
            float weight = clamp((lum - em_thresh) / max(em_thresh, 0.1), 0.0, 4.0) + emissive * 0.5;
            lit_col *= (1.0 + weight * em_boost);
        }
        vec3 bounce = lit_col * max(u_inject_params.w, 0.5);
        vec3 out_rad = mix(base_rad, max(bounce, lf.rgb), 0.45);
        out_color = vec4(max(out_rad, vec3(0.0)), min(lf.a, vs * 0.25));
        return;
    }

    // Empty sightline air strictly in front of closest visible surface -> carve stale glow
    if (min_surf_dist < 1e8 && cam_to_vox < min_surf_dist - vs * 1.25) {
        vec3 carved = mix(base_rad * 0.55, lf.rgb, 0.35);
        out_color = vec4(max(carved, vec3(0.0)), lf.a);
        return;
    }

    out_color = vec4(max(base_rad, vec3(0.0)), lf.a);
}
