--- Pass 2B: 1-Pass Stateless Depth-Buffer SDF Merge -> 1024x1024 4-cascade geo_sdf (sdf_dynamic).
-- @module chimera.passes.pass_sdf_dynamic

local gfx = require("chimera.core.gfx")
local environment = require("chimera.core.environment")

local M = {
    name = "sdf_dynamic",
    writes = "sdf_dynamic",
    material = "sdf_dynamic",
    enabled = true,
}

function M.execute(self, pool, ctx)
    local prof = ctx.profile
    if prof and prof.dynamic_sdf == false then
        return
    end

    local dyn_handle = pool:get_handle("sdf_dynamic")
    local gbuffer_rt = pool:get_rt("gbuffer")
    local w, h = dyn_handle.w, dyn_handle.h

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    render.set_render_target(dyn_handle:write())
    render.set_viewport(0, 0, w, h)

    ctx.pass_constants.u_mtx_view_proj = ctx.view_proj
    environment.apply_h1_clipmap_to_constants(ctx.pass_constants)

    render.enable_texture(0, pool:get_rt("sdf_baked"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(2, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_material(self.material or "sdf_dynamic")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    render.disable_texture(2)
    render.disable_texture(1)
    render.disable_texture(0)

    dyn_handle:swap()
end

return M
