#version 140

#define CHIMERA_SKIP_SDF_UBO
#define CHIMERA_SKY_ONLY
#include "/chimera/shaders/include/common.glsl"
#include "/chimera/shaders/include/sdf_volume.glsl"
#include "/chimera/shaders/include/lighting_common.glsl"

in vec2 var_texcoord0;
out vec4 frag_color; // RGB = Reinhard tone-packed SSGI + Voxel GI, A = SSAO

uniform sampler2D tex_gbuffer_normal;
uniform sampler2D tex_gbuffer_pos;
uniform sampler2D tex_voxel_rad;
uniform sampler2D tex_sdf_dyn;

uniform u_diffuse_gi_ubo {
    mat4 u_mtx_view;
    mat4 u_mtx_view_proj;
    vec4 u_frame_params;  // x = frame_idx, y = time, z = dt, w = history_valid
    vec4 u_gi_params;     // x = gi_strength, y = gi_radius, z = gi_max_dist, w = ray_count
    vec4 u_h1_cascades[4];
    vec4 u_h1_rad_origins[4];
};

void main() {
    vec4 g3 = textureLod(tex_gbuffer_pos, var_texcoord0, 0.0);
    float depth = g3.a;
    if (depth <= 0.001) {
        frag_color = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }

    vec3 world_pos = g3.rgb;
    vec3 N = oct_decode(textureLod(tex_gbuffer_normal, var_texcoord0, 0.0).rg);
    float frame = u_frame_params.x;

    float ao_occ = 0.0;
    vec3 gi_accum = vec3(0.0);
    float ao_radius = clamp(0.65 + depth * 0.03, 0.65, 2.4);
    int ray_count = clamp(int(u_gi_params.w + 0.5), 1, 4);
    float vox_w = u_h1_cascades[0].w;

    for (int i = 0; i < 4; ++i) {
        if (i >= ray_count) break;
        float fi = float(i);
        vec2 u = vec2(
            fract(ign(gl_FragCoord.xy + vec2(fi * 11.3, 5.7) + vec2(frame * 1.13, frame * 0.71)) + fi * 0.25),
            fract(hash12(gl_FragCoord.xy + vec2(frame * 1.93, fi * 17.1)) + fi * 0.6180339)
        );
        vec3 dir = sample_cosine_hemisphere(u, N);

        // Short-range SSAO tap
        float ao_t = ao_radius * (0.2 + 0.8 * fract(u.x * 3.17 + fi * 0.13));
        vec3 ao_p = world_pos + N * 0.04 + dir * ao_t;
        float clip_w;
        vec3 ao_proj = project_world_to_uv(ao_p, u_mtx_view_proj, clip_w);
        if (clip_w > 0.0 && uv_in_bounds(ao_proj.xy)) {
            float sample_d = textureLod(tex_gbuffer_pos, ao_proj.xy, 0.0).a;
            float tap_d = -(u_mtx_view * vec4(ao_p, 1.0)).z;
            if (sample_d > 0.001) {
                float dz = tap_d - sample_d;
                float range_check = smoothstep(ao_radius * 1.8, 0.0, abs(dz));
                if (dz > 0.03) {
                    ao_occ += range_check;
                }
            }
        }

        // SDFRT diffuse GI via 4-cascade radiosity_sdf + geo_sdf
        vec4 vox = h1_trace_diffuse_cone(
            tex_sdf_dyn, tex_voxel_rad,
            world_pos + N * (0.55 * vox_w), dir,
            0.55, u_h1_cascades, u_h1_rad_origins
        );
        vec3 sky = eval_sky_radiance(dir) * 0.38;
        vec3 bounce_rad = mix(sky, vox.rgb, clamp(vox.a, 0.0, 0.85));
        gi_accum += min(bounce_rad, vec3(6.0));
    }

    float ssao = clamp(1.0 - (ao_occ / float(ray_count)) * 1.15, 0.08, 1.0);
    vec3 gi = max(gi_accum / float(ray_count), vec3(0.0));
    // Reinhard tone-pack into [0..1] for RGBA8 diffuse & diffuse_denoised targets
    vec3 gi_packed = gi / (vec3(1.0) + gi);
    frag_color = vec4(gi_packed, ssao);
}
