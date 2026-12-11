--- Pass 4C (Optional): Emissive-weighted radiance injection -> 3D Luminance SDF (voxel_rad).
-- @module chimera.passes.pass_radiance_inject

local gfx = require("chimera.core.gfx")
local environment = require("chimera.core.environment")

local M = {
    name = "radiance_inject",
    writes = "voxel_rad",
    material = "radiance_inject",
    enabled = false,
}

function M.execute(self, pool, ctx)
    if not environment.is_luminance_enabled() then
        return
    end

    local rad_handle = pool:get_handle("voxel_rad")
    local gbuffer_rt = pool:get_rt("gbuffer")
    local lit_rt = pool:get_rt("lit")
    local w, h = rad_handle.w, rad_handle.h

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    render.set_render_target(rad_handle:write())
    render.set_viewport(0, 0, w, h)

    ctx:apply_camera_to_constants(ctx.pass_constants)
    environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)

    ctx.v4_inject_params.x = 1.0
    ctx.v4_inject_params.y = 2.0
    ctx.v4_inject_params.z = 0.92
    ctx.v4_inject_params.w = 0.0
    ctx.pass_constants.u_inject_params = ctx.v4_inject_params

    render.enable_texture(0, rad_handle:read(), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, lit_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(2, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_texture(3, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)

    render.enable_material(self.material or "radiance_inject")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()

    for u = 0, 3 do
        render.disable_texture(u)
    end

    rad_handle:swap()
end

return M
