--- Pass 5 & 6: Runs "postfx" Filter Chain over lit:read() -> blits to DEFAULT_RT + 2D UI.
-- @module chimera.passes.pass_output

local environment = require("chimera.core.environment")

local M = {
    name = "output",
    writes = "lit",
    filters = { "postfx" },
    run_filters_inside = true,
    material = "debug_visualize",
    enabled = true,
}

local function bind_debug_targets(mode, pool, ctx)
    local gbuffer_rt = pool:get_rt("gbuffer")
    local debug_a = gbuffer_rt
    local bit_a = render.BUFFER_COLOR0_BIT
    local debug_b = gbuffer_rt
    local bit_b = render.BUFFER_DEPTH_BIT

    if mode == 1 or mode == 5 then
        debug_a, bit_a = gbuffer_rt, render.BUFFER_COLOR0_BIT
    elseif mode == 2 or mode == 4 then
        debug_a, bit_a = gbuffer_rt, render.BUFFER_COLOR1_BIT
    elseif mode == 3 then
        debug_a, bit_a = gbuffer_rt, render.BUFFER_COLOR2_BIT
    elseif mode == 6 then
        debug_a, bit_a = gbuffer_rt, render.BUFFER_DEPTH_BIT
    elseif mode == 7 then
        debug_a, bit_a = pool:get_rt("hiz_2"), render.BUFFER_COLOR0_BIT
    elseif mode == 8 then
        debug_a, bit_a = pool:get_rt("shadow_denoised"), render.BUFFER_COLOR0_BIT
    elseif mode == 9 then
        debug_a, bit_a = pool:get_rt("diffuse_denoised"), render.BUFFER_COLOR0_BIT
    elseif mode == 10 then
        debug_a, bit_a = pool:get_rt("specular_denoised"), render.BUFFER_COLOR0_BIT
    elseif mode == 11 then
        debug_a, bit_a = pool:get_rt("svgf_moments"), render.BUFFER_COLOR2_BIT
    elseif mode == 15 and ctx.debug_chain_rt and pool:get_rt(ctx.debug_chain_rt) then
        debug_a, bit_a = pool:get_rt(ctx.debug_chain_rt), render.BUFFER_COLOR0_BIT
    end

    return debug_a, bit_a, debug_b, bit_b
end

function M.execute(self, pool, ctx)
    local mode = ctx.debug_mode or 0

    -- Run the built-in "postfx" Filter Chain over lit before blitting to DEFAULT_RT (empty by default)
    if mode == 0 and ctx.graph then
        ctx.graph:run_chain("postfx", "lit", pool, ctx)
    end

    local w, h = ctx.width, ctx.height
    render.set_render_target(render.RENDER_TARGET_DEFAULT)
    render.set_viewport(0, 0, w, h)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())
    render.disable_state(render.STATE_DEPTH_TEST)
    render.disable_state(render.STATE_CULL_FACE)
    render.disable_state(render.STATE_BLEND)
    render.set_depth_mask(false)

    local lit_rt = pool:get_rt("lit")
    if mode == 0 and (self.material == nil or self.material == "debug_visualize") then
        -- Fast zero-overhead direct blit when no debug view is active
        render.enable_texture(0, lit_rt, render.BUFFER_COLOR0_BIT)
        render.enable_material("blit")
        ctx.v4_blit_params.x = 1.0
        ctx.blit_constants.u_blit_params = ctx.v4_blit_params
        ctx:draw_fullscreen(ctx.blit_constants)
        render.disable_material()
        render.disable_texture(0)
    else
        local debug_a, bit_a, debug_b, bit_b = bind_debug_targets(mode, pool, ctx)
        ctx:apply_camera_to_constants(ctx.pass_constants)
        environment.apply_sdf_to_constants(ctx.pass_constants, ctx.v4_camera_pos)

        ctx.v4_debug_params.x = mode
        ctx.v4_debug_params.y = ctx.debug_cascade or 0
        ctx.v4_debug_params.z = environment.get_exposure()
        ctx.v4_debug_params.w = 2.2
        ctx.pass_constants.u_debug_params = ctx.v4_debug_params

        render.enable_texture(0, lit_rt, render.BUFFER_COLOR0_BIT)
        render.enable_texture(1, debug_a, bit_a)
        render.enable_texture(2, debug_b, bit_b)
        render.enable_texture(3, pool:get_rt("sdf_baked"), render.BUFFER_COLOR0_BIT)
        render.enable_texture(4, pool:get_rt("sdf_dynamic"), render.BUFFER_COLOR0_BIT)
        render.enable_texture(5, pool:get_rt("light_probes"), render.BUFFER_COLOR0_BIT)
        render.enable_texture(6, pool:get_rt("voxel_rad"), render.BUFFER_COLOR0_BIT)

        render.enable_material(self.material or "debug_visualize")
        ctx:draw_fullscreen(ctx.pass_constants)
        render.disable_material()
        for u = 0, 6 do
            render.disable_texture(u)
        end
    end

    -- Pass 6: Crisp 2D UI & Text onto DEFAULT_RT
    local gui_proj = vmath.matrix4_orthographic(0, w, 0, h, -1, 1)
    render.set_view(ctx:get_identity())
    render.set_projection(gui_proj)
    render.enable_state(render.STATE_BLEND)
    render.set_blend_func(render.BLEND_SRC_ALPHA, render.BLEND_ONE_MINUS_SRC_ALPHA)
    render.draw(ctx.predicates.gui)
    render.draw(ctx.predicates.text)
    render.disable_state(render.STATE_BLEND)
end

return M
