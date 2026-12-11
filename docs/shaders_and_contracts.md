# Chimera v2 — Shaders, Includes & UBO Contracts

This document is the **single source of truth** for all GLSL shaders, `#include` helpers, Uniform Buffer Objects (UBOs), sampler unit assignments, and Defold `.material` files in Chimera.

---

## 1. Mandatory Defold GLSL Rules

1. **Header**: Every `.vp` and `.fp` MUST start with `#version 140`.
2. **MRT Fragment Shaders**: Any fragment shader with >1 `out` target (`gbuffer.fp`, `svgf_moments.fp`) MUST declare `#extension GL_ARB_explicit_attrib_location : require` immediately after `#version 140` and annotate every output with `layout(location = N) out vec4 ...;`.
3. **Include Paths**: All includes use root-relative paths under `/chimera/shaders/include/`:
   - `#include "/chimera/shaders/include/common.glsl"`
   - `#include "/chimera/shaders/include/procedural_normal.glsl"`
   - `#include "/chimera/shaders/include/sdf_volume.glsl"`
   - `#include "/chimera/shaders/include/lighting_common.glsl"`
   - `#include "/chimera/shaders/include/transparent_common.glsl"`
4. **UBO Types**: **NEVER** declare bare `int`, `float`, or `bool` inside `uniform ... { ... }` blocks. Defold binds `vec4`, `vec4[N]`, and `mat4` reliably across Lua `constant_buffer` and `.material` `CONSTANT_TYPE_USER`. Store all scalar counts/flags inside `vec4` components.
5. **Vertex vs. Fragment UBO Separation**: Do not share the exact same `uniform <name>` block across both `.vp` and `.fp` of the same material unless declared identically in both `vertex_constants` and `fragment_constants`. Prefer keeping vertex-only constants (`mtx_worldviewproj`, `mtx_world`, `mtx_view`, `mtx_proj`, `u_vs_prev_view_proj`, `u_vs_billboard`, `u_vs_wind`) in `.vp` and fragment UBOs in `.fp`.
6. **Sampler Order & 8-Sampler Limit**: Defold binds `render.enable_texture(unit, rt, buffer)` in the exact 0-based declaration order of `samplers { name: "..." }` in `.material`. Pass, post-effect, and debug shaders must declare at most **8** `sampler2D` uniforms, and every declared constant and sampler in a `.material` must be referenced by its shader (unused entries are stripped by `glslc`/`spirv-cross` and trigger `WARNING:GAMESYS`).
   - Pass shaders that use only the H1 4-cascade `1024×1024` clipmap or sky constants can define `#define CHIMERA_SKIP_SDF_UBO` before including `sdf_volume.glsl` and `#define CHIMERA_SKY_ONLY` before including `lighting_common.glsl` so unused UBO members are excluded cleanly.

---

## 2. Shared GLSL Include API (`chimera/shaders/include/`)

### A. `common.glsl`
- `vec2 oct_encode(vec3 n)` — Encodes unit world normal into `[-1, 1]` octahedral 2D coordinates.
- `vec3 oct_decode(vec2 f)` — Decodes `[-1, 1]` octahedral coordinates back into unit world normal.
- `float linearize_depth(float raw_d, vec4 proj_params)` — Positive view-space depth `-view_pos.z` from hardware depth `[0, 1]`. (`proj_params = vec4(P00, P11, P22, P32)`).
- `vec3 reconstruct_view_pos(vec2 uv, float raw_d, vec4 proj_params)` — View-space position from UV + hardware depth.
- `vec2 project_to_uv(vec3 view_pos, vec4 proj_params)` — Projects view-space position to `[0, 1]` UV.
- `float ign(vec2 frag_xy)` — Interleaved gradient noise `[0, 1)`.
- `float hash13(vec3 p3)` / `float hash31(vec3 p)` — Deterministic hashes `[0, 1)`.
- `float luma(vec3 c)` — Rec.709 luminance `dot(c, vec3(0.2126, 0.7152, 0.0722))`.
- `float pack_shading_id(float id)` / `int unpack_shading_id(float a)` — Packs/unpacks integer shading model ID `0..15` into/from `RGBA8` alpha (`id / 15.0`).
- `float distribution_ggx(vec3 N, vec3 H, float roughness)`
- `float geometry_smith(vec3 N, vec3 V, vec3 L, float roughness)`
- `vec3 fresnel_schlick(float cos_theta, vec3 F0)`
- `vec3 fresnel_schlick_roughness(float cos_theta, vec3 F0, float roughness)`

### B. `procedural_normal.glsl`
- `vec3 perturb_normal_procedural(sampler2D tex_albedo, vec3 N, vec3 world_pos, vec2 uv, vec4 proc_params)`
  - `proc_params.x`: strength (e.g. `2.0`, `0.0` disables), `proc_params.y`: texel step (`1.0 / 512.0`), `proc_params.z`: posterize planes (`0.0` = smooth, `5.0` = stylized), `proc_params.w`: alpha rim bevel weight.

### C. `sdf_volume.glsl`
Declares `uniform chimera_sdf_ubo`:
```glsl
#define CHIMERA_MAX_SDF_CASCADES 8

uniform chimera_sdf_ubo {
    vec4 u_sdf_meta;                         // x = cascade_count (1..8), y = luminance_enabled (0/1), z = max_trace_dist, w = dynamic_cascade_idx (-1 if none)
    vec4 u_sdf_bounds_min[CHIMERA_MAX_SDF_CASCADES]; // xyz = world AABB min, w = voxel_size
    vec4 u_sdf_bounds_max[CHIMERA_MAX_SDF_CASCADES]; // xyz = world AABB max, w = res_y
    vec4 u_sdf_atlas_layout[CHIMERA_MAX_SDF_CASCADES]; // x = cols, y = rows, z = uv_offset_x, w = uv_offset_y
    vec4 u_sdf_atlas_scale[CHIMERA_MAX_SDF_CASCADES];  // x = uv_scale_x, y = uv_scale_y, z = res_x, w = res_z
    vec4 u_lum_bounds_min;                   // xyz = luminance/lightfield world min, w = voxel_size
    vec4 u_lum_bounds_max;                   // xyz = luminance/lightfield world max, w = res_y
    vec4 u_lum_atlas_layout;                 // x = cols, y = rows, z = res_x, w = res_z
};
```
Helpers:
- `vec3 cascade_world_to_voxel(int idx, vec3 world_pos)`
- `bool cascade_in_bounds(int idx, vec3 world_pos)`
- `vec4 sample_cascade_trilinear(sampler2D tex_atlas, int idx, vec3 world_pos)`
- `float sample_scene_sdf(sampler2D tex_baked, sampler2D tex_dyn, vec3 world_pos)` — Iterates `0 .. cascade_count - 1`, selects finest cascade containing `world_pos`, smoothly blends across `0.5 * voxel_size` boundary band, and min-blends dynamic cascade when `u_sdf_meta.w >= 0.0`.
- `bool trace_scene_sdf(sampler2D tex_baked, sampler2D tex_dyn, vec3 ro, vec3 rd, float start_t, float max_dist, int max_steps, out vec3 hit_pos)`
- `float trace_sdf_cone_shadow(sampler2D tex_baked, sampler2D tex_dyn, vec3 ro, vec3 rd, float start_t, float max_dist, int max_steps, float cone_tan)`
- `vec3 lightfield_atlas_uv_to_world(vec2 uv)` — Inverse mapping for `light_probes.fp` & `radiance_inject.fp`.
- `vec4 sample_lightfield(sampler2D tex_probes, vec3 world_pos)` — Trilinear lookup in the 3D Lightfield (`light_probes`).
- `vec4 sample_luminance_sdf(sampler2D tex_voxel_rad, sampler2D tex_probes, vec3 world_pos)` — If `u_sdf_meta.y < 0.5`, directly returns `sample_lightfield(...)`. Otherwise samples `tex_voxel_rad` and blends into `sample_lightfield(...)` wherever occupancy is low or outside bounds.

### D. `lighting_common.glsl`
Declares `uniform chimera_lights_ubo`:
```glsl
#define CHIMERA_MAX_POINT_LIGHTS 16
#define CHIMERA_MAX_SPOT_LIGHTS 8

uniform chimera_lights_ubo {
    vec4 u_ambient_color;                        // rgb = color, a = intensity
    vec4 u_sky_zenith;                           // rgb = zenith, a = exposure
    vec4 u_sky_horizon;                          // rgb = horizon, a = unused
    vec4 u_sky_ground;                           // rgb = ground, a = unused
    vec4 u_sun_dir;                              // xyz = normalized light travel dir (from sun toward scene), w = cone_angle
    vec4 u_sun_color;                            // rgb = color, a = intensity
    vec4 u_point_pos[CHIMERA_MAX_POINT_LIGHTS];  // xyz = world pos, w = radius
    vec4 u_point_color[CHIMERA_MAX_POINT_LIGHTS];// rgb = color, a = intensity
    vec4 u_spot_pos[CHIMERA_MAX_SPOT_LIGHTS];    // xyz = world pos, w = radius
    vec4 u_spot_dir[CHIMERA_MAX_SPOT_LIGHTS];    // xyz = normalized forward dir, w = cos_outer
    vec4 u_spot_color[CHIMERA_MAX_SPOT_LIGHTS];  // rgb = color, a = intensity
    vec4 u_spot_params[CHIMERA_MAX_SPOT_LIGHTS]; // x = cos_inner, yzw = unused
};
```
Helpers:
- `eval_sky_radiance(vec3 rd)` / `eval_hemisphere_sky(vec3 dir)`
- `point_light_attenuation(float dist, float radius)`
- `eval_area_box_attenuation(vec3 world_pos, vec3 box_center, vec3 half_extents, float falloff, out vec3 out_to_light)`
- `eval_halftone_factor(vec2 frag_coord, float lit_term, float strength, float cell_px)`
- `struct DirectLightResult { vec3 diffuse; vec3 specular; vec3 total; };`
- `DirectLightResult eval_pbr_direct(vec3 world_pos, vec3 N, vec3 V, vec3 albedo, float roughness, float metallic, float sun_shadow_vis)`
- `vec3 eval_subsurface_direct(vec3 world_pos, vec3 N, vec3 V, vec3 albedo, vec3 sss_tint, float wrap, float sun_shadow_vis)`
- `vec3 eval_probe_irradiance(vec3 world_pos, float sun_vis)`

### E. `transparent_common.glsl`
Helpers:
- `bool ray_box_intersect(vec3 ro, vec3 rd, vec3 bmin, vec3 bmax, out float t_near, out float t_far)`
- `void clip_depth_interval(float t_enter, float t_exit, float scene_dist, out float t_min, out float t_max)`
- `vec3 eval_analytic_height_fog(vec3 cam_pos, vec3 hit_pos, vec4 fog_color, vec4 fog_params, out float out_transmittance)` — `fog_params = vec4(density, height_falloff, base_height, start_dist)`
- `float henyey_greenstein(float cos_theta, float g)`
- `vec2 compute_refraction_uv(vec2 screen_uv, vec3 N_view, float ior_offset, float thickness)`
- `vec3 sample_frosted_background(sampler2D tex_bg, vec2 uv, vec2 texel_size, float roughness, float seed)`
- `vec3 beer_lambert_transmittance(vec3 absorption_rgb, float thickness)`
- `float noise3d(vec3 p)` / `float fbm3d(vec3 p)`

---

## 3. Shared Camera UBO (`chimera_camera_ubo`)

Used by fragment passes that need view/projection/camera data:
```glsl
uniform chimera_camera_ubo {
    vec4 u_camera_pos;        // xyz = camera world position, w = 1.0
    vec4 u_screen_params;     // x = 1/full_w, y = 1/full_h, z = near_z, w = far_z
    vec4 u_proj_params;       // x = P[0][0], y = P[1][1], z = P[2][2], w = P[3][2]
    vec4 u_frame_params;      // x = frame_index, y = time_sec, z = dt, w = profile_flags
    mat4 u_mtx_view;
    mat4 u_mtx_inv_view;
    mat4 u_mtx_view_proj;
    mat4 u_mtx_prev_view_proj;
};
```

---

## 4. Per-Pass Sampler & Constant Contracts

Every pass `.material` and `.fp` MUST match the exact sampler unit order below.

### Pass 1: G-Buffer (`gbuffer_3d.vp` + `gbuffer.fp`)
- **Vertex constants**: `mtx_worldviewproj`, `mtx_world`, `mtx_worldview`, `u_vs_prev_view_proj` (`mat4`, user), `u_vs_prev_world` (`mat4`, user, w0=0 if unused; `u_vs_motion_params` `vec4`: `x=use_prev_world` `0/1`).
- **Fragment UBO (`u_gbuffer_params`)**:
  - `u_albedo_tint` (`vec4`: `rgb` = tint, `a` = `shading_model_id` `0..4`, converted via `pack_shading_id`)
  - `u_pbr_params` (`vec4`: `x` = AO, `y` = Roughness, `z` = Metallic, `w` = Emissive)
  - `u_gbuffer_flags` (`vec4`: `x` = double_sided normal flip (`0/1`), `y` = normal_map_strength (`0..1`), `z` = procedural_normal_strength (`0..4`), `w` = alpha_cutoff (`0.1`))
- **Fragment Samplers**:
  - `0`: `tex_albedo`
  - `1`: `tex_orm` (R=AO, G=Roughness, B=Metallic, A=Emissive mask)
  - `2`: `tex_normal` (tangent-space normal map; bind `white.png` / flat `(0.5,0.5,1,1)` and set `u_gbuffer_flags.y = 0.0` when unused)

### Pass 2A: Hi-Z (`hiz_downsample.material` + `hiz_downsample.fp`)
- **Fragment UBO**: `u_hiz_params` (`vec4`: `x = 1/src_w`, `y = 1/src_h`, `z = 0.0` if hardware depth input else `1.0`, `w = 0.0`)
- **Samplers**: `0: tex_src`

### Pass 2B: Dynamic SDF (`sdf_dynamic.material` + `sdf_dynamic.fp`)
- Includes `common.glsl`, `sdf_volume.glsl`
- **Fragment UBO**: `u_dyn_sdf_params` (`vec4`: `x = jump_step`, `y = ema_alpha`, `z = max_dist`, `w = slice_pass_idx`)
- **Samplers**: `0: tex_voxel_rad`, `1: tex_prev_sdf`

### Pass 2C: 3D Lightfield (`light_probes.material` + `light_probes.fp`)
- Includes `common.glsl`, `sdf_volume.glsl`, `lighting_common.glsl`
- **UBO**: `chimera_camera_ubo`, `chimera_lights_ubo`, `chimera_sdf_ubo`, `u_probe_params` (`vec4`: `x = slice_offset`, `y = slice_count`, `z = bounce_weight`, `w = shadow_steps`)
- **Samplers**: `0: tex_sdf_baked`, `1: tex_sdf_dyn`, `2: tex_voxel_rad`

### Pass 3S-1: Shadow Reservoir (`shadow_reservoir.material` + `shadow_reservoir.fp`)
- Includes `common.glsl`, `sdf_volume.glsl`, `lighting_common.glsl`
- **UBO**: `chimera_camera_ubo`, `chimera_lights_ubo`, `chimera_sdf_ubo`, `u_rt_budget` (`vec4`: `x = ray_count`, `y = hiz_steps`, `z = sdf_steps`, `w = temporal_max_M`), `u_shadow_params` (`vec4`: `x = max_dist`, `y = step_size`, `z = thickness`, `w = cone_angle`)
- **Samplers**: `0: tex_gbuffer_normal` (`COLOR1`), `1: tex_gbuffer_pos` (`COLOR3`), `2: tex_gbuffer_depth` (`DEPTH`), `3: tex_hiz` (`hiz_2`), `4: tex_prev_shadow_res`, `5: tex_sdf_baked`, `6: tex_sdf_dyn`

### Pass 3S-2: Shadow Resolve (`shadow_resolve.material` + `shadow_resolve.fp`)
- Includes `common.glsl`
- **UBO**: `chimera_camera_ubo`, `u_resolve_params` (`vec4`: `x = target_w`, `y = target_h`, `z = spatial_radius_px`, `w = 0.0`)
- **Samplers**: `0: tex_gbuffer_normal`, `1: tex_gbuffer_depth`, `2: tex_shadow_res`

### Pass 3A: Diffuse GI & SSAO (`diffuse_gi.material` + `diffuse_gi.fp`)
- Includes `common.glsl`, `sdf_volume.glsl`, `lighting_common.glsl`
- **UBO**: `chimera_camera_ubo`, `chimera_lights_ubo`, `chimera_sdf_ubo`, `u_ao_params` (`vec4`: `x = ao_strength`, `y = ao_radius`, `z = ao_bias`, `w = ao_max_dist`), `u_gi_params` (`vec4`: `x = gi_strength`, `y = gi_radius`, `z = gi_max_dist`, `w = ray_count`)
- **Samplers**: `0: tex_gbuffer_albedo`, `1: tex_gbuffer_normal`, `2: tex_gbuffer_pbr`, `3: tex_gbuffer_pos`, `4: tex_gbuffer_depth`, `5: tex_voxel_rad`, `6: tex_light_probes`

### Pass 3B-1: SSR Reservoir (`ssr_reservoir.material` + `ssr_reservoir.fp`)
- Includes `common.glsl`
- **UBO**: `chimera_camera_ubo`, `u_ssr_budget` (`vec4`: `x = max_roughness`, `y = mirror_steps`, `z = glossy_steps`, `w = checkerboard_mode (0/1)`), `u_ssr_params` (`vec4`: `x = strength`, `y = step_size`, `z = thickness`, `w = temporal_max_M`)
- **Samplers**: `0: tex_gbuffer_albedo`, `1: tex_gbuffer_normal`, `2: tex_gbuffer_pbr`, `3: tex_gbuffer_pos`, `4: tex_gbuffer_depth`, `5: tex_hiz`, `6: tex_prev_reservoir`

### Pass 3B-2: Reflections (`reflections.material` + `reflections.fp`)
- Includes `common.glsl`, `sdf_volume.glsl`, `lighting_common.glsl`
- **UBO**: `chimera_camera_ubo`, `chimera_lights_ubo`, `chimera_sdf_ubo`, `u_ssr_params` (`vec4`: `x = strength`, `y = fresnel_pow`, `z = spatial_radius_px`, `w = max_roughness`)
- **Samplers**: `0: tex_gbuffer_albedo`, `1: tex_gbuffer_normal`, `2: tex_gbuffer_pbr`, `3: tex_gbuffer_pos`, `4: tex_gbuffer_depth`, `5: tex_reservoir`, `6: tex_sdf_baked`, `7: tex_sdf_dyn`, `8: tex_voxel_rad`, `9: tex_light_probes` *(Note: Defold OpenGL supports 16+ fragment textures; keep unit indices `0..9` exact!)*

### Pass 3D-1: SVGF Moments (`svgf_moments.material` + `svgf_moments.fp`)
- Includes `common.glsl`
- **UBO**: `chimera_camera_ubo`, `u_svgf_params` (`vec4`: `x = alpha_min`, `y = depth_thresh`, `z = norm_thresh`, `w = relax_boost`), `u_rt_texel` (`vec4`: `x = inv_rt_w`, `y = inv_rt_h`, `z = 0.0`, `w = 0.0`)
- **Samplers**: `0: tex_shadow`, `1: tex_diffuse`, `2: tex_specular`, `3: tex_gbuffer_pos`, `4: tex_gbuffer_normal`, `5: tex_prev_m1`, `6: tex_prev_m2`, `7: tex_prev_normal`

### Pass 3D-2: SVGF Reproject (`svgf_reproject.material` + `svgf_reproject.fp`)
- Includes `common.glsl`
- **UBO**: `chimera_camera_ubo`, `u_reproj_params` (`vec4`: `x = channel (0/1/2)`, `y = min_alpha`, `z = clamp_sigma`, `w = 0.0`), `u_rt_texel` (`vec4`: `x = inv_rt_w`, `y = inv_rt_h`, `z = 0.0`, `w = 0.0`)
- **Samplers**: `0: tex_curr`, `1: tex_history`, `2: tex_gbuffer_normal`, `3: tex_variance`

### Pass 3D-3: RT SVGF À-Trous (`atrous_denoise.material` + `atrous_denoise.fp`)
- Includes `common.glsl`
- **UBO**: `chimera_camera_ubo`, `u_atrous_params` (`vec4`: `x = phi_color`, `y = depth_sigma`, `z = normal_power`, `w = step_size`), `u_stage_params` (`vec4`: `x = mode (0=SVGF,1=Roughness,2=Shadow)`, `y = var_ch`, `z = var_phi`, `w = 0.0`), `u_rt_texel` (`vec4`: `x = inv_rt_w`, `y = inv_rt_h`, `z = 0.0`, `w = 0.0`)
- **Samplers**: `0: tex_input`, `1: tex_gbuffer_normal`, `2: tex_gbuffer_depth`, `3: tex_variance`, `4: tex_gbuffer_pbr`

### Reusable `"denoise"` Chain: Spatial À-Trous (`atrous_filter.material` + `atrous_filter.fp`)
- Includes `common.glsl`
- **UBO**: `chimera_camera_ubo`, `u_filter_params` (`vec4`: `x = phi_color`, `y = depth_sigma`, `z = normal_power`, `w = step_size`), `u_filter_texel` (`vec4`: `x = inv_w`, `y = inv_h`, `z = 0.0`, `w = 0.0`)
- **Samplers**: `0: tex_input`, `1: tex_gbuffer_normal`, `2: tex_gbuffer_depth`

### Pass 3C: Deferred Composite (`deferred_composite.material` + `deferred_composite.fp`)
- Includes `common.glsl`, `lighting_common.glsl`, `sdf_volume.glsl`
- **UBO**: `chimera_camera_ubo`, `chimera_lights_ubo`, `chimera_sdf_ubo`, `u_composite_params` (`vec4`: `x = halftone_cell_px`, `y = halftone_thresh`, `z = halftone_strength`, `w = ssr_enabled (0/1)`)
- **Samplers**: `0: tex_gbuffer_albedo`, `1: tex_gbuffer_pbr`, `2: tex_gbuffer_depth`, `3: tex_diffuse`, `4: tex_specular`, `5: tex_shadow`, `6: tex_gbuffer_normal`, `7: tex_gbuffer_pos`, `8: tex_light_probes`

### Pass 4B: Forward Composite Materials (`comp_*.material`)
- Shared fragment UBOs where needed: `chimera_camera_ubo`, `chimera_lights_ubo`, `chimera_sdf_ubo`
- **Standard Composite Samplers**:
  - `0`: material's own `tex_albedo` / `tex_normal` (varies by material)
  - Remaining slots bind pipeline buffers in Pass 4B:
    - Unit `4`: `tex_gbuffer_depth` (`gbuffer.DEPTH`)
    - Unit `5`: `tex_gbuffer_normal` (`gbuffer.COLOR1`)
    - Unit `6`: `tex_lit_bg` (`lit:write()`, frozen opaque HDR background)
    - Unit `7`: `tex_light_probes` (`light_probes`)
    - Unit `8`: `tex_voxel_rad` (`voxel_rad:read()`)
    - Unit `9`: `tex_sdf_baked` (`sdf_baked`)
    - Unit `10`: `tex_sdf_dyn` (`sdf_dynamic:read()`)
  - *Important*: `pass_transparent.lua` binds Units `4..10` globally before drawing `transparent_forward` and `transparent_volume` predicates, while material textures occupy Units `0..3`! This means custom Composite Materials NEVER conflict with engine buffer bindings!

### Pass 4C: Luminance Injection (`radiance_inject.material` + `radiance_inject.fp`)
- Includes `common.glsl`, `sdf_volume.glsl`
- **UBO**: `chimera_camera_ubo`, `chimera_sdf_ubo`, `u_inject_params` (`vec4`: `x = emissive_thresh`, `y = emissive_boost`, `z = decay`, `w = 0.0`)
- **Samplers**: `0: tex_prev_voxel_rad`, `1: tex_lit`, `2: tex_gbuffer_pos`, `3: tex_gbuffer_depth`

### Pass 5 & Effects: Blit, Bloom, Tonemap, Debug
- `blit.material` (`blit.fp`): `0: tex_input`, `u_blit_params` (`vec4`: `x=scale`, `yzw=0`)
- `fx_bloom_extract.material`: `0: tex_input`, `u_bloom_params` (`vec4`: `x=threshold`, `y=knee`, `z=inv_w`, `w=inv_h`)
- `fx_bloom_blur.material`: `0: tex_input`, `u_blur_dir` (`vec4`: `x=dx`, `y=dy`, `z=spread`, `w=0`)
- `fx_bloom_composite.material`: `0: tex_scene`, `1: tex_bloom`, `u_bloom_comp` (`vec4`: `x=intensity`, `yzw=0`)
- `fx_tonemap.material`: `0: tex_input`, `u_tonemap_params` (`vec4`: `x=exposure`, `y=curve (0=ACES,1=Reinhard,2=AgX)`, `z=vignette`, `w=gamma`)
- `debug_visualize.material`: `0: tex_lit`, `1: tex_debug_a`, `2: tex_debug_b`, `3: tex_sdf_baked`, `4: tex_sdf_dyn`, `5: tex_light_probes`, `6: tex_voxel_rad`, `u_debug_params` (`vec4`: `x=mode (0..15)`, `y=cascade_idx (0..7)`, `z=exposure`, `w=gamma`)
