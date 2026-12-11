--- Pass 3A: SSAO + 1-Bounce SSGI with 3D Lightfield / Luminance SDF fallback.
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

    ctx:apply_camera_to_constants(ctx.pass_constants)
    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)

    ctx.v4_ao_params.x = (gi_cfg and gi_cfg.ao_strength) or 0.75
    ctx.v4_ao_params.y = 0.95
    ctx.v4_ao_params.z = 0.04
    ctx.v4_ao_params.w = 1.8
    ctx.pass_constants.u_ao_params = ctx.v4_ao_params

    ctx.v4_gi_params.x = (gi_cfg and gi_cfg.gi_strength) or 0.65
    ctx.v4_gi_params.y = 2.2
    ctx.v4_gi_params.z = 4.5
    ctx.v4_gi_params.w = (gi_cfg and gi_cfg.rays) or 2
    ctx.pass_constants.u_gi_params = ctx.v4_gi_params

    render.enable_texture(0, gbuffer_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(2, gbuffer_rt, gfx.BUFFER_COLOR2_BIT)
    render.enable_texture(3, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_texture(4, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)
    render.enable_texture(5, pool:get_rt("voxel_rad"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(6, pool:get_rt("light_probes"), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "diffuse_gi")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()

    for u = 0, 6 do
        render.disable_texture(u)
    end
end

return M
