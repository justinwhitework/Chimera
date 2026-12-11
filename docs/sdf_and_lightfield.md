# Chimera v2 — Multi-Cascade 3D SDF & 3D Lightfield Fallback

## 1. Multi-Cascade 3D SDF Architecture (`1..8` Cascades)

Chimera stores 3D distance fields in 2D slice atlases (`cols x rows` XY/XZ slices packed into a single 2D `RGBA16F` texture) and supports **1 to 8 cascades/LOD levels** simultaneously.

```lua
chimera.configure_sdf({
    cascades = 2,
    levels = {
        { res = { 256, 32, 256 }, voxel_size = 0.25, mode = "baked", resource = "/game/sdf_near.png" },
        { res = { 256, 32, 256 }, voxel_size = 1.00, mode = "baked", resource = "/game/sdf_far.png" },
    },
    luminance_enabled = false,
})
```

### Cascade Lookup & Blending (`sdf_volume.glsl`)
- `sample_scene_sdf(tex_baked, tex_dyn, world_pos)` iterates from finest cascade `0` up to `u_sdf_meta.x - 1` (`1..8`).
- The finest cascade whose `[bounds_min, bounds_max]` contains `world_pos` is sampled trilinearly.
- Near the cascade border (`< 0.5 * voxel_size` from the edge), it smoothly blends with the next coarser cascade so raymarched shadows and reflections never pop.
- If a dynamic cascade (`Pass 2B`, enabled in `"quality"` and `"ultra"`) is active, `min(d_baked, d_dyn)` fuses dynamic moving geometry into the baked world SDF.

---

## 2. 3D Lightfield (`light_probes`) as Standard Fallback

Whenever the dynamic 3D luminance volume (`Pass 4C` / `voxel_rad`) is disabled (`luminance_enabled = false`, the default in `"fast"` and `"balanced"`), the **3D Lightfield (`Pass 2C` / `light_probes`)** serves as the standard irradiance fallback across the entire pipeline:

1. **`sample_luminance_sdf(tex_voxel_rad, tex_probes, world_pos)`**: Returns trilinearly interpolated `light_probes` directly when `u_sdf_meta.y == 0`; blends `voxel_rad` with `light_probes` wherever `voxel_rad` occupancy is empty or out of bounds when enabled.
2. **Diffuse GI (`Pass 3A`)**: Fills offscreen indirect bounce from `sample_luminance_sdf()`.
3. **Reflections (`Pass 3B` / `Pass 3C`)**: In `"fast"` (where SSRT is skipped) or for offscreen/rough rays, reflections sample the 3D Lightfield + hemisphere sky.
4. **Composite Materials (`Pass 4B`)**: `comp_billboard_pbr`, `comp_foliage_pbr`, and `comp_fog_luminance` light seamlessly from `light_probes`.

---

## 3. Offline SDF Baker CLI (`chimera/tools/bake_static_sdf.py`)

Bake any Wavefront `.obj` level or prop mesh into a multi-cascade 2D slice atlas PNG + `.lua` / `.json` manifest:

```bash
python chimera/tools/bake_static_sdf.py \
  --mesh assets/level.obj \
  --bounds -32,-4,-32,32,12,32 \
  --res 128,32,128 \
  --cascades 2 \
  --out assets/sdf/level_sdf
```

- **Flags**:
  - `--mesh`: Path to `.obj` triangle mesh.
  - `--bounds`: `minx,miny,minz,maxx,maxy,maxz` for cascade 0 (coarser cascades expand geometrically by `2^i` around the center unless `--cascade-bounds` is given).
  - `--res`: `Rx,Ry,Rz` voxel resolution per cascade.
  - `--cascades`: Number of cascades (`1..8`).
  - `--out`: Output prefix (`<out>_c0.png`, ..., `<out>_manifest.json`, `<out>_config.lua`).
  - `--sign-mode`: `ray` (odd-even parity raycast, default) or `unsigned`.
- Works with zero external dependencies (pure Python PNG encoder built in; uses `numpy` automatically if installed for faster baking).
