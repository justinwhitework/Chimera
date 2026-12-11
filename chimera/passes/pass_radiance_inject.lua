--- Pass 4C: H1 4-Cascade Radiosity & Emissive Injection (Slice 3 / 15 Hz or warmup/cut) -> voxel_rad ping-pong.
-- @module chimera.passes.pass_radiance_inject

local gfx = require("chimera.core.gfx")
local environment = require("chimera.core.environment")

local M = {
    name = "radiance_inject",
    writes = "voxel_rad",
    material = "radiance_inject",
    enabled = true,
}

function M.execute(self, pool, ctx)
    if not environment.is_luminance_enabled() then
        return
    end

    if not ctx.voxel_full_rebuild and ctx.voxel_slice ~= 3 then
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

    ctx.pass_constants.u_mtx_view_proj = ctx.view_proj
    ctx.pass_constants.u_camera_pos = ctx.v4_camera_pos
    ctx.pass_constants.u_frame_params = ctx.v4_frame_params
    environment.apply_h1_clipmap_to_constants(ctx.pass_constants)

    ctx.v4_inject_params.x = 1.0
    ctx.v4_inject_params.y = 2.0
    ctx.v4_inject_params.z = 0.92
    ctx.v4_inject_params.w = 1.0
    ctx.pass_constants.u_inject_params = ctx.v4_inject_params

    render.enable_texture(0, rad_handle:read(), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, pool:get_rt("light_probes"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(2, lit_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(3, gbuffer_rt, gfx.BUFFER_COLOR2_BIT)
    render.enable_texture(4, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)

    render.enable_material(self.material or "radiance_inject")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()

    for u = 0, 4 do
        render.disable_texture(u)
    end

    rad_handle:swap()
end

return M
