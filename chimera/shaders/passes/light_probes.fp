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

#include "/chimera/shaders/include/lighting_common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"

uniform sampler2D tex_sdf_baked;
uniform sampler2D tex_sdf_dyn;
uniform sampler2D tex_voxel_rad;

uniform chimera_probe_ubo {
    vec4 u_probe_params; // x = slice_offset, y = slice_count, z = bounce_weight, w = shadow_steps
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
        out_color = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }

    float slice_offset = floor(u_probe_params.x + 0.5);
    float slice_count = floor(u_probe_params.y + 0.5);
    if (slice_count > 0.0 && slice_count < res_y) {
        float rel = mod(vy - slice_offset + res_y * 4.0, res_y);
        if (rel >= slice_count) {
            discard;
        }
    }

    vec3 world_pos = lightfield_atlas_uv_to_world(var_texcoord0);
    float vs = max(u_lum_bounds_min.w, 0.1);

    float sun_vis = 1.0;
    float sun_len = length(u_sun_dir.xyz);
    if (sun_len > 0.0001 && u_sun_color.a > 0.0) {
        vec3 L_sun = -u_sun_dir.xyz / sun_len;
        int shadow_steps = int(clamp(u_probe_params.w + 0.5, 1.0, 32.0));
        float cone_tan = max(tan(max(u_sun_dir.w, 0.02)), 0.04);
        sun_vis = trace_sdf_cone_shadow(
            tex_sdf_baked, tex_sdf_dyn,
            world_pos, L_sun,
            vs * 0.5, u_sdf_meta.z,
            shadow_steps, cone_tan
        );
    }

    vec3 irr = eval_probe_irradiance(world_pos, sun_vis);

    if (u_probe_params.z > 0.001 && u_sdf_meta.y > 0.5) {
        float step_w = max(vs, 0.25) * 1.5;
        vec3 bounce = sample_lum_grid(tex_voxel_rad, world_pos).rgb * 0.25;
        bounce += sample_lum_grid(tex_voxel_rad, world_pos + vec3(step_w, 0.0, 0.0)).rgb * 0.125;
        bounce += sample_lum_grid(tex_voxel_rad, world_pos - vec3(step_w, 0.0, 0.0)).rgb * 0.125;
        bounce += sample_lum_grid(tex_voxel_rad, world_pos + vec3(0.0, step_w, 0.0)).rgb * 0.125;
        bounce += sample_lum_grid(tex_voxel_rad, world_pos - vec3(0.0, step_w, 0.0)).rgb * 0.125;
        bounce += sample_lum_grid(tex_voxel_rad, world_pos + vec3(0.0, 0.0, step_w)).rgb * 0.125;
        bounce += sample_lum_grid(tex_voxel_rad, world_pos - vec3(0.0, 0.0, step_w)).rgb * 0.125;
        irr += bounce * u_probe_params.z;
    }

    out_color = vec4(irr, clamp(sun_vis, 0.0, 1.0));
}
