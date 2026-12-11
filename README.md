# Chimera v2

**Chimera** is a standalone, reusable hybrid deferred + software-raytraced 3D rendering library for **Defold**, distributed as a Git library dependency (`library.include_dirs = chimera`).

It pairs a 4-MRT G-Buffer, ReSTIR screen-space raytracing (shadows & reflections), SSGI/SSAO, SVGF temporal+spatial denoising, configurable multi-cascade 3D SDFs (`1..8` cascades), and a 3D Lightfield fallback with a **100% hot-swappable render graph**, **named Filter Chains**, and **four preconfigured scalability profiles**.

---

## Key Features

- **Three-Tier Shader Taxonomy**:
  - **PBR Materials (`Pass 1 → Pass 3C`)**: Deferred opaque geometry with octahedral normals, motion vectors, and quantized shading model dispatch.
  - **Composite Materials (`Pass 4B`)**: Forward-rendered transparents, glass, foliage, billboards, and raymarched volumetrics that sample `lit` HDR background, G-Buffer depth/normals, multi-cascade 3D SDFs, and the 3D Lightfield.
  - **Composite Effects (`Pass 2, 3, 5`)**: Fullscreen screen-space passes and Filter Chain effects (HDR bloom, tone mapping, custom post-FX).
- **Preconfigured Scalability Profiles**: `"fast"`, `"balanced"` *(default)*, `"quality"`, and `"ultra"` — switchable at runtime via `chimera.set_profile(name)` or customizable via `chimera.register_profile(name, manifest)`.
- **Built-In `"postfx"` & `"denoise"` Filter Chains**:
  - `"postfx"` is empty by default (zero overhead out of the box) and automatically attached to `pass_output`. Push `fx_bloom`, `fx_tonemap`, or custom effects anytime.
  - `"denoise"` is backed by a reusable 3×3 edge-aware À-Trous spatial filter (`pass_atrous_filter.lua`) that any custom pass can attach via `filters = { "denoise" }`.
- **Configurable Multi-Cascade 3D SDF (`1..8` Cascades) + 3D Lightfield Fallback**:
  - Configure baked or dynamic cascades with `chimera.configure_sdf(...)` and bake meshes offline with `chimera/tools/bake_static_sdf.py`.
  - Whenever the dynamic luminance volume is off, the **3D Lightfield (`light_probes`)** is the standard fallback across GI, reflections, and volumetric/composite materials.
- **Strippable Debug Inspector**: Built-in buffer visualization modes (`0..15`) and an opt-in non-blocking HTTP inspector on `:8001/buffers`.

---

## 60-Second Quickstart

### 1. Add Chimera as a Defold Library Dependency
In your Defold project's `game.project`, add Chimera's repository ZIP URL under `[project] dependencies` (or copy the `chimera/` folder directly):

```ini
[bootstrap]
render = /chimera/chimera.renderc
```

### 2. Drop the Shared Pass Collection into Your Main Collection
Add `/chimera/chimera_passes.collection` to your root collection (it provides the single shared fullscreen quad mesh used by all fullscreen passes and filter chains).

### 3. Configure Profiles, Post-FX & Lights from Lua

```lua
local chimera = require("chimera.chimera")

function init(self)
    -- Choose a scalability profile: "fast", "balanced" (default), "quality", "ultra"
    chimera.set_profile("balanced")

    -- Configure 1..8 SDF cascades (optional; works with Lightfield fallback even without baked SDFs)
    chimera.configure_sdf({
        cascades = 2,
        levels = {
            { res = { 128, 32, 128 }, voxel_size = 0.25, mode = "baked", resource = "/game/sdf_near.png" },
            { res = { 128, 32, 128 }, voxel_size = 1.00, mode = "baked", resource = "/game/sdf_far.png" },
        },
        luminance_enabled = false, -- uses 3D Lightfield (light_probes) standard fallback
    })

    -- Enable HDR Bloom + ACES Tone Mapping by adding them to the built-in "postfx" Filter Chain
    local fx_bloom = require("chimera.examples.effects.fx_bloom")
    local fx_tonemap = require("chimera.examples.effects.fx_tonemap")
    chimera.add_to_chain("postfx", fx_bloom.new({ threshold = 1.1, intensity = 0.65 }))
    chimera.add_to_chain("postfx", fx_tonemap.new({ exposure = 1.0, curve = "aces" }))

    -- Set sun & point lights
    chimera.set_sun({ dir = vmath.vector3(-0.5, -1.0, -0.4), color = vmath.vector3(1.0, 0.95, 0.88), intensity = 2.2 })
    chimera.add_point_light({ pos = vmath.vector3(0, 2, 0), radius = 8.0, color = vmath.vector3(1.0, 0.55, 0.2), intensity = 3.5 })
end
```

---

## Documentation Index

| Document | Contents |
| :--- | :--- |
| [Architecture & Pipeline](file:///c:/Users/Lucid/Documents/GitHub/Chimera/docs/architecture.md) | Three-tier taxonomy, frame flow, RT layouts, G-Buffer v2 packing, scalability profiles |
| [Public API Reference](file:///c:/Users/Lucid/Documents/GitHub/Chimera/docs/api_reference.md) | Complete Lua API for `chimera.lua`, hot-swapping, filter chains, lights, environment |
| [Shaders & UBO Contracts](file:///c:/Users/Lucid/Documents/GitHub/Chimera/docs/shaders_and_contracts.md) | GLSL includes, shared UBOs, sampler slot contracts, Defold `.material` rules |
| [Materials & Effects Guide](file:///c:/Users/Lucid/Documents/GitHub/Chimera/docs/materials_and_effects.md) | Authoring PBR Materials, Composite Materials, and Composite Effects + built-in presets |
| [Multi-Cascade SDF & Lightfield](file:///c:/Users/Lucid/Documents/GitHub/Chimera/docs/sdf_and_lightfield.md) | Configuring `1..8` SDF cascades, offline mesh baking CLI, dynamic JFA, Lightfield fallback |
| [Debugging & Inspector](file:///c:/Users/Lucid/Documents/GitHub/Chimera/docs/debugging.md) | Buffer visualization modes `0..15`, `:8001/buffers` HTTP inspector, shipping strip guide |
