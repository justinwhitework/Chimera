#version 140

#include "/chimera/shaders/include/common.glsl"

uniform chimera_camera_ubo {
    vec4 u_camera_pos;
    vec4 u_screen_params;
    vec4 u_proj_params;
    vec4 u_frame_params;
    mat4 u_mtx_view;
    mat4 u_mtx_inv_view;
    mat4 u_mtx_view_proj;
    mat4 u_mtx_prev_view_proj;
};

#include "/chimera/shaders/include/sdf_volume.glsl"

uniform sampler2D tex_prev_voxel_rad;
uniform sampler2D tex_lit;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_gbuffer_depth;

uniform chimera_inject_ubo {
    vec4 u_inject_params; // x = emissive_thresh, y = emissive_boost, z = decay, w = 0
};

in vec2 var_texcoord0;

out vec4 out_color;

void main() {
    float cols = max(u_lum_atlas_layout.x, 1.0);
    float rows = max(u_lum_atlas_layout.y, 1.0);
    float res_x = max(u_lum_atlas_layout.z, 1.0);
    float res_z = max(u_lum_atlas_layout.w, 1.0);
    float res_y = max(u_lum_bounds_max.w, 1.0);

    vec2 atlas_dim = vec2(res_x * cols, res_z * rows);
    vec2 px = var_texcoord0 * atlas_dim;
    float col = clamp(floor(px.x / res_x), 0.0, cols - 1.0);
    float row = clamp(floor(px.y / res_z), 0.0, rows - 1.0);
    float vy = row * cols + col;

    if (vy >= res_y) {
        out_color = vec4(0.0);
        return;
    }

    vec3 vox_world = lightfield_atlas_uv_to_world(var_texcoord0);
    float vs = max(u_lum_bounds_min.w, 0.05);

    vec4 prev = textureLod(tex_prev_voxel_rad, var_texcoord0, 0.0);
    float decay = clamp(u_inject_params.z, 0.0, 1.0);

    vec4 clip = u_mtx_view_proj * vec4(vox_world, 1.0);
    vec4 view_p = u_mtx_view * vec4(vox_world, 1.0);
    float vox_view_z = -view_p.z;

    bool on_screen = false;
    vec2 uv = vec2(0.0);
    if (clip.w > 0.001 && vox_view_z > 0.001) {
        vec3 ndc = clip.xyz / clip.w;
        uv = ndc.xy * 0.5 + 0.5;
        if (uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0 && ndc.z >= -1.0 && ndc.z <= 1.0) {
            on_screen = true;
        }
    }

    // Offscreen: preserve history with decay
    if (!on_screen) {
        out_color = vec4(prev.rgb * decay, prev.a * decay);
        return;
    }

    float raw_d = textureLod(tex_gbuffer_depth, uv, 0.0).r;
    vec4 gpos = textureLod(tex_gbuffer_pos, uv, 0.0);
    bool has_surface = (raw_d < 0.9999) && (gpos.a > 0.001);
    float scene_z = has_surface ? gpos.a : max(u_screen_params.w, 100.0);

    // Case 1: Voxel coincides with visible G-Buffer surface -> inject lit surface + emissive boost
    if (has_surface && length(vox_world - gpos.xyz) <= vs * 1.15) {
        vec3 lit_col = textureLod(tex_lit, uv, 0.0).rgb;
        float lum = luma(lit_col);
        float em_thresh = max(u_inject_params.x, 0.0);
        float em_boost = max(u_inject_params.y, 0.0);
        if (lum > em_thresh) {
            float weight = clamp((lum - em_thresh) / max(em_thresh, 0.1), 0.0, 4.0);
            lit_col *= (1.0 + weight * em_boost);
        }

        float blend_w = mix(0.65, 0.25, clamp(prev.a, 0.0, 1.0));
        vec3 new_rad = mix(prev.rgb * decay, lit_col, blend_w);
        out_color = vec4(new_rad, 1.0);
        return;
    }

    // Case 2: Proven empty air strictly in front of scene depth -> carve history
    if (vox_view_z < scene_z - vs * 1.25) {
        out_color = vec4(prev.rgb * decay * 0.5, prev.a * 0.25);
        return;
    }

    // Case 3: Occluded behind scene depth (or grazing margin) -> preserve history
    out_color = vec4(prev.rgb * decay, prev.a * decay);
}
