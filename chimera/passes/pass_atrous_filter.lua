--- Reusable 3x3 depth+normal edge-aware A-Trous spatial filter backing the default "denoise" Filter Chain.
-- Zero temporal history required; usable on any custom pass via `filters = { "denoise" }`.
-- @module chimera.passes.pass_atrous_filter

local gfx = require("chimera.core.gfx")
local M = {
    name = "atrous_filter",
    material = "atrous_filter",
    enabled = true,
    params = {
        phi_color = 0.28,
        depth_sigma = 0.35,
        normal_power = 24.0,
        steps = { 1.0, 2.0 },
    },
}

local function run_filter_step(mat, src_rt, dst_rt, w, h, step_sz, params, gbuffer_rt, ctx)
    ctx.v4_filter_params.x = params.phi_color or 0.28
    ctx.v4_filter_params.y = params.depth_sigma or 0.35
    ctx.v4_filter_params.z = params.normal_power or 24.0
    ctx.v4_filter_params.w = step_sz
    ctx.filter_constants.u_filter_params = ctx.v4_filter_params

    ctx.v4_filter_texel.x = 1.0 / math.max(w, 1)
    ctx.v4_filter_texel.y = 1.0 / math.max(h, 1)
    ctx.v4_filter_texel.z = 0.0
    ctx.v4_filter_texel.w = 0.0
    ctx.filter_constants.u_filter_texel = ctx.v4_filter_texel

    render.set_render_target(dst_rt)
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, src_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR1_BIT)
    render.enable_texture(2, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)
    render.enable_material(mat)
    ctx:draw_fullscreen(ctx.filter_constants)
    render.disable_material()
    render.disable_texture(2)
    render.disable_texture(1)
    render.disable_texture(0)
end

function M.execute(self, input_rt, output_rt, pool, ctx)
    local p = self.params or M.params
    local steps = p.steps or { 1.0, 2.0 }
    local gbuffer_rt = pool:get_rt("gbuffer")
    local w, h = pool:get_size(output_rt)
    local mat = self.material or "atrous_filter"

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())
    ctx:apply_camera_to_constants(ctx.filter_constants)

    if #steps <= 1 then
        run_filter_step(mat, input_rt, output_rt, w, h, steps[1] or 1.0, p, gbuffer_rt, ctx)
        return
    end

    local handle = pool.rt_to_handle[output_rt]
    local scale = (handle and handle.scale) or "FULL"
    local scratch_rt, _, _, scratch_name = pool:checkout_scratch(scale)

    local curr_in = input_rt
    -- Choose first destination so that the final iteration lands on output_rt
    local curr_out = ((#steps % 2) == 1) and output_rt or scratch_rt

    for _, step_sz in ipairs(steps) do
        run_filter_step(mat, curr_in, curr_out, w, h, step_sz, p, gbuffer_rt, ctx)
        curr_in = curr_out
        curr_out = (curr_out == output_rt) and scratch_rt or output_rt
    end

    pool:release_scratch(scratch_name)
end

function M.new(opts)
    local inst = {
        name = (opts and opts.name) or "atrous_filter",
        material = (opts and opts.material) or "atrous_filter",
        enabled = true,
        params = {
            phi_color = (opts and opts.phi_color) or 0.28,
            depth_sigma = (opts and opts.depth_sigma) or 0.35,
            normal_power = (opts and opts.normal_power) or 24.0,
            steps = (opts and opts.steps) or { 1.0, 2.0 },
        },
    }
    inst.execute = M.execute
    return inst
end

return M
