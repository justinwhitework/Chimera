# Chimera v2 — Public API Reference (`chimera.lua`)

Import Chimera anywhere in your Defold Lua scripts (game scripts or render hooks):

```lua
local chimera = require("chimera.chimera")
```

All functions are safe to call before or after `chimera.render_script` initializes; pre-init calls are buffered and applied on Frame 0.

---

## 1. Scalability Profiles

### `chimera.set_profile(name)`
Activates a registered scalability profile (`"fast"`, `"balanced"`, `"quality"`, or `"ultra"`, or a custom profile registered via `register_profile`). Automatically updates render target scales, pass enable states, ray budgets, Lightfield cadence, and SVGF/À-Trous presets.
- **Returns**: `boolean ok, string|nil err`

### `chimera.get_profile()`
Returns `(name, manifest_table)` for the currently active profile.

### `chimera.register_profile(name, manifest)`
Registers or hot-swaps a profile manifest table at runtime. If `name` is currently active, changes apply immediately.

### `chimera.list_profiles()`
Returns a sorted array of registered profile names.

---

## 2. Render Graph & Hot-Swapping

### `chimera.add_pass(pass_def)`
Inserts a pass into the `"main"` schedule.
- `pass_def` fields:
  - `name` (`string`, required): Unique pass identifier.
  - `execute` (`function(self, pool, ctx)`, required): Per-frame execution callback.
  - `before` (`string`, optional): Insert immediately before this pass name.
  - `after` (`string`, optional): Insert immediately after this pass name.
  - `replace` (`string`, optional): Replace an existing pass in place.
  - `writes` (`string`, optional): RT pool handle written by this pass (required if `filters` is set).
  - `filters` (`string[]`, optional): Ordered list of Filter Chain names (e.g., `{ "denoise" }`) run over `writes`.
  - `material` (`string`, optional): Default material name from `chimera.render` (can be swapped live).
  - `enabled` (`boolean`, optional, default `true`).

### `chimera.remove_pass(name)`
Removes a pass from the `"main"` schedule.

### `chimera.swap_pass(name, pass_def_or_fn)`
Hot-swaps an existing pass's `execute` function (if passed a `function`) or full pass table (preserving position if `before`/`after` are omitted).

### `chimera.swap_material(pass_name, material_name)`
Hot-swaps the active material name used by a pass (e.g., `chimera.swap_material("composite", "my_custom_composite")`). The material must be registered in `chimera.render` or an equivalent `.render` resource list.

### `chimera.set_pass_enabled(pass_name, enabled)`
Enables or disables a pass without removing it from the schedule.

### `chimera.get_pass(pass_name)`
Returns the pass descriptor table or `nil`.

### `chimera.get_schedule()`
Returns an ordered list of pass names in the `"main"` schedule.

---

## 3. Named Filter Chains

Filter Chains are reusable sub-pipelines that never execute on their own. Any main pass declaring `filters = { "<chain>" }` automatically ping-pongs its `writes` RT through the chain.

Built-in chains:
- **`"denoise"`**: Pre-populated with `pass_atrous_filter` (3×3 depth+normal edge-aware À-Trous spatial filter).
- **`"postfx"`**: Empty by default (`{}`), automatically attached to `pass_output`.

### `chimera.define_chain(name, effects)`
Creates or replaces a named Filter Chain with an array of effect descriptors/functions.

### `chimera.add_to_chain(name, effect, index)`
Appends an effect (or inserts at `index`) into chain `name`. Creates the chain if it does not yet exist.
- `effect` may be:
  - A table `{ name = "...", execute = function(self, input_rt, output_rt, pool, ctx, params) ... end, enabled = true, params = {...} }`
  - Or a pass/effect module created via `fx_aa.new(...)` / `fx_bloom.new(...)` / `fx_tonemap.new(...)`.

### `chimera.remove_from_chain(name, effect_name_or_index)`
Removes an effect from chain `name` by name or 1-based index.

### `chimera.clear_chain(name)`
Removes all effects from chain `name`.

### `chimera.get_chain(name)`
Returns the array of effects registered in chain `name`.

---

## 4. Multi-Cascade SDF & Lightfield Configuration

### `chimera.configure_sdf(config)`
Configures `1..8` SDF cascades (max 8) and optional dynamic 3D luminance volume:

```lua
chimera.configure_sdf({
    cascades = 2, -- integer 1..8
    levels = {
        {
            res = { 256, 32, 256 },
            voxel_size = 0.25,
            bounds_min = { -32, -4, -32 }, -- optional; auto-centered around origin if omitted
            mode = "baked",                -- "baked" or "dynamic"
            resource = "/game/sdf_near.png",
        },
        {
            res = { 256, 32, 256 },
            voxel_size = 1.00,
            mode = "baked",
            resource = "/game/sdf_far.png",
        },
    },
    luminance_enabled = false,      -- false -> sample_luminance_sdf() uses 3D Lightfield fallback
    luminance_res = { 64, 16, 64 }, -- 3D luminance volume resolution when enabled
    luminance_voxel_size = 1.0,
    lightfield_res = { 64, 16, 64 },
    lightfield_voxel_size = 1.0,
    follow_camera = true,           -- snaps dynamic/lightfield bounds to camera XZ
})
```

### `chimera.get_sdf_config()`
Returns the resolved SDF & Lightfield configuration table.

### `chimera.set_luminance_enabled(enabled)`
Toggles `u_sdf_meta.y` (`0` = 3D Lightfield standard fallback, `1` = 3D luminance volume + Lightfield blend).

### `chimera.set_baked_sdf(opts)` / `chimera.configure_baked_sdf(origin, voxel_size)`
Configures the static baked SDF (`sdf_baked`, default `2048×1024` `RGBA8` covering `256×32×256` slices with inverted alpha `255 - d_byte`) and schedules an upload on the next frame:
- `opts`: `{ origin = { x, y, z }, voxel_size = 0.5, width = 2048, height = 1024, predicate = "baked_sdf_init" }`
- Place a fullscreen quad model in your scene with `/chimera/examples/materials/baked_sdf_source.material` (tag `"baked_sdf_init"`) pointing `tex0` at your baked SDF PNG.

### `chimera.upload_baked_sdf()`
Forces `sdf_baked` to re-upload from the `"baked_sdf_init"` predicate on the next frame (useful after switching scenes/levels).

---

## 5. Lights

### `chimera.set_sun(opts)` / `chimera.set_directional(dir, r, g, b, intensity)`
Configures the directional sun light. `set_sun` accepts `{ dir = vmath.vector3(...), color = vmath.vector3(...), intensity = 2.0, cone_angle = 0.04 }`.

### `chimera.add_point_light(opts)` *(or `(pos, radius, r, g, b, intensity)`)*
Adds a dynamic point light (up to `16` active). Returns numeric light `id` or `nil` if full.

### `chimera.update_point_light(id, opts)`
Updates position, radius, color, or intensity of point light `id`.

### `chimera.remove_point_light(id)`
Frees slot `id`.

### `chimera.add_spot_light(opts)`
Adds a dynamic spot light (up to `8` active): `{ pos, dir, radius, inner_angle, outer_angle, color, intensity }`. Angles are in radians (full cone or half-cone; defaults `inner = 0.35`, `outer = 0.55`). Returns `id`.

### `chimera.update_spot_light(id, opts)` / `chimera.remove_spot_light(id)`
Updates or removes spot light `id`.

### `chimera.add_area_box_light(opts)`
Adds an axis-aligned Area Box light (up to `4` active): `{ pos, half_extents, falloff, color, intensity }`. Contributes to both direct `deferred_composite` lighting and `light_probes` injection. Returns `id`.

### `chimera.update_area_box_light(id, opts)` / `chimera.remove_area_box_light(id)`
Updates or removes Area Box light `id`.

### `chimera.clear_lights()` / `chimera.reset_lights()`
Clears dynamic point/spot/area lights or resets all lights to defaults.

---

## 6. Environment & Denoiser

### `chimera.set_sky(opts)`
Sets hemisphere sky colors: `{ zenith = vmath.vector3(...), horizon = vmath.vector3(...), ground = vmath.vector3(...) }`.

### `chimera.set_ambient(r, g, b, intensity)` *(or table `{ color, intensity }`)*
Sets base ambient light.

### `chimera.set_exposure(exposure)`
Sets scene exposure multiplier used by tone mapping / output.

### `chimera.set_fog(opts)`
Sets global analytical fog defaults `{ color = vmath.vector3(...), density = 0.02, height_falloff = 0.15, base_height = 0.0 }`.

### `chimera.get_environment()`
Returns a read-only view of current environment settings.

### `chimera.set_denoise_profile(signal_or_overrides, overrides)`
Overrides SVGF/À-Trous settings at runtime (e.g., `chimera.set_denoise_profile("shadows", { atrous_steps = { 1, 2, 4, 8 } })`).

### `chimera.get_denoise_profile()`
Returns the active denoiser configuration table.

---

## 7. Camera & Debugging

### `chimera.set_camera(view, proj)`
Optional manual view/projection override when not using a Defold camera component.

### `chimera.notify_camera_cut()`
Invalidates temporal SVGF/ReSTIR history and forces a full 4-cascade clipmap rebuild on the next frame (preventing ghosting on teleports or cuts).

### `chimera.set_debug_view(mode, cascade_idx, chain_rt_name)`
Switches debug visualization (`0` = Final, `1..15` = buffer/SDF/Lightfield views). `cascade_idx` (`0..7`) selects which SDF cascade mode `12` raycasts.

### `chimera.start_debug_server(port)` / `chimera.stop_debug_server()`
Starts or stops the opt-in LuaSocket HTTP buffer inspector (default port `8001`, route `/buffers`). No-op if `chimera/debug/` has been stripped.

### `chimera.get_stats()`
Returns `{ frame_index, profile, width, height, pass_count, active_passes, light_counts, area_lights, sdf_cascades, luminance_enabled }`.
