# Chimera v2 — Architecture & Pipeline Specification

## 1. Three-Tier Shader Taxonomy

Chimera organizes every GPU shader and material into three clear tiers:

1. **PBR Materials (`Pass 1 → Pass 3C`)** — *Deferred Opaque*
   - Predicates: `"model"` (back-face culled) and `"model_double_sided"` (no culling, flips world normal on back faces).
   - Writes surface properties once into the 4-MRT G-Buffer (`gbuffer_rt`).
   - Lighting cost is decoupled from triangle count and evaluated once per screen pixel with ReSTIR SSRT shadows, SSGI diffuse bounce, and SSRT reflections.
   - *Constraint*: No alpha blending; use `discard` alpha-cutout or a Composite Material for semi-transparency.
2. **Composite Materials (`Pass 4B`)** — *Forward Transparent & Volumetric*
   - Predicates: `"transparent_forward"` (back-face culled, standard alpha/premultiplied blending) and `"transparent_volume"` (front-face culled so rays never clip when the camera enters a bounding box, premultiplied alpha).
   - Reads background HDR color from `lit:write()` (a frozen copy of the opaque composite), G-Buffer depth/normals, multi-cascade 3D SDFs, and the 3D Lightfield (`light_probes`), writing directly onto `lit:read()`.
3. **Composite Effects (`Pass 2, 3, 5` & Filter Chains)** — *Fullscreen Screen-Space*
   - Draws `chimera_fullscreen_quad` using `render.enable_material(material_name)`.
   - Operates on `rt_pool` render targets (RT tracing, SVGF/À-Trous denoising, bloom, tone mapping, custom post-FX).

---

## 2. Frame Execution Flow

```mermaid
flowchart TD
    INIT["Frame 0 Init: Configure & Upload SDF Cascades (1..8) + Optional Luminance Volume"]
    G1["Pass 1: G-Buffer (model + model_double_sided -> 4-MRT + Depth)"]
    G1 --> P2A["Pass 2A: Hi-Z Min/Max Mip Chain (4 Levels: 1/2 .. 1/16)"]
    G1 -.->|quality / ultra| P2B["Pass 2B: Dynamic SDF Cascade Update (Time-Sliced JFA + EMA)"]
    INIT --> P2C["Pass 2C: 3D Lightfield (light_probes — Standard Fallback When Luminance Is Off)"]

    G1 & P2A & INIT --> S1["Pass 3S: ReSTIR SSRT + SDF Cone Shadows (DIV8 / QUARTER / HALF)"]
    G1 & INIT & P2C --> D1["Pass 3A: SSAO + 1-Bounce SSGI (DIV8 / QUARTER / HALF, Lightfield/Luminance Fallback)"]
    G1 & P2A & INIT & P2C --> R1["Pass 3B: Selective SSRT Reflections (Skipped in fast; FULL Res in balanced+)"]

    S1 & D1 & R1 --> RTD["Pass 3D: RT Denoiser (Exclusive SVGF Temporal + 3x3 A-Trous)"]

    G1 & RTD & P2C --> COMP["Pass 3C: Deferred Composite -> lit:write() -> lit:swap()"]
    G1 & INIT & P2C & COMP --> TRANS["Pass 4B: Forward Composite Materials (lit:read() w/ background copy in lit:write())"]
    TRANS -.->|quality / ultra| INJ["Pass 4C: Luminance SDF Injection (voxel_rad)"]

    TRANS -.->|Any Pass w/ filters={'denoise'}| CHAIN["Filter Chain 'denoise': Reusable 3x3 A-Trous Spatial Filter"]
    TRANS --> POSTFX["Filter Chain 'postfx' (Attached to pass_output, Empty by Default): fx_bloom -> fx_tonemap"]
    POSTFX --> OUT["Pass 5 & 6: Blit lit:read() (or Debug Mode) to DEFAULT_RT + 2D GUI/Text"]
```

---

## 3. G-Buffer v2 Layout (`gbuffer_rt`, `FULL` Resolution)

| Attachment | Format | Filter | Channel Packing |
| :--- | :--- | :--- | :--- |
| `COLOR0` | `RGBA8` | `LINEAR` | `RGB` = Base Albedo, `A` = `shading_model_id / 15.0` (`0`=Stylized PBR+Halftone, `1`=Standard PBR, `2`=Subsurface/Foliage, `3`=Clearcoat/Metal, `4`=Unlit Emissive) |
| `COLOR1` | `RGBA16F` | `NEAREST` | `RG` = Octahedral World Normal `[-1, 1]`, `BA` = Screen-Space Motion Vector (`curr_uv - prev_uv`) |
| `COLOR2` | `RGBA8` | `NEAREST` | `R` = AO `[0, 1]`, `G` = Roughness `[0.04, 1.0]`, `B` = Metallic `[0, 1]`, `A` = Emissive / Custom Param `[0, 1]` |
| `COLOR3` | `RGBA16F` | `NEAREST` | `RGB` = World Position, `A` = Positive Linear View Depth (`-view_pos.z`) |
| `DEPTH` | `DEPTH` (`TEXTURE_BIT`) | `NEAREST` | Hardware Z `[0, 1]` |

---

## 4. Render Target Pool (`core/rt_pool.lua`)

Targets support automatic viewport-relative scaling (`FULL`, `HALF`, `QUARTER`, `DIV8`, `DIV16`) as well as `FIXED = { w, h }`. Changing profiles via `chimera.set_profile(...)` or receiving `window_resized` automatically resizes affected targets.

| Logical Handle | Ping-Pong | Default Scale | Format | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| `gbuffer` | No | `FULL` | 4×MRT + Depth | Geometry attributes, octahedral normals, motion vectors |
| `hiz_1..4` | No | `HALF` .. `DIV16` | `RGBA16F` (`NEAREST`) | Hierarchical min (`R`) / max (`G`) depth pyramid |
| `sdf_baked` | No | `FIXED` | `RGBA16F` (`LINEAR`) | Uploaded/baked multi-cascade 3D SDF 2D slice atlas |
| `sdf_dynamic` | Yes | `FIXED` | `RGBA16F` (`LINEAR`) | Dynamic JFA + EMA 3D SDF (`R`=dist, `G`=occ, `B`=carve) |
| `light_probes` | No | `FIXED` | `RGBA16F` (`LINEAR`) | 3D Lightfield irradiance grid (standard fallback) |
| `voxel_rad` | Yes | `FIXED` | `RGBA16F` (`LINEAR`) | Dynamic 3D luminance volume (`RGB`=radiance, `A`=occ) |
| `shadow_res` | Yes | Profile (`DIV8`/`QUARTER`/`HALF`) | `RGBA16F` (`NEAREST`) | ReSTIR shadow temporal reservoirs |
| `shadow` | No | Profile | `RGBA16F` (`LINEAR`) | Spatially resolved shadow visibility |
| `shadow_denoised` | No | Profile | `RGBA16F` (`LINEAR`) | SVGF-denoised shadow visibility |
| `diffuse` | No | Profile | `RGBA16F` (`LINEAR`) | Raw `SSGI (RGB) + SSAO (A)` |
| `diffuse_denoised` | No | Profile | `RGBA16F` (`LINEAR`) | SVGF-denoised `SSGI + SSAO` |
| `ssr_res` | Yes | `FULL` (disabled in `fast`) | `RGBA16F` (`NEAREST`) | ReSTIR reflection temporal reservoirs |
| `specular` | No | `FULL` | `RGBA16F` (`LINEAR`) | Raw SSRT / Lightfield reflections |
| `specular_denoised` | No | `FULL` | `RGBA16F` (`LINEAR`) | SVGF-denoised reflections |
| `svgf_moments` | Yes | Profile (`DIV8`/`QUARTER`/`HALF`) | 4×`RGBA16F` | `M1+hist`, `M2+depth`, `SharedVariance(sh,df,sp,hist)`, `PrevOctNormal` |
| `lit` | Yes | `FULL` | `RGBA16F` (`LINEAR`) | Main HDR scene (`read()` = active HDR, `write()` = scratch / frozen background) |
| `bloom_a`, `bloom_b` | No | `QUARTER` | `RGBA16F` (`LINEAR`) | Bloom extraction & separable Gaussian blur |
| `scratch_half`, `scratch_full` | No | `HALF` / `FULL` | `RGBA16F` (`LINEAR`) | Reusable scratch targets for SVGF and Filter Chains |

### `lit` Ping-Pong & Background Handoff Contract
- `Pass 3C` (`pass_composite`) renders opaque lighting into `lit:write()` and calls `lit:swap()`, making the opaque HDR scene available on `lit:read()`.
- `Pass 4B` (`pass_transparent`) blits `lit:read()` into `lit:write()` first so refractive/diffusive Composite Materials (glass, luminance fog) can safely sample `lit:write()` as a read-only background texture while blending forward onto `lit:read()`.
- `Pass 5` (`pass_output`) runs the `"postfx"` Filter Chain over `lit`. Each effect reads `lit:read()`, writes `lit:write()`, and calls `lit:swap()`. Finally, `pass_output` blits `lit:read()` (or the active debug mode) to `render.RENDER_TARGET_DEFAULT`.

---

## 5. Built-In Scalability Profiles (`core/profiles.lua`)

| Feature / Stage | `"fast"` | `"balanced"` *(Default)* | `"quality"` | `"ultra"` |
| :--- | :--- | :--- | :--- | :--- |
| **Dynamic SDF (`Pass 2B`)** | Off (Baked SDF only) | Off (Baked SDF only) | On (JFA + EMA) | On (JFA + EMA) |
| **Luminance Volume (`Pass 4C`)** | Off (Lightfield fallback) | Off (Lightfield fallback) | On + Lightfield blend | On + Lightfield blend |
| **3D Lightfield (`Pass 2C`)** | Active (5 Hz slice) | Active (10 Hz slice) | Active (15 Hz slice) | Active (30 Hz full) |
| **Shadows (`Pass 3S`)** | `DIV8`, 1 ray (6 Hi-Z + 8 SDF) | `QUARTER`, 1 ray (12 Hi-Z + 12 SDF) | `HALF`, 2 rays (16 Hi-Z + 16 SDF) | `HALF`, 4 rays (16 Hi-Z + 16 SDF) |
| **Diffuse GI (`Pass 3A`)** | `DIV8`, 1 cosine ray + Lightfield | `QUARTER`, 2 cosine rays + Lightfield | `QUARTER`, 4 cosine rays + Luminance/Lightfield | `HALF`, 8 cosine rays + Luminance/Lightfield |
| **Reflections (`Pass 3B`)** | Skipped (Lightfield fallback) | `FULL`, Mirror `<0.15` (32), Checker Glossy `0.15..0.65` (24) | `FULL`, Mirror `<0.15` (48), Full Glossy `0.15..0.70` (32) | `FULL`, Mirror `<0.15` (64), Full Glossy `0.15..0.80` (48) |
| **RT Denoiser (`Pass 3D`)** | Aggressive: SVGF + 4× À-Trous `{1,2,4,8}` | Balanced: SVGF + 3× `{1,2,4}` (sh/df), 2× `{1,2}` (sp) | Crisp: SVGF + 3× `{1,2,4}`, `norm_pow × 1.5` | Detail-Preserving: SVGF + 2× `{1,2}` |
