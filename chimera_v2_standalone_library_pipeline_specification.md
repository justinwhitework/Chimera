# Chimera v2 — Standalone Defold Rendering Library Specification

## 1. Overview & Architectural Principles

**Chimera** (`chimera/`) is a standalone, reusable hybrid deferred + software-raytraced 3D rendering library for Defold, distributed as a Git dependency (`library.include_dirs = chimera`).

### Core Pillars

1. **Three-Tier Shader Taxonomy**:

   * **PBR Materials (`Pass 1 → Pass 3C`)**: Deferred opaque geometry writing to the 4-MRT G-Buffer. Lighting cost is decoupled from triangle count and evaluated once per pixel with full RT shadows, SSGI, and SSRT reflections. *(Trade-off: No alpha blending; transparent PBR requires a forward Composite Material.)*

   * **Composite Materials (`Pass 4B`)**: Forward-rendered geometry (`transparent_forward` predicate) providing custom per-fragment rendering, blending, refraction, or self-contained volumetric raymarching/ping-pong simulations. Bounding meshes act purely as conservative volume proxies and z-sort anchors while reading `lit:write()`, `gbuffer`, `sdf_volume`, and `light_probes`.

   * **Composite Effects (`Pass 2, 3, 5`)**: Fullscreen screen-space passes operating on render targets (RT tracing, denoising, bloom, tone mapping, custom post-FX).

2. **100% Hot-Swappable Graph & Preconfigured Scalability Profiles**:

   * Every pass, material override, denoiser profile, and filter chain is registered in a live, mutable graph (`chimera.swap_pass`, `chimera.swap_material`, `chimera.set_profile`).

   * Chimera ships with four built-in preconfigured profiles—**`fast`**, **`balanced`**, **`quality`**, and **`ultra`**—that toggle passes on/off, scale render target resolutions (`DIV8`, `QUARTER`, `HALF`, `FULL`), adjust ray/step budgets, and tune SVGF/À-Trous aggressiveness. Every built-in profile (including `"balanced"` / `"default"`) is a standard Lua manifest that can be hot-swapped or overridden at runtime.

3. **Built-In `"postfx"` Filter Chain (Empty by Default)**:

   * Chimera pre-registers a built-in `"postfx"` Filter Chain initialized as empty (`chains.postfx = {}`) and **automatically attached to the output pass (`pass_output.lua`)**.

   * Out of the box, `lit:read()` blits straight to `DEFAULT_RT` with zero post-processing overhead. Adding post-processing is as simple as appending Composite Effects (such as `fx_bloom` or `fx_tonemap`) into the `"postfx"` chain.

4. **Configurable Multi-Cascade / LOD 3D SDF (Up to 8 Cascades) + Standard Lightfield Fallback**:

   * Baked and/or dynamic 3D SDF resolution, world AABB bounds, and number of clipmap cascades/LOD levels (`1..8`) are configured via `chimera.configure_sdf(...)`.

   * **Lightfield as Standard Fallback**: Whenever the dynamic 3D luminance volume (`Pass 4C` / `voxel_rad`) is disabled/off, the **3D Lightfield (`light_probes`)** is the standard fallback across the entire pipeline—powering offscreen diffuse GI (`Pass 3A`), offscreen/rough reflection fallbacks (`Pass 3B` / `Pass 3C`), and forward composite materials (`comp_fog_luminance`, `comp_billboard_pbr`, `comp_foliage_pbr`).

5. **Reusable Pass Chains ("Filter Chains")**:

   * Chimera splits pass registrations into:

     * **Main Schedule (`main` schedule)**: Executes sequentially every frame.

     * **Named Filter Chains (`chains`)**: Reusable, non-automatic pass sequences (e.g., `"denoise"`, `"postfx"`) that any main pass can attach via `filters = { ... }`.

## 2. Repository Structure (`chimera/`)

```
chimera/
├── game.project                          # [library] include_dirs = chimera
├── chimera.lua                           # Public API: profiles, hot-swap, SDF config, lights, chains, debug
├── chimera.render                        # Bootstrap render resource pointing to /chimera/chimera.render_script
├── chimera.render_script                 # Graph executor: Frame-0 SDF init, rt_pool, main passes & filter chains
├── chimera_passes.collection             # Minimal drop-in collection containing shared fullscreen quad & volume proxy GOs
├── assets/
│   └── white.png                         # 1x1 fallback white texture for unbound samplers
├── tools/
│   └── bake_static_sdf.py              # CLI offline mesh-to-3D-SDF atlas packer (--bounds, --res, --cascades, --out)
├── core/
│   ├── graph.lua                         # Hot-swappable pass registry, main schedule, and named Filter Chains
│   ├── profiles.lua                      # Preconfigured scalability profiles: "fast", "balanced", "quality", "ultra"
│   ├── rt_pool.lua                       # Auto-scaling (FULL/HALF/QUARTER/DIV8/DIV16/FIXED) & ping-pong RT pool
│   ├── frame_context.lua                 # Zero-GC pre-allocated vmath vectors/matrices & frame cycle state
│   ├── lights.lua                        # Directional sun + dynamic point/spot light registry & CB packing
│   ├── environment.lua                   # Hemisphere sky, ambient, exposure, fog & SDF cascade metadata
│   └── denoise_profiles.lua              # Data-driven SVGF (RT-only) & 3x3 A-Trous configurations
├── debug/                                # Opt-in, strippable HTTP debug server & buffer inspector
│   ├── debug_hook.lua                    # Viewport mirror & on-demand readback
│   ├── debug_visualize.fp                # Unpacks RGB, depth, oct normals, variance, velocity, sdf3d & cascades
│   └── http_buffers.lua                  # Non-blocking LuaSocket server on :8001/buffers (PicoCSS UI)
├── passes/
│   ├── pass_gbuffer.lua                  # Pass 1: 4-MRT geometry + octahedral normals + motion vectors
│   ├── pass_hiz.lua                      # Pass 2A: 4-level Hi-Z min/max depth pyramid
│   ├── pass_sdf_dynamic.lua            # Pass 2B (Optional): Time-sliced 3D JFA + EMA SDF
│   ├── pass_light_probes.lua             # Pass 2C: 3D Lightfield irradiance (standard fallback when luminance is off)
│   ├── pass_shadows.lua                # Pass 3S: ReSTIR SSRT + SDF cone shadows (configurable scale & ray budget)
│   ├── pass_diffuse_gi.lua             # Pass 3A: SSAO + 1-bounce SSGI (falls back to 3D Lightfield offscreen)
│   ├── pass_reflections.lua            # Pass 3B: Selective SSRT (or Lightfield reflection fallback in "fast")
│   ├── pass_rt_denoise.lua               # Pass 3D: Exclusive SVGF temporal reprojection + 3x3 A-Trous for RT signals
│   ├── pass_atrous_filter.lua            # Reusable 3x3 A-Trous pass backing the default "denoise" Filter Chain
│   ├── pass_composite.lua                # Pass 3C: Deferred shading dispatch + bilateral upsample -> lit:write()
│   ├── pass_transparent.lua              # Pass 4B: Forward Composite Materials onto lit:read()
│   ├── pass_radiance_inject.lua        # Pass 4C (Optional): Emissive-weighted radiance injection -> luminance SDF
│   └── pass_output.lua                   # Pass 5 & 6: Runs "postfx" chain over lit:read() -> blits to DEFAULT_RT + 2D UI
├── examples/                             # Ready-to-use example materials & Composite Effects
│   ├── effects/
│   │   ├── fx_bloom.lua                  # Example Composite Effect: Quarter-res Karis soft-knee HDR bloom
│   │   └── fx_tonemap.lua                # Example Composite Effect: Exposure, ACES/Reinhard/AgX tone mapping & vignette
│   └── materials/
│       ├── pbr_basic.material            # (PBR) Basic PBR (shading_model_id = 1)
│       ├── pbr_double_sided.material     # (PBR) Double-Sided PBR with fragment normal flip
│       ├── comp_billboard_pbr.material   # (Composite) Camera-facing Billboard lit by SDF/Lightfield
│       ├── comp_billboard_unlit.material # (Composite) Emissive/unlit Billboard with soft depth fade
│       ├── comp_foliage_pbr.material     # (Composite) Alpha-blended Foliage PBR with wrap subsurface & wind
│       ├── comp_glass_pbr.material       # (Composite) Glass PBR (Opacity, Refraction, Frost, Rim, Coat, Dispersion)
│       ├── comp_fog_simple.material      # (Composite) Ultra-simplistic analytical height/distance volumetric fog
│       └── comp_fog_luminance.material   # (Composite) Volumetric fog lit by luminance SDF (Lightfield fallback)
├── meshes/                               # fullscreen_quad.buffer, unit_cube.buffer, billboard_quad.buffer
└── shaders/
    ├── include/
    │   ├── common.glsl                   # Octahedral normal pack/unpack, depth reconstruction, IGN/hashing, GGX
    │   ├── procedural_normal.glsl        # Optional 5-tap cross-gradient normals & rim bevel
    │   ├── sdf_volume.glsl               # Multi-cascade / LOD 3D SDF & luminance/lightfield lookup helpers
    │   ├── lighting_common.glsl          # Deferred & forward PBR/subsurface BRDF & multi-light evaluation
    │   └── transparent_common.glsl       # Ray-box, SDF depth-interval clipping, dispersion & fog math
    └── ...                               # Pass & example .vp / .fp shaders

```

## 3. Built-In Scalability Profiles (`core/profiles.lua`)

Profiles are preconfigured pipeline manifests that toggle optional passes on/off, adjust render target scale policies (`DIV8`, `QUARTER`, `HALF`, `FULL`), tune ray/step counts, and configure SVGF/À-Trous denoising aggressiveness. Any profile can be activated via `chimera.set_profile(name)` or replaced live via `chimera.register_profile(name, manifest)`.

| Feature / Stage | `"fast"` *(Handheld / Low-Spec / Console)* | `"balanced"` *(Default)* | `"quality"` *(High PC)* | `"ultra"` *(Showcase / Max Fidelity)* | 
| ----- | ----- | ----- | ----- | ----- | 
| **Geometry Acceleration** | **Baked SDF only** (`pass_sdf_dynamic = false`, `pass_radiance_inject = false`) | **Baked SDF only** (`pass_sdf_dynamic = false`, `pass_radiance_inject = false`) | **Baked + Dynamic JFA SDF** (`pass_sdf_dynamic = true`, `pass_radiance_inject = true`) | **Baked + Dynamic JFA SDF** (`pass_sdf_dynamic = true`, `pass_radiance_inject = true`) | 
| **Luminance / GI Source** | **3D Lightfield (`light_probes`)** standard fallback | **3D Lightfield (`light_probes`)** standard fallback | **Live 3D Luminance Volume (`voxel_rad`)** + Lightfield blend | **Live 3D Luminance Volume (`voxel_rad`)** + Lightfield blend | 
| **3D Lightfield (`Pass 2C`)** | Active (5 Hz slice update) | Active (10 Hz slice update) | Active (15 Hz slice update) | Active (30 Hz full update) | 
| **Shadows (`Pass 3S`)** | **`DIV8` (1/8 Res)** — 1 ray (6 Hi-Z + 8 SDF steps) | **`QUARTER` (1/4 Res)** — 1 ray (12 Hi-Z + 12 SDF steps) | **`HALF` (1/2 Res)** — 2 rays (16 Hi-Z + 16 SDF steps) | **`HALF` (1/2 Res)** — 4 rays (16 Hi-Z + 16 SDF steps) | 
| **Diffuse GI / SSAO (`Pass 3A`)** | **`DIV8` (1/8 Res)** — 1 cosine ray + Lightfield fallback | **`QUARTER` (1/4 Res)** — 2 cosine rays + Lightfield fallback | **`QUARTER` (1/4 Res)** — 4 cosine rays + Luminance/Lightfield | **`HALF` (1/2 Res)** — 8 cosine rays + Luminance/Lightfield | 
| **Reflections (`Pass 3B`)** | **Lightfield / SDF Reflection Fallback Only** (`pass_reflections` skipped; zero SSRT cost) | **Selective `FULL` Res** — Mirror `<0.15` (32 steps), Checkerboard Glossy `0.15..0.65` (24 steps) | **Selective `FULL` Res** — Mirror `<0.15` (48 steps), Full-rate Glossy `0.15..0.70` (32 steps) | **Full-Rate `FULL` Res** — Mirror `<0.15` (64 steps), Full-rate Glossy `0.15..0.80` (48 steps) | 
| **RT Denoiser (`Pass 3D`)** | **Aggressive** — SVGF + 4× À-Trous (`steps = {1,2,4,8}`, relaxed variance/normal rejection) | **Balanced** — SVGF + 3× À-Trous (`{1,2,4}`) on shadow/diffuse, 2× (`{1,2}`) on specular | **Crisp** — SVGF + 3× À-Trous (`{1,2,4}`) with tighter edge-stopping (`norm_pow` ×1.5) | **Detail-Preserving** — SVGF + 2× À-Trous (`{1,2}`) with high edge preservation | 
| **Target Hardware** | Switch, Steam Deck (60 FPS), integrated GPUs | RX 6700S / Mid-range Laptop @ 1440p 60+ FPS | Desktop RTX 3060 / RX 6700 XT @ 1440p | High-end Desktop GPUs / Offline Capture | 

## 4. Configurable Multi-Cascade / LOD 3D SDF & Lightfield Fallback (`sdf_volume.glsl`)

Chimera parameterizes SDF resolution, world bounds, and cascade/LOD count (`1..8` max) at initialization or runtime:

```
chimera.configure_sdf({
    cascades = 2, -- 1 to 8 cascades/LOD levels (max 8)
    levels = {
        { res = { 256, 32, 256 }, voxel_size = 0.25, mode = "baked",   resource = "/game/sdf_near.png" },
        { res = { 256, 32, 256 }, voxel_size = 1.00, mode = "baked",   resource = "/game/sdf_far.png"  },
        -- Up to 8 cascades (baked or dynamic):
        -- { res = { 64, 16, 64 }, voxel_size = 2.00, mode = "dynamic" }
    },
    luminance_enabled = false,      -- When false, sample_luminance_sdf() automatically falls back to the 3D Lightfield (light_probes)
    luminance_res = { 64, 16, 64 }, -- Configurable 3D luminance volume when enabled
})

```

* **`sdf_volume.glsl` Uniform Contract (Max 8 Cascades)**:

  * `u_sdf_cascade_count` (`int`, `1..8`)

  * `u_sdf_bounds_min[8]`, `u_sdf_bounds_max[8]` (`vec4`: `xyz` = world min/max, `w` = voxel size)

  * `u_sdf_atlas_layout[8]` (`vec4`: `xy` = grid slices X/Y, `zw` = UV offset/scale in the packed atlas)

  * `u_luminance_enabled` (`float` / `int`): Controls whether `sample_luminance_sdf(vec3 world_pos)` reads from the dynamic 3D luminance volume (`voxel_rad`) or uses the **3D Lightfield (`light_probes`)** fallback.

* **`sample_scene_sdf(vec3 world_pos)`**: Iterates from finest cascade `0` up to `u_sdf_cascade_count - 1` (up to `8`), selects the finest cascade containing `world_pos`, smoothly blends across cascade boundaries (`0.5 * voxel_size` transition band), and clips ray intervals cleanly at the outermost cascade AABB.

* **Lightfield Fallback (`sample_luminance_sdf(vec3 world_pos)`)**:

  * **When luminance is off (`u_luminance_enabled == 0`)**: **The 3D Lightfield (`light_probes`) is the standard fallback.** `sample_luminance_sdf()` directly returns trilinearly interpolated irradiance from `light_probes` (which already integrates directional sun occlusion against `baked_sdf`, active point lights, and hemisphere sky light).

  * **When luminance is on (`u_luminance_enabled == 1`)**: Samples `voxel_rad` for dynamic emissive/bounce radiance and smoothly blends into the **3D Lightfield (`light_probes`)** wherever voxel occupancy is empty or outside the luminance volume bounds.

## 5. Hot-Swapping & Named Filter Chains (`core/graph.lua`)

### Terminology: Main Schedule vs. Named Filter Chains

1. **Main Schedule (`schedule = "main"`)**: Ordered list of passes that execute automatically every frame (`gbuffer` → `hiz` → `rt_*` → `composite` → `transparent` → `output`).

2. **Filter Chains (`chains`)**: Named, reusable sub-pipelines that **never execute on their own**. Any pass in the main schedule can attach `filters = { "<chain_name>" }` to have Chimera automatically ping-pong that pass's output target through the chain.

   * **`"denoise"` (Built-In Chain)**: Initialized with `pass_atrous_filter.lua` (3×3 edge-aware À-Trous spatial filter).

   * **`"postfx"` (Built-In Chain)**: Initialized as **empty (`{}`)** and automatically attached to `pass_output.lua` (`filters = { "postfx" }`).

### Denoiser Separation (SVGF vs. Reusable 3×3 À-Trous)

* **RT Denoiser (`pass_rt_denoise.lua`)**: Runs **SVGF** (temporal moment accumulation, variance estimation, and reprojection) + **3×3 À-Trous** exclusively on the internal RT passes (`shadows`, `diffuse_gi`, `reflections`) using `svgf_moments` and G-Buffer motion vectors.

* **Reusable `"denoise"` Filter Chain (`pass_atrous_filter.lua`)**: Backed by the **3×3 edge-aware À-Trous spatial filter** (depth + normal guided, zero temporal history required). Any custom pass—such as a raymarched volumetric effect or noisy screen-space pass—simply declares `filters = { "denoise" }` when added to the main schedule, and Chimera automatically runs the denoiser over its output.

### Hot-Swap, Profile & Filter Chain API (`chimera.lua`)

```
-- 1. Switch between preconfigured scalability profiles ("fast", "balanced", "quality", "ultra")
chimera.set_profile("fast")

-- 2. Enable post-processing by adding Composite Effects to the built-in "postfx" chain
--    ("postfx" is empty by default and automatically runs on the output buffer before blitting to DEFAULT_RT)
chimera.add_to_chain("postfx", require("chimera.examples.effects.fx_bloom"))
chimera.add_to_chain("postfx", require("chimera.examples.effects.fx_tonemap"))

-- 3. Hot-swap an individual pass implementation or shader material on the fly
chimera.swap_pass("rt_denoise", require("my_game.render.custom_denoiser"))
chimera.swap_material("composite", "my_custom_composite_mat")

-- 4. Add a custom raymarched pass and attach the "denoise" Filter Chain
chimera.add_pass({
    name = "custom_volumetric_rays",
    after = "transparent",
    writes = "vol_rays_rt",
    filters = { "denoise" }, -- Automatically runs the reusable 3x3 A-Trous "denoise" chain over vol_rays_rt
    execute = function(self, pool, ctx) ... end
})

-- 5. Override or hot-swap any built-in profile manifest live
chimera.register_profile("balanced", require("my_game.render.custom_balanced_profile"))
chimera.set_profile("balanced")

```

## 6. Built-In Example Materials & Composite Effects (`chimera/examples/`)

### A. PBR Materials (Deferred Opaque — `Pass 1 → Pass 3C`)

| Material | File | Features & Shading Dispatch | 
| ----- | ----- | ----- | 
| **(PBR) Basic PBR** | `examples/materials/pbr_basic.material` | Standard metallic-roughness PBR (`shading_model_id = 1`), albedo, normal, ORM, and emissive support with full deferred RT shadows, SSGI, and SSRT reflections. | 
| **(PBR) Double Sided PBR** | `examples/materials/pbr_double_sided.material` | `CULL_FACE_NONE` with automatic `gl_FrontFacing` world-normal flip in `gbuffer.fp` so thin opaque geometry (fabric, sheet metal, signs) shades accurately from both sides. | 

### B. Composite Materials (Forward Geometry — `Pass 4B` on `transparent_forward`)

All Composite Materials include `transparent_common.glsl`, giving them access to `lit:write()` (background HDR color), `gbuffer` depth/normals, `sdf_volume`, and the **3D Lightfield (`light_probes`)** fallback.

| Material | File | Features & Uniform Controls | 
| ----- | ----- | ----- | 
| **(Composite) Billboard PBR** | `examples/materials/comp_billboard_pbr.material` | Camera-aligned (cylindrical or spherical) quad vertex shader (`gbuffer_billboard.vp`) lit in forward Pass 4B via the 3D Lightfield (`light_probes`) + direct sun/point lights + soft depth fade (`gbuffer.COLOR3.a`). | 
| **(Composite) Billboard Unlit** | `examples/materials/comp_billboard_unlit.material` | Emissive/unlit sprite/particle card with soft depth intersection fade, premultiplied alpha blending, and HDR emissive boost. | 
| **(Composite) Foliage PBR** | `examples/materials/comp_foliage_pbr.material` | Alpha-blended or soft-edge foliage cards/meshes featuring vertex wind sway, wrap-diffuse + view-dependent subsurface translucency (`u_subsurface_tint`), and 3D Lightfield + SDF sun occlusion. | 
| **(Composite) Glass PBR** | `examples/materials/comp_glass_pbr.material` | Physically-inspired forward refractive PBR (`u_glass_params0`, `u_glass_params1`):  • **Opacity & Tint**: Beer-Lambert thickness absorption (`scene_depth - frag_depth`).  • **Refraction & Frost**: Normal-perturbed UV offset into `lit:write()` with roughness-driven multi-tap frost blur.  • **Rim & Coat**: Schlick Fresnel edge rim + crisp secondary clearcoat specular reflection.  • **Dispersion**: RGB wavelength-split IOR offsets (`u_dispersion`) for chromatic aberration through edges. | 
| **(Composite) Fog** | `examples/materials/comp_fog_simple.material` | Ultra-simplistic, lightweight analytical height + distance exponential fog (`u_fog_color`, `u_fog_density`, `u_fog_height_falloff`) clipped cleanly against `gbuffer` linear depth. | 
| **(Composite) Luminance Fog** | `examples/materials/comp_fog_luminance.material` | Raymarched volumetric fog (`CULL_FACE_FRONT` bounding volume + SDF depth-interval clipping) lit via `sample_luminance_sdf()` (using the 3D luminance volume when enabled, or automatically falling back to the **3D Lightfield (`light_probes`)** when off) + directional Henyey-Greenstein phase scattering. | 

### C. Example Composite Effects (`chimera/examples/effects/` — Added to `"postfx"` Chain)

| Effect | File | Behavior When Added to `"postfx"` | 
| ----- | ----- | ----- | 
| **HDR Bloom** | `examples/effects/fx_bloom.lua` | Quarter-res Karis-averaged soft-knee HDR extraction (`threshold = 1.1`) + 2-pass separable Gaussian blur composited additively onto the input target. | 
| **Tone Mapping** | `examples/effects/fx_tonemap.lua` | Configurable exposure, ACES Filmic / Reinhard / AgX curve selection, subtle vignette, and gamma correction. | 

## 7. Frame Execution Flow

```
flowchart TD
    INIT["Frame 0 Init: Configure & Upload SDF Cascades (1..8) + Optional Luminance Volume"]
    G1["Pass 1: G-Buffer (PBR Basic, PBR Double-Sided, Custom G-Buffer Materials)"]
    G1 --> P2A["Pass 2A: Hi-Z Min/Max Mip Chain (4 Levels)"]
    G1 -.->|Ultra / Optional| P2B["Pass 2B: Dynamic SDF Cascade Update (JFA + EMA)"]
    INIT --> P2C["Pass 2C: 3D Lightfield (light_probes — Standard Fallback When Luminance Is Off)"]

    G1 & P2A & INIT --> S1["Pass 3S: ReSTIR SSRT + SDF Cone Shadows (1/8 Res in 'fast', 1/4 in 'balanced', 1/2 in 'quality'/'ultra')"]
    G1 & INIT & P2C --> D1["Pass 3A: SSAO + SSGI Diffuse (1/8..1/2 Res, 3D Lightfield / Luminance Fallback)"]
    G1 & P2A & INIT & P2C --> R1["Pass 3B: Selective SSRT Reflections (Skipped in 'fast' -> Lightfield Fallback; Full Res in 'balanced'+)"]

    S1 & D1 & R1 --> RTD["Pass 3D: RT Denoiser (Exclusive SVGF Temporal + 3x3 A-Trous Scaled by Profile)"]

    G1 & RTD & P2C --> COMP["Pass 3C: Deferred Composite -> lit:write() + lit:swap()"]
    G1 & INIT & P2C & COMP --> TRANS["Pass 4B: Composite Materials (Billboards, Foliage, Glass, Simple/Luminance Fog) -> lit:read()"]
    TRANS -.->|Ultra / Optional| INJ["Pass 4C: Luminance SDF Injection (Falls Back to 3D Lightfield When Off)"]

    TRANS -.->|Any Pass w/ filters={'denoise'}| CHAIN["Filter Chain 'denoise': Reusable 3x3 A-Trous Spatial Filter"]

    TRANS --> POSTFX["Filter Chain 'postfx' (Attached to Output, Empty by Default): User-Added Composite Effects (e.g. fx_bloom -> fx_tonemap)"]
    POSTFX --> OUT["Pass 5 & 6: Blit Output Buffer to DEFAULT_RT + 2D GUI/Text"]

```

## 8. Implementation Checklist

1. **Core Graph, Profiles, Filter Chains & Hot-Swap (`core/graph.lua`, `core/profiles.lua`)**:

   * Implement `main` schedule ordering (`before` / `after` / `replace`), named `chains` (`define_chain`, `add_to_chain`, `remove_from_chain`, `filters = { ... }`), and runtime hot-swapping (`swap_pass`, `swap_material`, `register_profile`, `set_profile`).

   * Ship the four preconfigured profiles (`"fast"`, `"balanced"`, `"quality"`, `"ultra"`) toggling dynamic SDF, luminance injection, SSRT reflections, target scales (`DIV8`/`QUARTER`/`HALF`/`FULL`), ray budgets, and denoiser aggressiveness.

   * Initialize `chains.denoise` with `pass_atrous_filter.lua` (3×3 À-Trous only) and `chains.postfx = {}` (empty by default, attached automatically to `pass_output.lua`).

2. **Configurable Multi-Cascade SDF & Lightfield Fallback (`core/environment.lua`, `shaders/include/sdf_volume.glsl`, `tools/bake_static_sdf.py`)**:

   * Support `1..8` cascades (max 8) with configurable per-level resolution and voxel size, and formalize the **3D Lightfield (`light_probes`)** as the standard fallback across `sample_luminance_sdf()`, offscreen GI, reflections, and volumetric lighting whenever luminance is off.

3. **Example PBR & Composite Materials (`chimera/examples/materials/`)**:

   * Author the 2 deferred PBR examples (`pbr_basic`, `pbr_double_sided`) and 6 forward Composite Material examples (`comp_billboard_pbr`, `comp_billboard_unlit`, `comp_foliage_pbr`, `comp_glass_pbr`, `comp_fog_simple`, `comp_fog_luminance`).

4. **Example Post-FX Composite Effects (`chimera/examples/effects/`)**:

   * Package `fx_bloom.lua` and `fx_tonemap.lua` as standard Filter Chain effects ready to be pushed into `"postfx"` via `chimera.add_to_chain("postfx", ...)`.

5. **Strippable Debug Inspector (`chimera/debug/`)**:

   * Update `debug_visualize.fp` and `:8001/buffers` to inspect arbitrary SDF cascades (`0..7`), 3D Lightfield / luminance volumes, active profile state, and Filter Chain intermediate targets.