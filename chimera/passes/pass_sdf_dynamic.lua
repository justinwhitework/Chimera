--- Pass 2B (Optional): Time-sliced 3D JFA + EMA Dynamic SDF propagation.
-- @module chimera.passes.pass_sdf_dynamic

local gfx = require("chimera.core.gfx")
local environment = require("chimera.core.environment")

local M = {
    name = "sdf_dynamic",
    writes = "sdf_dynamic",
    material = "sdf_dynamic",
    enabled = false,
}

local JUMP_STEPS = { 4.0, 2.0, 1.0 }

function M.execute(self, pool, ctx)
    local prof = ctx.profile
    if not prof or not prof.dynamic_sdf then
        return
    end

    local dyn_handle = pool:get_handle("sdf_dynamic")
    local rad_rt = pool:get_rt("voxel_rad")
    local w, h = dyn_handle.w, dyn_handle.h

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    render.set_render_target(dyn_handle:write())
    render.set_viewport(0, 0, w, h)

    environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)
    local step_idx = (ctx.frame_index % #JUMP_STEPS) + 1
    ctx.v4_dyn_sdf_params.x = JUMP_STEPS[step_idx]
    ctx.v4_dyn_sdf_params.y = 0.25
    ctx.v4_dyn_sdf_params.z = environment.get_sdf_config().max_trace_dist or 64.0
    ctx.v4_dyn_sdf_params.w = ctx.frame_index
    ctx.pass_constants.u_dyn_sdf_params = ctx.v4_dyn_sdf_params

    render.enable_texture(0, rad_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, dyn_handle:read(), gfx.BUFFER_COLOR0_BIT)
    render.enable_material(self.material or "sdf_dynamic")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    render.disable_texture(1)
    render.disable_texture(0)

    dyn_handle:swap()
end

return M
