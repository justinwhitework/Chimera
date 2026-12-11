--- Pass 2C: 3D Lightfield irradiance (standard fallback when dynamic luminance is off).
-- @module chimera.passes.pass_light_probes

local gfx = require("chimera.core.gfx")
local lights = require("chimera.core.lights")
local environment = require("chimera.core.environment")

local M = {
    name = "light_probes",
    writes = "light_probes",
    material = "light_probes",
    enabled = true,
}

function M.execute(self, pool, ctx)
    local prof = ctx.profile
    local lf_cfg = prof and prof.lightfield
    if lf_cfg and lf_cfg.enabled == false then
        return
    end

    local hz = (lf_cfg and lf_cfg.update_hz) or 10
    local interval = math.max(1, math.floor(60 / math.max(hz, 1) + 0.5))
    if ctx.frame_index > 1 and (ctx.frame_index % interval) ~= 0 then
        return
    end

    local rt = pool:get_rt("light_probes")
    local w, h = pool:get_size("light_probes")

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    render.set_render_target(rt)
    render.set_viewport(0, 0, w, h)

    ctx:apply_camera_to_constants(ctx.pass_constants)
    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)

    local slice_count = (lf_cfg and lf_cfg.slice_count) or 16
    local shadow_steps = (lf_cfg and lf_cfg.shadow_steps) or 12
    ctx.v4_probe_params.x = 0.0
    ctx.v4_probe_params.y = slice_count
    ctx.v4_probe_params.z = environment.is_luminance_enabled() and 0.35 or 0.0
    ctx.v4_probe_params.w = shadow_steps
    ctx.pass_constants.u_probe_params = ctx.v4_probe_params

    render.enable_texture(0, pool:get_rt("sdf_baked"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, pool:get_rt("sdf_dynamic"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(2, pool:get_rt("voxel_rad"), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "light_probes")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()

    render.disable_texture(2)
    render.disable_texture(1)
    render.disable_texture(0)
end

return M
