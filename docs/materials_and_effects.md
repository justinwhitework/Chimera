# Chimera v2 — Materials & Composite Effects Guide

## 1. Authoring Materials in the Three-Tier Taxonomy

### Tier 1: PBR Materials (Deferred Opaque — `Pass 1 → Pass 3C`)
- Use tag `"model"` (back-face culled) or `"model_double_sided"` (no culling).
- Vertex program: `/chimera/shaders/passes/gbuffer_3d.vp`
- Fragment program: `/chimera/shaders/passes/gbuffer.fp`
- Built-in examples:
  - [`pbr_basic.material`](file:///c:/Users/Lucid/Documents/GitHub/Chimera/chimera/examples/materials/pbr_basic.material): Standard metallic-roughness PBR (`shading_model_id = 1`).
  - [`pbr_double_sided.material`](file:///c:/Users/Lucid/Documents/GitHub/Chimera/chimera/examples/materials/pbr_double_sided.material): Tag `"model_double_sided"`, sets `u_gbuffer_flags.x = 1.0` to flip `N` on `!gl_FrontFacing`.

**Shading Model IDs (`u_albedo_tint.w`)**:
- `0`: Stylized PBR + optional 45° halftone shadow dots
- `1`: Standard GGX PBR
- `2`: Subsurface / Foliage wrap shading
- `3`: Clearcoat / Metallic boost
- `4`: Unlit Emissive

### Tier 2: Composite Materials (Forward Geometry — `Pass 4B`)
- Use tag `"transparent_forward"` (back-face culled, alpha blend) or `"transparent_volume"` (front-face culled, premultiplied alpha).
- Include `/chimera/shaders/include/transparent_common.glsl`, `sdf_volume.glsl`, and `lighting_common.glsl`.
- Material-specific textures bind on sampler slots `0..3`; pipeline buffers are automatically bound by `pass_transparent.lua` on slots `4..10` (`tex_gbuffer_depth`, `tex_gbuffer_normal`, `tex_lit_bg`, `tex_light_probes`, `tex_voxel_rad`, `tex_sdf_baked`, `tex_sdf_dyn`).

#### Built-In Composite Material Examples

| Material | Tag | Key Uniforms & Behavior |
| :--- | :--- | :--- |
| `comp_billboard_pbr.material` | `transparent_forward` | `u_vs_billboard` (`x=0` cylindrical / `1` spherical, `y<0` flip U), `u_albedo_tint`, `u_soft_fade` (`x=depth_fade_dist`). Lit via Lightfield + direct sun/point lights. |
| `comp_billboard_unlit.material` | `transparent_forward` | `u_emissive_tint` (`rgb`=color, `a`=HDR boost), `u_soft_fade`. Soft depth intersection fade, premultiplied output. |
| `comp_foliage_pbr.material` | `transparent_forward` | `u_vs_wind` (`x=amp`, `y=freq`, `z=time_scale`), `u_subsurface_tint` (`rgb`=SSS tint, `a`=strength). Wrap-diffuse + view-dependent translucency + Lightfield & SDF sun occlusion. |
| `comp_glass_pbr.material` | `transparent_forward` | `u_glass_params0` (`x=ior`, `y=roughness/frost`, `z=thickness`, `w=opacity`), `u_glass_params1` (`x=rim_power`, `y=clearcoat`, `z=dispersion`, `w=tint_strength`), `u_glass_tint`. Beer-Lambert absorption, frosted multi-tap refraction from `tex_lit_bg`, Fresnel rim, clearcoat, and RGB chromatic dispersion. |
| `comp_fog_simple.material` | `transparent_volume` | `u_fog_color` (`rgb`, `a=density`), `u_fog_params` (`x=height_falloff`, `y=base_height`, `z=start_dist`, `w=max_opacity`). Analytical height + distance exponential fog clipped cleanly against G-Buffer depth. |
| `comp_fog_luminance.material` | `transparent_volume` | `u_fog_color`, `u_fog_vol_params` (`x=density`, `y=height_falloff`, `z=hg_anisotropy`, `w=steps`), `u_fog_noise` (`x=scale`, `y=speed`, `z=edge_softness`, `w=0`). Raymarched volumetric fog on `unit_cube` bounding volume, clipped by SDF & scene depth, lit by `sample_luminance_sdf()` (Lightfield fallback when luminance is off) + Henyey-Greenstein phase. |

---

## 2. Authoring Composite Effects & Using Filter Chains

Composite Effects run fullscreen passes on render targets and plug into any named Filter Chain (especially the built-in `"postfx"` chain):

```lua
local my_effect = {
    name = "my_vignette",
    enabled = true,
    params = { strength = 0.4 },
    execute = function(self, input_rt, output_rt, pool, ctx)
        render.set_render_target(output_rt)
        render.set_viewport(0, 0, pool:get_size(output_rt))
        render.enable_texture(0, input_rt, render.BUFFER_COLOR0_BIT)
        render.enable_material("my_vignette_mat")
        ctx:draw_fullscreen(ctx.constants)
        render.disable_material()
        render.disable_texture(0)
    end,
}

chimera.add_to_chain("postfx", my_effect)
```

### Built-In Example Effects (`chimera/examples/effects/`)
- **`fx_bloom.lua`**: Quarter-res Karis-averaged soft-knee HDR extraction (`threshold = 1.1`, `knee = 0.5`) + 2-pass separable Gaussian blur + additive composite (`intensity = 0.65`).
- **`fx_tonemap.lua`**: Exposure (`1.0`), curve selection (`"aces"`, `"reinhard"`, `"agx"`), vignette (`0.25`), gamma (`2.2`).
