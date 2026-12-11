--- Pass 2C: H1 4-Cascade 3D Lightfield Injection (Slice 3 / 15 Hz or warmup/cut).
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

    if not ctx.voxel_full_rebuild and ctx.voxel_slice ~= 3 then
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

    lights.apply_to_constants(ctx.pass_constants, environment, true)
    environment.apply_h1_clipmap_to_constants(ctx.pass_constants)

    ctx.v4_probe_params.x = (lf_cfg and lf_cfg.shadow_steps) or 12
    ctx.v4_probe_params.y, ctx.v4_probe_params.z, ctx.v4_probe_params.w = 0.0, 0.0, 0.0
    ctx.pass_constants.u_probe_params = ctx.v4_probe_params

    render.enable_texture(0, pool:get_rt("sdf_dynamic"), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "light_probes")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()

    render.disable_texture(0)
end

return M
