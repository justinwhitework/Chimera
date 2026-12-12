--- Pass 4B: Forward Composite Materials onto lit:read() with frozen background in lit:write().
-- @module chimera.passes.pass_transparent

local gfx = require("chimera.core.gfx")
local lights = require("chimera.core.lights")
local environment = require("chimera.core.environment")

local M = {
    name = "transparent",
    writes = "lit",
    enabled = true,
}

function M.execute(self, pool, ctx)
    local lit_handle = pool:get_handle("lit")
    local gbuffer_rt = pool:get_rt("gbuffer")
    local w, h = lit_handle.w, lit_handle.h

    -- 1. Snapshot lit:read() -> lit:write() so refractive/diffusive Composite Materials
    --    can sample the opaque HDR background without a read-write feedback hazard.
    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    render.set_render_target(lit_handle:write())
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, lit_handle:read(), gfx.BUFFER_COLOR0_BIT)
    render.enable_material("blit")
    ctx.v4_blit_params.x = 1.0
    ctx.blit_constants.u_blit_params = ctx.v4_blit_params
    ctx:draw_fullscreen(ctx.blit_constants)
    render.disable_material()
    render.disable_texture(0)

    -- 2. Render forward Composite Materials onto lit:read()
    render.set_render_target(lit_handle:read())
    render.set_viewport(0, 0, w, h)
    render.set_view(ctx.view)
    render.set_projection(ctx.proj)
    render.set_depth_mask(false)
    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.enable_state(gfx.STATE_BLEND)

    ctx:apply_camera_to_constants(ctx.pass_constants)
    lights.apply_to_constants(ctx.pass_constants, environment)
    environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)
    environment.apply_h1_clipmap_to_constants(ctx.pass_constants)

    -- Bind shared pipeline buffers on Units 4..10 (Units 0..3 remain reserved for per-material textures)
    render.enable_texture(4, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)
    render.enable_texture(5, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(6, lit_handle:write(), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(7, pool:get_rt("light_probes"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(8, pool:get_rt("voxel_rad"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(9, pool:get_rt("sdf_baked"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(10, pool:get_rt("sdf_dynamic"), gfx.BUFFER_COLOR0_BIT)

    -- 2A. Surface Composite Materials (Billboards, Foliage, Glass) — hardware depth-tested against opaque G-Buffer depth
    render.enable_state(gfx.STATE_DEPTH_TEST)
    render.set_depth_func(gfx.COMPARE_FUNC_LEQUAL)
    render.enable_state(gfx.STATE_CULL_FACE)
    render.set_cull_face(gfx.FACE_BACK)
    render.set_blend_func(gfx.BLEND_SRC_ALPHA, gfx.BLEND_ONE_MINUS_SRC_ALPHA)
    render.draw(ctx.predicates.transparent_forward, { constants = ctx.pass_constants })

    for u = 4, 10 do
        render.disable_texture(u)
    end

    -- 2B. Volumetric Proxy Composite Materials (Simple Fog, Luminance Fog) — bind buffers on units 0..3
    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.set_cull_face(gfx.FACE_FRONT)
    render.set_blend_func(gfx.BLEND_ONE, gfx.BLEND_ONE_MINUS_SRC_ALPHA)
    render.enable_texture(0, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)
    render.enable_texture(1, pool:get_rt("voxel_rad"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(2, pool:get_rt("sdf_dynamic"), gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(3, pool:get_rt("light_probes"), gfx.BUFFER_COLOR0_BIT)
    render.draw(ctx.predicates.transparent_volume, { constants = ctx.pass_constants })

    for u = 0, 3 do
        render.disable_texture(u)
    end
    render.disable_state(gfx.STATE_BLEND)
    render.disable_state(gfx.STATE_CULL_FACE)
end

return M
