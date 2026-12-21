# Chimera

**Chimera** is a standalone, reusable hybrid deferred + software-raytraced 3D rendering library for **[Defold](https://defold.com)**, distributed as a Git library dependency (`library.include_dirs = chimera`).

It pairs a 4-MRT G-Buffer, ReSTIR screen-space raytracing (shadows & reflections), SSGI/SSAO, SVGF temporal+spatial denoising, an asymmetric 4-cascade 3D SDF clipmap (`geo_sdf`, `lightfield_sdf`, `radiosity_sdf`), and unified lighting (Directional, Point, Spot, and Area Box) with a **hot-swappable render graph**, **named Filter Chains**, and **four preconfigured scalability profiles**.

---

## Key Features

- **Three-Tier Shader Taxonomy**:
  - **PBR Materials (`Pass 1 → Pass 3C`)**: Deferred opaque geometry with octahedral normals, motion vectors, procedural normals, and shading model dispatch.
  - **Composite Materials (`Pass 4B`)**: Forward-rendered transparents, glass, foliage, billboards, and raymarched volumetrics sampling the HDR scene copy, G-Buffer depth/normals, 3D SDF clipmap, and radiosity volume.
  - **Composite Effects (`Pass 2, 3, 5`)**: Fullscreen screen-space passes and Filter Chain effects (anti-aliasing, HDR bloom, tone mapping, custom post-FX).
- **Preconfigured Scalability Profiles**: `"fast"`, `"balanced"` *(default)*, `"quality"`, and `"ultra"` — switchable at runtime via `chimera.set_profile(name)` or customizable via `chimera.register_profile(name, manifest)`.
- **Built-In `"postfx"` & `"denoise"` Filter Chains**:
  - `"postfx"` is empty by default (zero overhead out of the box) and automatically attached to `pass_output`. Push `fx_aa`, `fx_bloom`, `fx_tonemap`, or custom effects anytime.
  - `"denoise"` is backed by a reusable 3×3 edge-aware À-Trous spatial filter (`pass_atrous_filter.lua`) that any custom pass can attach via `filters = { "denoise" }`.
- **Static Baked SDF + Asymmetric 4-Cascade 3D Clipmap**:
  - Upload a static `2048×1024` `RGBA8` baked SDF (`RGB` albedo, inverted `A` distance) with `chimera.set_baked_sdf(...)` and `chimera.upload_baked_sdf()`, or configure custom cascades with `chimera.configure_sdf(...)`.
  - Dynamic G-Buffer depth merges into the `1024×1024` 4-cascade clipmap automatically; when luminance injection is disabled, the 3D Lightfield (`light_probes`) acts as the fallback.
- **Unified Lighting**: Up to 16 Point lights, 8 Spot lights, 4 Area Box lights, and a Directional sun with SDF cone shadows.
- **Strippable Debug Hooks**: Built-in buffer visualization modes (`0..15`) via `chimera.set_debug_view(...)` and strippable hooks in `chimera/debug/debug_hook.lua` for wiring up your own external debugger or UI.

---

## Quickstart

### 1. Add Chimera as a Defold Library Dependency
In your Defold project's `game.project`, add Chimera's repository ZIP URL under `[project] dependencies` (or copy the `chimera/` folder directly), and set the render resource:

```ini
[bootstrap]
render = /chimera/chimera.renderc
```

### 2. Add the Shared Pass Collection
Add `/chimera/chimera_passes.collection` to your root collection (it provides the shared fullscreen quad mesh used by fullscreen passes and filter chains).

### 3. Configure Profiles, Post-FX, Baked SDF & Lights

```lua
local chimera = require("chimera.chimera")

function init(self)
    -- Scalability profile: "fast", "balanced" (default), "quality", "ultra"
    chimera.set_profile("balanced")

    -- Optional: configure a 2048x1024 RGBA8 baked SDF (uploaded via a quad tagged "baked_sdf_init")
    chimera.set_baked_sdf({
        origin = { -48.0, -4.5, -16.0 },
        voxel_size = 0.5,
    })

    -- Optional: enable AA, HDR Bloom & ACES Tone Mapping on the built-in "postfx" Filter Chain
    local fx_aa      = require("chimera.examples.effects.fx_aa")
    local fx_bloom   = require("chimera.examples.effects.fx_bloom")
    local fx_tonemap = require("chimera.examples.effects.fx_tonemap")
    chimera.add_to_chain("postfx", fx_aa.new({ denoise_strength = 0.65, fxaa_strength = 0.75 }))
    chimera.add_to_chain("postfx", fx_bloom.new({ threshold = 1.1, intensity = 0.35 }))
    chimera.add_to_chain("postfx", fx_tonemap.new({ exposure = 1.0, curve = "aces" }))

    -- Lights (Directional, Point, Spot, Area Box)
    chimera.set_sun({ dir = vmath.vector3(-0.55, -0.58, -0.60), color = vmath.vector3(1.0, 0.82, 0.60), intensity = 3.2 })
    chimera.add_point_light({ pos = vmath.vector3(0, 2, 0), radius = 8.0, color = vmath.vector3(1.0, 0.55, 0.2), intensity = 3.5 })
end
```

---

## Documentation

| Document | Contents |
| :--- | :--- |
| [Architecture & Pipeline](docs/architecture.md) | Three-tier taxonomy, frame flow, RT layouts, G-Buffer packing, scalability profiles |
| [Public API Reference](docs/api_reference.md) | Lua API for `chimera.lua`, hot-swapping, filter chains, lights, baked SDF, environment |
| [Shaders & UBO Contracts](docs/shaders_and_contracts.md) | GLSL includes, shared UBOs, sampler limits & contracts, Defold `.material` rules |
| [Materials & Effects Guide](docs/materials_and_effects.md) | Authoring PBR Materials, Composite Materials, and Composite Effects + built-in presets |
| [Multi-Cascade SDF & Lightfield](docs/sdf_and_lightfield.md) | Configuring SDF cascades, offline mesh baking CLI, dynamic clipmap, Lightfield fallback |
| [Debugging & Hooks](docs/debugging.md) | Buffer visualization modes `0..15`, debug hooks API, shipping strip guide |

---

Chimera `v2.1.14` · Licensed under the [Mozilla Public License 2.0 (MPL-2.0)](LICENSE) · Built for [Defold](https://defold.com)
