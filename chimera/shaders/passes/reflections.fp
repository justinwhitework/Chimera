#version 140

#define CHIMERA_SKIP_SDF_UBO
#define CHIMERA_SKY_ONLY
#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"
#include "/chimera/shaders/include/lighting_common.glsl"

in vec2 var_texcoord0;
out vec4 frag_color; // RGB = reflection radiance, A = confidence

uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_pbr;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_lit_prev;
uniform sampler2D tex_voxel_rad;
uniform sampler2D tex_sdf_dyn;

uniform u_reflections_ubo {
    mat4 u_mtx_view;
    mat4 u_mtx_view_proj;
    mat4 u_mtx_prev_view_proj;
    vec4 u_camera_pos;
    vec4 u_frame_params;
    vec4 u_ssr_budget; // x = max_roughness (0.65), y = mirror_steps (20), z = glossy_steps, w = unused
    vec4 u_h1_cascades[4];
    vec4 u_h1_rad_origins[4];
};

void main() {
    vec4 g3 = textureLod(tex_gbuffer_pos, var_texcoord0, 0.0);
    float depth = g3.a;
    if (depth <= 0.001) {
        frag_color = vec4(0.0);
        return;
    }

    vec4 g2 = textureLod(tex_gbuffer_pbr, var_texcoord0, 0.0);
    float roughness = clamp(g2.g, 0.05, 0.98);
    float max_rough = max(u_ssr_budget.x, 0.22);
    if (roughness >= max_rough) {
        frag_color = vec4(0.0);
        return;
    }

    vec4 g1 = textureLod(tex_gbuffer_normal, var_texcoord0, 0.0);
    vec3 world_pos = g3.rgb;
    vec3 N = oct_decode(g1.rg);

    vec3 V = normalize(u_camera_pos.xyz - world_pos);
    vec3 R = reflect(-V, N);
    vec3 sky = eval_sky_radiance(R);
    float vox_w = u_h1_cascades[0].w;

    // Glossy surfaces (0.22..0.65): direct noise-free 4-cascade SDFRT cone reflections
    if (roughness >= 0.22) {
        vec4 vox_cone = h1_trace_radiance_cone(
            tex_sdf_dyn, tex_voxel_rad,
            world_pos + N * (0.55 * vox_w), R,
            mix(0.03, 0.38, roughness * roughness), u_h1_cascades, u_h1_rad_origins
        );
        vec3 glossy_rad = min(mix(sky, vox_cone.rgb, clamp(vox_cone.a, 0.0, 0.92)), vec3(8.0));
        frag_color = vec4(glossy_rad, 1.0);
        return;
    }

    // Mirror surfaces (< 0.22): deterministic 20-step SSRT + 4-step binary refinement
    vec3 origin = world_pos + N * (0.04 + depth * 0.003);
    float t = 0.06;
    float step_len = 0.16;
    float step_grow = 1.11;
    int max_steps = clamp(int(u_ssr_budget.y + 0.5), 8, 32);
    float t_prev = 0.0;
    bool hit = false;
    int hit_step = 0;
    float hit_thick_ratio = 0.0;
    vec2 hit_uv = vec2(0.0);

    for (int i = 0; i < 32; ++i) {
        if (i >= max_steps) break;
        vec3 p = origin + R * t;
        float cw;
        vec3 proj = project_world_to_uv(p, u_mtx_view_proj, cw);
        if (cw <= 0.0 || !uv_in_bounds(proj.xy)) break;

        float ray_d = -(u_mtx_view * vec4(p, 1.0)).z;
        float scene_d = textureLod(tex_gbuffer_pos, proj.xy, 0.0).a;
        if (scene_d > 0.001) {
            float diff = ray_d - scene_d;
            float thickness = max(0.45 + t * 0.08, step_len * 1.4);
            if (diff > 0.02 && diff < thickness) {
                hit_uv = proj.xy;
                float lo = t_prev;
                float hi = t;
                for (int b = 0; b < 4; ++b) {
                    float mid = 0.5 * (lo + hi);
                    vec3 mp = origin + R * mid;
                    float mcw;
                    vec3 mproj = project_world_to_uv(mp, u_mtx_view_proj, mcw);
                    float mrd = -(u_mtx_view * vec4(mp, 1.0)).z;
                    float msd = textureLod(tex_gbuffer_pos, clamp(mproj.xy, vec2(0.001), vec2(0.999)), 0.0).a;
                    if (msd > 0.001 && mrd > msd) {
                        hi = mid;
                        hit_uv = mproj.xy;
                    } else {
                        lo = mid;
                    }
                }
                hit = true;
                hit_step = i;
                hit_thick_ratio = clamp(diff / max(thickness, 1e-4), 0.0, 1.0);
                break;
            }
        }
        t_prev = t;
        t += step_len;
        step_len *= step_grow;
    }

    vec3 refl_rad = vec3(0.0);
    if (hit && uv_in_bounds(hit_uv)) {
        vec3 hit_wpos = textureLod(tex_gbuffer_pos, hit_uv, 0.0).rgb;
        float prev_w;
        vec3 prev_proj = project_world_to_uv(hit_wpos, u_mtx_prev_view_proj, prev_w);
        vec2 sample_uv = (u_frame_params.w > 0.5 && prev_w > 0.0 && uv_in_bounds(prev_proj.xy)) ? prev_proj.xy : hit_uv;
        vec3 ss_col = textureLod(tex_lit_prev, sample_uv, 0.0).rgb;

        vec2 edge = min(hit_uv, 1.0 - hit_uv);
        float edge_fade = smoothstep(0.0, 0.30, min(edge.x, edge.y));
        float back_fade = smoothstep(0.65, -0.15, dot(R, V));
        float dist_fade = smoothstep(float(max_steps), float(max_steps) * 0.50, float(hit_step));
        float thick_fade = smoothstep(1.0, 0.40, hit_thick_ratio);
        float ssrt_conf = pow(clamp(edge_fade * back_fade * dist_fade * thick_fade, 0.0, 1.0), 1.35);

        if (ssrt_conf < 0.99) {
            vec4 vox_cone = h1_trace_radiance_cone(
                tex_sdf_dyn, tex_voxel_rad,
                world_pos + N * (0.55 * vox_w), R,
                mix(0.02, 0.38, roughness * roughness), u_h1_cascades, u_h1_rad_origins
            );
            vec3 fallback_rad = mix(sky, vox_cone.rgb, clamp(vox_cone.a, 0.0, 0.92));
            refl_rad = mix(fallback_rad, ss_col, ssrt_conf);
        } else {
            refl_rad = ss_col;
        }
    } else {
        vec4 vox_cone = h1_trace_radiance_cone(
            tex_sdf_dyn, tex_voxel_rad,
            world_pos + N * (0.55 * vox_w), R,
            mix(0.02, 0.38, roughness * roughness), u_h1_cascades, u_h1_rad_origins
        );
        refl_rad = mix(sky, vox_cone.rgb, clamp(vox_cone.a, 0.0, 0.92));
    }

    frag_color = vec4(min(refl_rad, vec3(8.0)), 1.0);
}
