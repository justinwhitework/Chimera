--- Pass 3B: Selective Full-Res SSRT Reflections (skipped in "fast" -> Lightfield fallback).
-- @module chimera.passes.pass_reflections

local lights = require("chimera.core.lights")
local environment = require("chimera.core.environment")

local M = {
    name = "reflections",
    writes = "specular",
    reservoir_material = "ssr_reservoir",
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
    local hiz_rt = pool:get_rt("hiz_2")
    local ssr_res = pool:get_handle("ssr_res")
    local spec_rt = pool:get_rt("specular")
    local w, h = pool:get_size("specular")

    render.disable_state(render.STATE_DEPTH_TEST)
    render.disable_state(render.STATE_CULL_FACE)
    render.disable_state(render.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    ctx:apply_camera_to_constants(ctx.pass_constants)

    -- Stage 3B-1: Selective SSRT Temporal Reservoir
    ctx.v4_ssr_budget.x = (refl_cfg and refl_cfg.max_roughness) or 0.65
    ctx.v4_ssr_budget.y = (refl_cfg and refl_cfg.mirror_steps) or 32
    ctx.v4_ssr_budget.z = (refl_cfg and refl_cfg.glossy_steps) or 24
    ctx.v4_ssr_budget.w = (refl_cfg and refl_cfg.checkerboard) and 1.0 or 0.0
    ctx.pass_constants.u_ssr_budget = ctx.v4_ssr_budget

    ctx.v4_ssr_params.x = 0.85
    ctx.v4_ssr_params.y = 0.12
    ctx.v4_ssr_params.z = 0.25
    ctx.v4_ssr_params.w = 12.0
    ctx.pass_constants.u_ssr_params = ctx.v4_ssr_params

    render.set_render_target(ssr_res:write())
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, gbuffer_rt, render.BUFFER_COLOR0_BIT)
    render.enable_texture(1, gbuffer_rt, render.BUFFER_COLOR1_BIT)
    render.enable_texture(2, gbuffer_rt, render.BUFFER_COLOR2_BIT)
    render.enable_texture(3, gbuffer_rt, render.BUFFER_COLOR3_BIT)
    render.enable_texture(4, gbuffer_rt, render.BUFFER_DEPTH_BIT)
    render.enable_texture(5, hiz_rt, render.BUFFER_COLOR0_BIT)
    render.enable_texture(6, ssr_res:read(), render.BUFFER_COLOR0_BIT)

    render.enable_material(self.reservoir_material or "ssr_reservoir")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    for u = 0, 6 do
        render.disable_texture(u)
    end
    ssr_res:swap()

    -- Stage 3B-2: Spatial Reuse + SDF / Lightfield Offscreen Reflection Fallback
    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)

    ctx.v4_ssr_resolve.x = 0.85
    ctx.v4_ssr_resolve.y = 1.8
    ctx.v4_ssr_resolve.z = 6.0
    ctx.v4_ssr_resolve.w = (refl_cfg and refl_cfg.max_roughness) or 0.65
    ctx.pass_constants.u_ssr_params = ctx.v4_ssr_resolve

    render.set_render_target(spec_rt)
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, gbuffer_rt, render.BUFFER_COLOR0_BIT)
    render.enable_texture(1, gbuffer_rt, render.BUFFER_COLOR1_BIT)
    render.enable_texture(2, gbuffer_rt, render.BUFFER_COLOR2_BIT)
    render.enable_texture(3, gbuffer_rt, render.BUFFER_COLOR3_BIT)
    render.enable_texture(4, gbuffer_rt, render.BUFFER_DEPTH_BIT)
    render.enable_texture(5, ssr_res:read(), render.BUFFER_COLOR0_BIT)
    render.enable_texture(6, pool:get_rt("sdf_baked"), render.BUFFER_COLOR0_BIT)
    render.enable_texture(7, pool:get_rt("sdf_dynamic"), render.BUFFER_COLOR0_BIT)
    render.enable_texture(8, pool:get_rt("voxel_rad"), render.BUFFER_COLOR0_BIT)
    render.enable_texture(9, pool:get_rt("light_probes"), render.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "reflections")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    for u = 0, 9 do
        render.disable_texture(u)
    end
end

return M
