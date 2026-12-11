# Chimera v2 — Debugging, Buffer Inspector & Stripping Guide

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

## 2. Opt-In HTTP Buffer Inspector (`:8001/buffers`)

Start the non-blocking LuaSocket inspector during development:

```lua
chimera.start_debug_server(8001)
```

Open `http://127.0.0.1:8001/buffers` in any browser to:
- Switch scalability profiles (`fast`, `balanced`, `quality`, `ultra`) live.
- Select any debug visualization mode (`0..15`) and SDF cascade (`0..7`).
- Toggle dynamic luminance vs. 3D Lightfield fallback.
- Inspect the live `"main"` schedule, pass enable states, active materials, and Filter Chains (`"denoise"`, `"postfx"`).

---

## 3. Stripping `chimera/debug/` for Shipping Builds

`chimera/debug/` is loaded lazily via `pcall(require, "chimera.debug.debug_hook")`. Deleting the `chimera/debug/` folder (or excluding it in Defold bundle excludes) removes the HTTP server and debug hook completely with zero runtime errors in `chimera.render_script`.
