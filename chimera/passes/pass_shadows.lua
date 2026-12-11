--- Pass 3S: ReSTIR Contact SSRT + H1 4-Cascade SDF Cone Shadows.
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
    local sh_res_handle = pool:get_handle("shadow_res")
    local shadow_rt = pool:get_rt("shadow")
    local w, h = pool:get_size("shadow")

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    -- Stage 3S-1: Temporal Reservoir + Contact SSRT + SDF Cone Trace
    ctx.pass_constants.u_mtx_view = ctx.view
    ctx.pass_constants.u_mtx_view_proj = ctx.view_proj
    ctx.pass_constants.u_frame_params = ctx.v4_frame_params
    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_h1_clipmap_to_constants(ctx.pass_constants)

    ctx.v4_rt_budget.x = (sh_cfg and sh_cfg.rays) or 1
    ctx.v4_rt_budget.y = (sh_cfg and sh_cfg.hiz_steps) or 6
    ctx.v4_rt_budget.z = (sh_cfg and sh_cfg.sdf_steps) or 12
    ctx.v4_rt_budget.w = 20.0
    ctx.pass_constants.u_rt_budget = ctx.v4_rt_budget

    ctx.v4_shadow_params.x = (sh_cfg and sh_cfg.max_dist) or 26.0
    ctx.v4_shadow_params.y = 0.25
    ctx.v4_shadow_params.z = 0.30
    ctx.v4_shadow_params.w = (sh_cfg and sh_cfg.cone_angle) or 0.035
    ctx.pass_constants.u_shadow_params = ctx.v4_shadow_params

    render.set_render_target(sh_res_handle:write())
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_texture(2, sh_res_handle:read(), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(3, pool:get_rt("sdf_dynamic"), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "shadow_reservoir")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    for u = 0, 3 do
        render.disable_texture(u)
    end
    sh_res_handle:swap()

    -- Stage 3S-2: Spatial Shadow Resolve
    ctx:apply_camera_to_constants(ctx.pass_constants)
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
