#version 140

#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"

uniform sampler2D tex_voxel_rad;
uniform sampler2D tex_prev_sdf;

uniform chimera_dyn_sdf_ubo {
    vec4 u_dyn_sdf_params; // x = jump_step, y = ema_alpha, z = max_dist, w = slice_pass_idx
};

in vec2 var_texcoord0;

out vec4 out_color;

void main() {
    float max_dist = max(u_dyn_sdf_params.z, 0.1);
    int dyn_idx = int(floor(u_sdf_meta.w + 0.5));
    if (dyn_idx < 0 || dyn_idx >= CHIMERA_MAX_SDF_CASCADES) {
        out_color = vec4(max_dist, 0.0, 0.0, 1.0);
        return;
    }

    float cols = max(u_sdf_atlas_layout[dyn_idx].x, 1.0);
    float rows = max(u_sdf_atlas_layout[dyn_idx].y, 1.0);
    vec2 uv_off = u_sdf_atlas_layout[dyn_idx].zw;
    vec2 uv_scale = max(u_sdf_atlas_scale[dyn_idx].xy, vec2(1e-4));
    float res_x = max(u_sdf_atlas_scale[dyn_idx].z, 1.0);
    float res_y = max(u_sdf_bounds_max[dyn_idx].w, 1.0);
    float res_z = max(u_sdf_atlas_scale[dyn_idx].w, 1.0);
    float vs = max(u_sdf_bounds_min[dyn_idx].w, 0.01);

    vec2 local_uv = (var_texcoord0 - uv_off) / uv_scale;
    if (local_uv.x < 0.0 || local_uv.x > 1.0 || local_uv.y < 0.0 || local_uv.y > 1.0) {
        out_color = vec4(max_dist, 0.0, 0.0, 1.0);
        return;
    }

    vec2 grid_pos = local_uv * vec2(cols, rows);
    float col = clamp(floor(grid_pos.x), 0.0, cols - 1.0);
    float row = clamp(floor(grid_pos.y), 0.0, rows - 1.0);
    float vy = row * cols + col;
    if (vy >= res_y) {
        out_color = vec4(max_dist, 0.0, 0.0, 1.0);
        return;
    }

    vec2 in_slice = clamp(grid_pos - vec2(col, row), vec2(0.0), vec2(0.999999));
    float vx = floor(in_slice.x * res_x);
    float vz = floor(in_slice.y * res_z);

    vec3 world_pos = u_sdf_bounds_min[dyn_idx].xyz + vec3(vx + 0.5, vy + 0.5, vz + 0.5) * vs;

    vec4 prev = textureLod(tex_prev_sdf, var_texcoord0, 0.0);
    bool prev_valid = (prev.a > 0.5);

    float inst_occ = 0.0;
    if (lum_in_bounds(world_pos)) {
        inst_occ = clamp(sample_lum_grid(tex_voxel_rad, world_pos).a, 0.0, 1.0);
    }

    float ema_alpha = clamp(u_dyn_sdf_params.y, 0.01, 1.0);
    float jump_step = floor(u_dyn_sdf_params.x + 0.5);
    float slice_pass_idx = u_dyn_sdf_params.w;

    float occ = prev_valid ? prev.g : inst_occ;
    float carve_mask = prev_valid ? prev.b : (inst_occ < 0.15 ? 1.0 : 0.0);

    // Update EMA occupancy & carve mask on initial pass (or when jump_step == 0)
    if (slice_pass_idx < 0.5 || jump_step < 0.5 || !prev_valid) {
        occ = prev_valid ? mix(prev.g, inst_occ, ema_alpha) : inst_occ;
        float target_carve = (inst_occ < 0.15) ? 1.0 : 0.0;
        carve_mask = prev_valid ? mix(prev.b, target_carve, ema_alpha) : target_carve;
    }

    float best_dist;
    if (occ > 0.5) {
        best_dist = 0.0;
    } else if (!prev_valid) {
        best_dist = max_dist;
    } else if (slice_pass_idx < 0.5) {
        // Vacated surface voxels reset to max_dist; empty air gently relaxes so stale seeds clear
        best_dist = (prev.r < vs * 0.5 || carve_mask > 0.75)
            ? max_dist
            : min(max_dist, mix(prev.r, max_dist, ema_alpha * 0.35));
    } else {
        best_dist = clamp(prev.r, 0.0, max_dist);
    }

    // 3D Jump Flooding neighbor relaxation
    if (jump_step >= 0.5 && occ <= 0.5) {
        for (int dz = -1; dz <= 1; dz++) {
            float nz = vz + float(dz) * jump_step;
            if (nz < 0.0 || nz >= res_z) continue;
            for (int dy = -1; dy <= 1; dy++) {
                float ny = vy + float(dy) * jump_step;
                if (ny < 0.0 || ny >= res_y) continue;
                for (int dx = -1; dx <= 1; dx++) {
                    if (dx == 0 && dy == 0 && dz == 0) continue;
                    float nx = vx + float(dx) * jump_step;
                    if (nx < 0.0 || nx >= res_x) continue;

                    vec2 nb_uv = cascade_slice_uv(dyn_idx, vec2(nx + 0.5, nz + 0.5), ny);
                    vec4 nb = textureLod(tex_prev_sdf, nb_uv, 0.0);
                    if (nb.a > 0.5) {
                        float step_len = length(vec3(float(dx), float(dy), float(dz))) * jump_step * vs;
                        best_dist = min(best_dist, nb.r + step_len);
                    }
                }
            }
        }
    }

    out_color = vec4(clamp(best_dist, 0.0, max_dist), clamp(occ, 0.0, 1.0), clamp(carve_mask, 0.0, 1.0), 1.0);
}
