# Chimera — Rendering Pipeline Specification (`v2.1.14`)

**Chimera** is a standalone, reusable hybrid deferred + software-raytraced 3D rendering library for **[Defold](https://defold.com)** 1.14.1+, distributed as a Git library dependency (`library.include_dirs = chimera`) under the [MPL-2.0](LICENSE) license.

This document tracks **what is currently implemented** and **what still needs work**.

---

## 1. Architecture Overview

1. **Three-Tier Shader Taxonomy**:
   - **PBR Materials (`Pass 1 → Pass 3C`)**: Deferred opaque geometry writing to a 4-MRT G-Buffer (`gbuffer`). Lighting is evaluated once per pixel with SSRT/SDF shadows, SSGI/SSAO, and selective SSRT/SDFRT reflections.
   - **Composite Materials (`Pass 4B`)**: Forward-rendered transparents, glass, foliage, billboards, and raymarched volumetrics drawn onto `lit:read()` with a frozen HDR background copy in `lit:write()`.
   - **Composite Effects (`Pass 2, 3, 5` & Filter Chains)**: Fullscreen screen-space passes and reusable Filter Chain effects (`fx_aa`, `fx_bloom`, `fx_tonemap`, custom post-FX).
2. **Hot-Swappable Render Graph & Filter Chains**:
   - Passes, materials, denoiser presets, and scalability profiles are live and mutable via `chimera.lua`.
   - Built-in `"denoise"` chain (3×3 edge-aware À-Trous spatial filter) and `"postfx"` chain (empty by default, attached to `pass_output`).
3. **Asymmetric 4-Cascade 3D SDF Clipmap + Static Baked SDF**:
   - Static `2048×1024` `RGBA8` baked SDF (`sdf_baked`, `256×32×256 @ 0.5m`, `RGB` sRGB albedo, inverted alpha `255 - d_byte`, `MAX_SDF = 24.0m`).
   - Dynamic `1024×1024` `RGBA16F` 4-cascade clipmap shared across `sdf_dynamic` (`geo_sdf`), `light_probes` (`lightfield_sdf`), and `voxel_rad` (`radiosity_sdf`):
     - Cascade 0: `0.25m` (`192×16×192`, `±24m` XZ)
     - Cascade 1: `1.00m` (`96×16×96`, `±48m` XZ)
     - Cascade 2: `3.00m` (`64×16×64`, `±96m` XZ)
     - Cascade 3: `8.00m` (`64×16×64`, `±256m` XZ)
4. **Unified Lighting**: Directional sun (with SSRT + SDF cone shadows), up to 16 Point lights, 8 Spot lights, and 4 Area Box lights.
5. **Debug Hooks Only (No Bundled HTTP Server)**: Lightweight in-viewport visualization modes (`0..15`) and strippable hooks under `chimera/debug/`. No HTTP server is bundled.

---

## 2. Current Implementation Status

### Implemented

| Area | Status | Notes |
| :--- | :--- | :--- |
| **Core Runtime** (`chimera/core/*`) | Implemented | `gfx.lua` (Defold 1.14.1 `graphics.*` shims incl. `COMPARE_FUNC_ALWAYS`/`LEQUAL`), `rt_pool.lua`, `graph.lua`, `frame_context.lua` (per-draw `cb_reproj[1..3]` & `cb_atrous[1..16]`), `profiles.lua`, `denoise_profiles.lua`, `lights.lua` (incl. Area Box lights), `environment.lua` (H1 4-cascade clipmap + `baked_sdf` config). |
| **Public API** (`chimera/chimera.lua`) | Implemented | `VERSION = "2.1.14"`. Profile switching, pass/material hot-swap, Filter Chains, `configure_sdf`, `set_baked_sdf`, `upload_baked_sdf`, `configure_baked_sdf`, `set_luminance_enabled`, `notify_camera_cut`, Directional/Point/Spot/Area Box lights, environment, denoiser overrides, `set_debug_view`, `get_stats`. |
| **Pass 1 — G-Buffer** (`pass_gbuffer.lua`, `gbuffer.fp`) | Implemented | 4-MRT + depth, sRGB→linear albedo, `var_view_z < 28.0` procedural normal cutoff, luminance roughness variation, `emissive / 16.0`, octahedral normals, screen-space motion vectors. |
| **Baked SDF Upload** (`chimera.render_script`, `baked_sdf_source.material`) | Implemented | `sdf_baked` (`2048×1024` `RGBA8`, cleared to `(0,0,0,0)` → `24.0m` empty space) populated from `"baked_sdf_init"` predicate via `chimera.set_baked_sdf(...)` / `chimera.upload_baked_sdf()`. |
| **Pass 2A — Hi-Z Pyramid** (`pass_hiz.lua`) | Implemented (disabled by default) | 4-level min/max depth pyramid (`hiz_1..4`), off by default in H1-aligned profiles (`hiz_enabled = false`). |
| **Pass 2B — Depth SDF Merge** (`pass_sdf_dynamic.lua`, `sdf_dynamic.fp`) | Implemented | Stateless 1-pass 9-tap merge of `sdf_baked` + G-Buffer depth/albedo into `1024×1024` 4-cascade `sdf_dynamic`. |
| **Pass 2C — Lightfield Injection** (`pass_light_probes.lua`, `light_probes.fp`) | Implemented | Slice 3 (15 Hz) / rebuild update into `1024×1024` `light_probes` with sky ambient, Directional+SDF shadow, Point, Spot, and Area Box lights. |
| **Pass 3S — ReSTIR SSRT + SDF Shadows** (`pass_shadows.lua`, `shadow_reservoir.fp`, `shadow_resolve.fp`) | Implemented | Quarter/DIV8/HALF `RGBA8`, 6-step contact SSRT + `h1_trace_sdf_shadow` handoff + temporal reservoir reuse + spatial resolve. |
| **Pass 3A — SSAO + SDFRT Diffuse GI** (`pass_diffuse_gi.lua`, `diffuse_gi.fp`) | Implemented | Quarter/DIV8/HALF `RGBA8`, 4-tap depth SSAO + `h1_trace_diffuse_cone` + sky fallback, Reinhard tone-packed for `RGBA8`. |
| **Pass 3B — Selective Reflections** (`pass_reflections.lua`, `reflections.fp`) | Implemented | `HALF` (balanced/quality) / `FULL` (ultra) `RGBA16F`, skips matte (`>= 0.65`), SDFRT cone trace for glossy (`0.22..0.65`), 20-step SSRT + 4-step binary refine for mirrors (`< 0.22`), writes directly to `specular_denoised`. |
| **Pass 3D — SVGF + À-Trous Denoiser** (`pass_rt_denoise.lua`, `svgf_*`, `atrous_*`) | Implemented | 4-MRT `svgf_moments`, per-draw constant buffers (`cb_reproj`, `cb_atrous`), skips signals with empty `atrous_steps` (specular uses `{}` across all 4 built-in presets), sources `"specular_denoised"` when overridden. |
| **Pass 3C — Deferred Composite** (`pass_composite.lua`, `deferred_composite.fp`) | Implemented | 8-sampler limit compliant, copies hardware depth to `lit:write()` via `gl_FragDepth` (`COMPARE_FUNC_ALWAYS`), H1 sky background ray, 4-tap joint bilateral upsample, Reinhard unpack, Fresnel-weighted `spec_ibl`, H1 `hemi_sky` + `gi_hdr` indirect diffuse, Area Box lights, halftone, unlit override (`shading_id == 3/4`). |
| **Pass 4B — Forward Composite** (`pass_transparent.lua`) | Implemented | Background blit `lit:read() → lit:write()`, hardware depth-tested `transparent_forward` (`COMPARE_FUNC_LEQUAL`), depth-test-disabled `transparent_volume` on dedicated units `0..3`. |
| **Pass 4C — Radiosity Injection** (`pass_radiance_inject.lua`, `radiance_inject.fp`) | Implemented | Slice 3 (15 Hz) / rebuild update into `1024×1024` `voxel_rad` ping-pong with integer clipmap shift reprojection, 8-tap surface bounce/emissive boost, and empty-air carving. |
| **Pass 5 & 6 — Output, Post-FX & UI** (`pass_output.lua`, `fx_aa`, `fx_bloom`, `fx_tonemap`) | Implemented | Runs `"postfx"` chain over `lit`, blits (or debug visualizes) to `DEFAULT_RT`, renders 2D `gui` and `text`. |
| **Volumetric Fog Examples** (`comp_fog_luminance`, `comp_fog_simple`) | Implemented | Migrated to H1 4-cascade `geo_sdf` / `voxel_rad`, compacted units `0..2` / `0`, HLSL 5.1 safe (no nested loops, `textureLod`), normalized HG scattering. |
| **Debug Hooks** (`chimera/debug/*`) | Implemented | `debug_hook.lua` (hooks & view state only, HTTP server removed) + `debug_visualize.fp`/`.material` (modes `0..15`, `tex_debug_b` removed). |
| **Zero-Warning Pass/Debug Audit** | Implemented | `validate_assets.py` enforces `#version 140`, MRT extensions, zero bare scalars in UBOs, `<= 8` samplers on pass/effect/debug shaders, and zero unused constants/samplers on pass and debug materials. |

### Built-In Scalability Profiles (`chimera/core/profiles.lua`)

| Stage | `fast` | `balanced` *(Default)* | `quality` | `ultra` |
| :--- | :--- | :--- | :--- | :--- |
| **Dynamic SDF (`Pass 2B`)** | Off | On | On | On |
| **Radiosity (`Pass 4C`)** | Off | On (Slice 3) | On (Slice 3) | On (Slice 3) |
| **Lightfield (`Pass 2C`)** | 5 Hz | 15 Hz (Slice 3) | 15 Hz (Slice 3) | 30 Hz |
| **Hi-Z (`Pass 2A`)** | Off | Off | Off | Off |
| **Shadows (`Pass 3S`)** | `DIV8` | `QUARTER` | `QUARTER` | `HALF` |
| **Diffuse GI (`Pass 3A`)** | `DIV8` | `QUARTER` | `QUARTER` | `HALF` |
| **Reflections (`Pass 3B`)** | Off | `HALF` | `HALF` | `FULL` |
| **Specular À-Trous** | Skipped (`{}`) | Skipped (`{}`) | Skipped (`{}`) | Skipped (`{}`) |

---

## 3. Repository Structure

```text
chimera/
├── assets/white.png
├── chimera.lua                          # Public API (v2.1.14)
├── chimera.render                       # Render resources
├── chimera.render_script                # Frame loop, RT init, baked SDF upload & graph executor
├── chimera_passes.collection            # Shared fullscreen quad & volume proxy GOs
├── core/
│   ├── denoise_profiles.lua             # SVGF + A-Trous presets
│   ├── environment.lua                  # Sky, ambient, exposure, fog, H1 4-cascade & baked SDF config
│   ├── frame_context.lua                # Zero-GC state, predicates, per-draw constant buffers
│   ├── gfx.lua                          # Defold 1.14.1+ graphics/render constant shims
│   ├── graph.lua                        # Main schedule & named Filter Chains
│   ├── lights.lua                       # Sun + 16 Point + 8 Spot + 4 Area Box lights
│   ├── profiles.lua                     # fast / balanced / quality / ultra presets
│   └── rt_pool.lua                      # Auto-scaling & ping-pong RT pool
├── debug/
│   ├── debug_hook.lua                   # Strippable hooks & view state (no HTTP server)
│   ├── debug_visualize.fp               # Buffer visualization shader (modes 0..15)
│   └── debug_visualize.material
├── examples/
│   ├── effects/                         # fx_aa.lua, fx_bloom.lua, fx_tonemap.lua
│   └── materials/                       # pbr_*, comp_*, baked_sdf_source.material
├── materials/passes/                    # Fullscreen pass & effect .material definitions
├── meshes/                              # fullscreen_quad, unit_cube, billboard_quad
├── passes/                              # 13 modular pipeline pass scripts
├── shaders/
│   ├── include/                         # common, procedural_normal, sdf_volume, lighting_common, transparent_common
│   ├── passes/                          # Core deferred, RT, SDF, SVGF & composite shaders
│   └── examples/                        # Post-FX, billboard, foliage, glass, fog & baked SDF shaders
└── tools/
    └── bake_static_sdf.py               # Offline mesh-to-SDF baker CLI
```

---

## 4. What Needs to Be Worked On

### High Priority (Visual Parity & Shader Consistency)
1. **Live Visual Calibration vs. Heretic (H1)**:
   - Verify and tune indirect GI intensity, sky ambient balance, shadow softness/contact handoff, mirror-to-glossy reflection roughness transitions, and volumetric fog density/scattering directly in Defold against the H1 benchmark scene.
2. **Migrate Remaining Forward Example Materials to H1 4-Cascade Clipmap**:
   - `comp_billboard_pbr.fp`, `comp_billboard_unlit.fp`, `comp_foliage_pbr.fp`, and `comp_glass_pbr.fp` (and their `.material` files) still reference the legacy `chimera_sdf_ubo` and 11-sampler slot layout instead of the H1 `1024×1024` 4-cascade clipmap helpers (`h1_sample_geo_sdf`, `h1_sample_radiance`) and compacted `<= 8` sampler slots.
   - Verify HLSL 5.1 (`LANGUAGE_HLSL_51`) cross-compilation cleanly across all remaining example materials on Windows/DirectX builds.
3. **Update `debug_visualize.fp` Modes `12..14` for the 4-Cascade Clipmap**:
   - Modes `12` (SDF raycast), `13` (Lightfield), and `14` (Luminance volume) still sample via the legacy `chimera_sdf_ubo` functions instead of `h1_sample_geo_sdf` / `h1_sample_radiance`.
4. **Replace Periodic Baked SDF Re-Upload**:
   - `chimera.render_script` currently re-runs `upload_baked_sdf()` during warmup (`frame_index <= 10`) and every 30 frames (`frame_index % 30 == 0`) to handle async collection proxies. Replace the periodic re-upload with an explicit upload/ready signal once host scenes call `chimera.upload_baked_sdf()` after level load.

### Cleanup & Optimization
5. **Remove or Reuse Legacy Reflection Artifacts**:
   - `ssr_reservoir` (RT, shader, material, and `chimera.render` entry) and the unused `specular` RT remain allocated/registered even though `pass_reflections` outputs directly to `specular_denoised`.
6. **Hi-Z Lifecycle**:
   - `pass_hiz` is disabled by default, but `hiz_1..4` RTs are still allocated on startup and resize. Allocate them lazily or only when `hiz_enabled = true`.
7. **Offline SDF Baker Alignment**:
   - Confirm `chimera/tools/bake_static_sdf.py` emits the exact `2048×1024` `RGBA8` (`256×32×256` slices, `8×4` tile grid, inverted alpha `255 - d_byte`, `MAX_SDF = 24.0m`) format expected by `h1_sample_baked_sdf`.
8. **Automated Verification Gaps**:
   - `tests/run_tests.lua` uses a mocked Defold API and `tests/validate_assets.py` performs static checks only. Add a headless/screenshot Defold build or CI check (including `bob.jar` shader cross-compilation for GLSL/HLSL 5.1) to catch shader regressions before publishing.
