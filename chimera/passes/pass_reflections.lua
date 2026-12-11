--- Pass 3B: H1 Selective Reflections (Mirror SSRT + Glossy SDFRT -> specular_denoised).
-- Skipped in "fast" profile for Lightfield/Diffuse GI fallback.
-- @module chimera.passes.pass_reflections

local gfx = require("chimera.core.gfx")
local lights = require("chimera.core.lights")
local environment = require("chimera.core.environment")

local M = {
    name = "reflections",
    writes = "specular_denoised",
    material = "reflections",
    enabled = true,
}

function M.execute(self, pool, ctx)
    local prof = ctx.profile
    local refl_cfg = prof and prof.reflections
    if refl_cfg and refl_cfg.enabled == false then
        return
    end

    local gbuffer_rt = pool:get_rt("gbuffer")
    local spec_rt = pool:get_rt("specular_denoised")
    local w, h = pool:get_size("specular_denoised")

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    ctx.pass_constants.u_mtx_view = ctx.view
    ctx.pass_constants.u_mtx_view_proj = ctx.view_proj
    ctx.pass_constants.u_mtx_prev_view_proj = ctx.prev_view_proj
    ctx.pass_constants.u_camera_pos = ctx.v4_camera_pos
    ctx.pass_constants.u_frame_params = ctx.v4_frame_params

    ctx.v4_ssr_budget.x = (refl_cfg and refl_cfg.max_roughness) or 0.65
    ctx.v4_ssr_budget.y = (refl_cfg and refl_cfg.mirror_steps) or 20
    ctx.v4_ssr_budget.z = (refl_cfg and refl_cfg.glossy_steps) or 12
    ctx.v4_ssr_budget.w = 0.0
    ctx.pass_constants.u_ssr_budget = ctx.v4_ssr_budget

    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_h1_clipmap_to_constants(ctx.pass_constants)

    render.set_render_target(spec_rt)
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR2_BIT)
    render.enable_texture(2, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_texture(3, pool:get_rt("lit"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(4, pool:get_rt("voxel_rad"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(5, pool:get_rt("sdf_dynamic"), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "reflections")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    for u = 0, 5 do
        render.disable_texture(u)
    end
end

return M
