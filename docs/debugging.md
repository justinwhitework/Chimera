# Chimera — Debugging, Hooks & Stripping Guide

Chimera provides lightweight in-viewport buffer visualization and strippable debug hooks (`chimera/debug/debug_hook.lua`) so host projects can wire up their own inspector UI or external tooling without bundling an HTTP server in the library.

---

## 1. Real-Time Buffer Visualization (`chimera.set_debug_view`)

Switch views at runtime via `chimera.set_debug_view(mode, cascade_idx, chain_rt_name)` or by posting `{ mode = N }` to the render script (`msg.post("@render:", "set_debug_view", { mode = 1 })`):

| Mode | View | Mode | View |
| :--- | :--- | :--- | :--- |
| `0` | Final Lit / Post-FX Output | `8` | Shadows (`shadow_denoised`) |
| `1` | G-Buffer Albedo (`COLOR0.rgb`) | `9` | Diffuse GI + SSAO (`diffuse_denoised`) |
| `2` | Octahedral World Normals (`COLOR1.rg` unpacked) | `10` | Reflections (`specular_denoised`) |
| `3` | PBR ORM (`R=AO, G=Roughness, B=Metallic`) | `11` | SVGF Shared Variance (`svgf_moments.COLOR2`) |
| `4` | Screen-Space Motion Vectors (`COLOR1.ba`) | `12` | 3D SDF Raycast (Cascade `cascade_idx` `0..7`) |
| `5` | Shading Model IDs (`COLOR0.a * 15` colorized) | `13` | 3D Lightfield (`light_probes` raycast/slice) |
| `6` | Linearized Depth (`gbuffer.DEPTH`) | `14` | 3D Luminance Volume (`voxel_rad` raycast) |
| `7` | Hi-Z Min/Max Depth (`hiz_2`) | `15` | Named RT / Filter Chain Target (`chain_rt_name`) |

---

## 2. Debug Hook & Stats API (`chimera/debug/debug_hook.lua`)

`chimera.render_script` calls the following hooks on each frame when `chimera/debug/debug_hook.lua` is present:

- `debug_hook.begin_frame(ctx)` — applies active `mode`, `cascade`, and `chain_rt` to the frame context.
- `debug_hook.end_frame(ctx)` — records `last_frame_ms`.
- `debug_hook.set_debug_view(mode, cascade_idx, chain_rt_name)` — updates the active debug view state.
- `debug_hook.get_state()` — returns `{ mode, cascade, chain_rt, last_frame_ms }`.

Use `chimera.get_stats()`, `chimera.get_schedule()`, and `chimera.get_chain(name)` from your own GUI, console, or external tooling to inspect live pipeline state.

---

## 3. Stripping `chimera/debug/` for Shipping Builds

`chimera/debug/` is loaded lazily via `pcall(require, "chimera.debug.debug_hook")`. Deleting the `chimera/debug/` folder (or excluding it in Defold bundle excludes) removes the debug hooks and visualization shader cleanly with zero runtime errors in `chimera.render_script`.
