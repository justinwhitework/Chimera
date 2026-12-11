#version 140

#define CHIMERA_SKIP_SDF_UBO
#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"

in vec2 var_texcoord0;
out vec4 out_sdf; // RGB = geometry linear albedo, A = merged distance (m)

uniform sampler2D tex_sdf_baked;
uniform sampler2D tex_gbuffer_albedo;
uniform sampler2D tex_gbuffer_pos;

uniform u_sdf_merge_ubo {
    mat4 u_mtx_view_proj;
    vec4 u_baked_origin;
    vec4 u_h1_cascades[4];
};

void main() {
    int lod;
    ivec3 v = h1_uv_to_cascade_ivec3(var_texcoord0, lod);
    if (lod < 0) {
        out_sdf = vec4(0.0, 0.0, 0.0, H1_MAX_SDF);
        return;
    }
    vec4 org = h1_pick_origin(lod, u_h1_cascades[0], u_h1_cascades[1], u_h1_cascades[2], u_h1_cascades[3]);
    vec3 world_pos = h1_voxel_to_world(v, org);

    vec4 baked = h1_sample_baked_sdf(tex_sdf_baked, world_pos, u_baked_origin);
    vec3 col_out = baked.rgb;
    float d_out = baked.a;

    float clip_w;
    vec3 proj = project_world_to_uv(world_pos, u_mtx_view_proj, clip_w);
    if (clip_w > 0.0 && uv_in_bounds(proj.xy)) {
        float r1 = (lod == 0) ? 0.006 : (lod == 1) ? 0.014 : 0.022;
        float r2 = r1 * 2.1;
        vec2 DIRS[9] = vec2[9](
            vec2( 0.0,  0.0),
            vec2( 1.0,  0.0), vec2(-1.0,  0.0), vec2( 0.0,  1.0), vec2( 0.0, -1.0),
            vec2( 1.0,  1.0), vec2(-1.0,  1.0), vec2( 1.0, -1.0), vec2(-1.0, -1.0)
        );
        float d_dyn = H1_MAX_SDF;
        vec2 best_uv = proj.xy;
        for (int i = 0; i < 9; ++i) {
            float rad = (i == 0) ? 0.0 : (i <= 4) ? r1 : r2;
            vec2 suv = clamp(proj.xy + DIRS[i] * rad, vec2(0.001), vec2(0.999));
            vec4 g3 = textureLod(tex_gbuffer_pos, suv, 0.0);
            if (!any(isnan(g3)) && !any(isinf(g3)) && g3.a > 0.001 && g3.a < 175.0) {
                float di = length(world_pos - g3.rgb);
                if (di < d_dyn) {
                    d_dyn = di;
                    best_uv = suv;
                }
            }
        }
        float d_merged_dyn = max(d_dyn - 0.55 * org.w, 0.0);
        if (d_merged_dyn < d_out) {
            d_out = d_merged_dyn;
            col_out = textureLod(tex_gbuffer_albedo, best_uv, 0.0).rgb;
        }
    }

    out_sdf = vec4(col_out, clamp(d_out, 0.0, H1_MAX_SDF));
}
