--- Example Composite Effect: Quarter-res Karis soft-knee HDR bloom + 2-pass separable Gaussian blur.
-- Usable directly (`chimera.add_to_chain("postfx", require("chimera.examples.effects.fx_bloom"))`)
-- or instantiated via `fx_bloom.new({ threshold = 1.1, intensity = 0.65 })`.
-- @module chimera.examples.effects.fx_bloom

local gfx = require("chimera.core.gfx")
local M = {
    name = "fx_bloom",
    enabled = true,
    params = {
        threshold = 1.1,
        knee = 0.5,
        intensity = 0.65,
        spread = 1.0,
    },
    v4_extract = vmath.vector4(1.1, 0.5, 0, 0),
    v4_blur = vmath.vector4(0, 0, 1.0, 0),
    v4_comp = vmath.vector4(0.65, 0, 0, 0),
}

local function run_bloom(self, input_rt, output_rt, pool, ctx)
    local p = self.params or M.params
    local bloom_a = pool:get_rt("bloom_a")
    local bloom_b = pool:get_rt("bloom_b")
    local bw, bh = pool:get_size("bloom_a")
    local ow, oh = pool:get_size(output_rt)
    local iw, ih = pool:get_size(input_rt)

    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())
    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)

    -- 1. Quarter-res Karis soft-knee extraction -> bloom_a
    render.set_render_target(bloom_a)
    render.set_viewport(0, 0, bw, bh)
    render.enable_texture(0, input_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_material("fx_bloom_extract")
    self.v4_extract.x = p.threshold or 1.1
    self.v4_extract.y = p.knee or 0.5
    self.v4_extract.z = 1.0 / math.max(iw, 1)
    self.v4_extract.w = 1.0 / math.max(ih, 1)
    ctx.effect_constants.u_bloom_params = self.v4_extract
    ctx:draw_fullscreen(ctx.effect_constants)
    render.disable_material()
    render.disable_texture(0)

    -- 2. Horizontal Gaussian blur: bloom_a -> bloom_b
    render.set_render_target(bloom_b)
    render.set_viewport(0, 0, bw, bh)
    render.enable_texture(0, bloom_a, gfx.BUFFER_COLOR0_BIT)
    render.enable_material("fx_bloom_blur")
    self.v4_blur.x = 1.0 / math.max(bw, 1)
    self.v4_blur.y = 0.0
    self.v4_blur.z = p.spread or 1.0
    self.v4_blur.w = 0.0
    ctx.effect_constants.u_blur_dir = self.v4_blur
    ctx:draw_fullscreen(ctx.effect_constants)
    render.disable_material()
    render.disable_texture(0)

    -- 3. Vertical Gaussian blur: bloom_b -> bloom_a
    render.set_render_target(bloom_a)
    render.set_viewport(0, 0, bw, bh)
    render.enable_texture(0, bloom_b, gfx.BUFFER_COLOR0_BIT)
    render.enable_material("fx_bloom_blur")
    self.v4_blur.x = 0.0
    self.v4_blur.y = 1.0 / math.max(bh, 1)
    self.v4_blur.z = p.spread or 1.0
    self.v4_blur.w = 0.0
    ctx.effect_constants.u_blur_dir = self.v4_blur
    ctx:draw_fullscreen(ctx.effect_constants)
    render.disable_material()
    render.disable_texture(0)

    -- 4. Additive HDR composite: input_rt + bloom_a * intensity -> output_rt
    render.set_render_target(output_rt)
    render.set_viewport(0, 0, ow, oh)
    render.enable_texture(0, input_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, bloom_a, gfx.BUFFER_COLOR0_BIT)
    render.enable_material("fx_bloom_composite")
    self.v4_comp.x = p.intensity or 0.65
    self.v4_comp.y, self.v4_comp.z, self.v4_comp.w = 0.0, 0.0, 0.0
    ctx.effect_constants.u_bloom_comp = self.v4_comp
    ctx:draw_fullscreen(ctx.effect_constants)
    render.disable_material()
    render.disable_texture(1)
    render.disable_texture(0)
end

function M.execute(self, input_rt, output_rt, pool, ctx)
    run_bloom(self, input_rt, output_rt, pool, ctx)
end

function M.configure(opts)
    if not opts then return end
    for k, v in pairs(opts) do
        M.params[k] = v
    end
end

function M.new(opts)
    local inst = {
        name = (opts and opts.name) or "fx_bloom",
        enabled = true,
        params = {
            threshold = (opts and opts.threshold) or 1.1,
            knee = (opts and opts.knee) or 0.5,
            intensity = (opts and opts.intensity) or 0.65,
            spread = (opts and opts.spread) or 1.0,
        },
        v4_extract = vmath.vector4(1.1, 0.5, 0, 0),
        v4_blur = vmath.vector4(0, 0, 1.0, 0),
        v4_comp = vmath.vector4(0.65, 0, 0, 0),
    }
    function inst:execute(input_rt, output_rt, pool, ctx)
        run_bloom(self, input_rt, output_rt, pool, ctx)
    end
    return inst
end

return M
