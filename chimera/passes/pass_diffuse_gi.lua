--- Pass 3A: Quarter-Res SSAO + 4-Tap SDFRT Diffuse GI (Reinhard tone-packed RGBA8).
-- @module chimera.passes.pass_diffuse_gi

local gfx = require("chimera.core.gfx")
local lights = require("chimera.core.lights")
local environment = require("chimera.core.environment")

local M = {
    name = "diffuse_gi",
    writes = "diffuse",
    material = "diffuse_gi",
    enabled = true,
}

function M.execute(self, pool, ctx)
    local prof = ctx.profile
    local gi_cfg = prof and prof.diffuse_gi
    if gi_cfg and gi_cfg.enabled == false then
        return
    end

    local gbuffer_rt = pool:get_rt("gbuffer")
    local diff_rt = pool:get_rt("diffuse")
    local w, h = pool:get_size("diffuse")

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    render.set_render_target(diff_rt)
    render.set_viewport(0, 0, w, h)

    ctx.pass_constants.u_mtx_view = ctx.view
    ctx.pass_constants.u_mtx_view_proj = ctx.view_proj
    ctx.pass_constants.u_frame_params = ctx.v4_frame_params
    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_h1_clipmap_to_constants(ctx.pass_constants)

    ctx.v4_gi_params.x = (gi_cfg and gi_cfg.gi_strength) or 1.15
    ctx.v4_gi_params.y = 2.2
    ctx.v4_gi_params.z = 4.5
    ctx.v4_gi_params.w = (gi_cfg and gi_cfg.rays) or 4
    ctx.pass_constants.u_gi_params = ctx.v4_gi_params

    render.enable_texture(0, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_texture(2, pool:get_rt("voxel_rad"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(3, pool:get_rt("sdf_dynamic"), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "diffuse_gi")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()

    for u = 0, 3 do
        render.disable_texture(u)
    end
end

return M
