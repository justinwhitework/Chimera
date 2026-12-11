--- Pass 3S: ReSTIR SSRT + Multi-Cascade SDF Cone Shadows (DIV8 / QUARTER / HALF).
-- @module chimera.passes.pass_shadows

local gfx = require("chimera.core.gfx")
local lights = require("chimera.core.lights")
local environment = require("chimera.core.environment")

local M = {
    name = "shadows",
    writes = "shadow",
    material = "shadow_reservoir",
    resolve_material = "shadow_resolve",
    enabled = true,
}

function M.execute(self, pool, ctx)
    local prof = ctx.profile
    local sh_cfg = prof and prof.shadows
    if sh_cfg and sh_cfg.enabled == false then
        return
    end

    local gbuffer_rt = pool:get_rt("gbuffer")
    local hiz_rt = pool:get_rt("hiz_2")
    local sh_res_handle = pool:get_handle("shadow_res")
    local shadow_rt = pool:get_rt("shadow")
    local w, h = pool:get_size("shadow")

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    -- Stage 3S-1: Temporal Reservoir + SSRT + SDF Cone Trace
    ctx:apply_camera_to_constants(ctx.pass_constants)
    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)

    ctx.v4_rt_budget.x = (sh_cfg and sh_cfg.rays) or 1
    ctx.v4_rt_budget.y = (sh_cfg and sh_cfg.hiz_steps) or 12
    ctx.v4_rt_budget.z = (sh_cfg and sh_cfg.sdf_steps) or 12
    ctx.v4_rt_budget.w = 14.0
    ctx.pass_constants.u_rt_budget = ctx.v4_rt_budget

    ctx.v4_shadow_params.x = (sh_cfg and sh_cfg.max_dist) or 24.0
    ctx.v4_shadow_params.y = 0.14
    ctx.v4_shadow_params.z = 0.28
    ctx.v4_shadow_params.w = (sh_cfg and sh_cfg.cone_angle) or 0.04
    ctx.pass_constants.u_shadow_params = ctx.v4_shadow_params

    render.set_render_target(sh_res_handle:write())
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_texture(2, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)
    render.enable_texture(3, hiz_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(4, sh_res_handle:read(), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(5, pool:get_rt("sdf_baked"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(6, pool:get_rt("sdf_dynamic"), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "shadow_reservoir")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    for u = 0, 6 do
        render.disable_texture(u)
    end
    sh_res_handle:swap()

    -- Stage 3S-2: Spatial Shadow Resolve
    ctx.v4_resolve_params.x = w
    ctx.v4_resolve_params.y = h
    ctx.v4_resolve_params.z = 5.0
    ctx.v4_resolve_params.w = 0.0
    ctx.pass_constants.u_resolve_params = ctx.v4_resolve_params

    render.set_render_target(shadow_rt)
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)
    render.enable_texture(2, sh_res_handle:read(), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.resolve_material or "shadow_resolve")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    for u = 0, 2 do
        render.disable_texture(u)
    end
end

return M
