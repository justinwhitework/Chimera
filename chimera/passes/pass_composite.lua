--- Pass 3C: Deferred Shading Dispatch + Bilateral Upsample -> lit:write() -> lit:swap().
-- @module chimera.passes.pass_composite

local gfx = require("chimera.core.gfx")
local lights = require("chimera.core.lights")
local environment = require("chimera.core.environment")

local M = {
    name = "composite",
    writes = "lit",
    material = "deferred_composite",
    enabled = true,
    halftone = {
        cell_px = 6.5,
        thresh = 0.72,
        strength = 0.52,
    },
}

function M.execute(self, pool, ctx)
    local gbuffer_rt = pool:get_rt("gbuffer")
    local lit_handle = pool:get_handle("lit")
    local w, h = lit_handle.w, lit_handle.h

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    ctx:apply_camera_to_constants(ctx.pass_constants)
    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)

    local ssr_on = (ctx.profile and ctx.profile.reflections and ctx.profile.reflections.enabled) and 1.0 or 0.0
    local ht = self.halftone or M.halftone
    ctx.v4_composite_params.x = ht.cell_px or 6.5
    ctx.v4_composite_params.y = ht.thresh or 0.72
    ctx.v4_composite_params.z = ht.strength or 0.52
    ctx.v4_composite_params.w = ssr_on
    ctx.pass_constants.u_composite_params = ctx.v4_composite_params

    render.set_render_target(lit_handle:write())
    render.set_viewport(0, 0, w, h)

    render.enable_texture(0, gbuffer_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR2_BIT)
    render.enable_texture(2, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)
    render.enable_texture(3, pool:get_rt("diffuse_denoised"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(4, pool:get_rt("specular_denoised"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(5, pool:get_rt("shadow_denoised"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(6, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(7, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_texture(8, pool:get_rt("light_probes"), gfx.BUFFER_COLOR0_BIT)

    render.enable_material(self.material or "deferred_composite")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()

    for u = 0, 8 do
        render.disable_texture(u)
    end

    lit_handle:swap()
end

return M
