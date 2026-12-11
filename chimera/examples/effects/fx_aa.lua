--- Example Composite Effect: Depth-aware HDR firefly suppression + lightweight FXAA (Pass 5.0).
-- Usable directly (`chimera.add_to_chain("postfx", require("chimera.examples.effects.fx_aa"))`)
-- or instantiated via `fx_aa.new({ denoise_strength = 0.65, fxaa_strength = 0.75 })`.
-- @module chimera.examples.effects.fx_aa

local gfx = require("chimera.core.gfx")

local M = {
    name = "fx_aa",
    enabled = true,
    params = {
        denoise_strength = 0.65,
        fxaa_strength = 0.75,
    },
    v4_aa = vmath.vector4(1.0 / 960.0, 1.0 / 640.0, 0.65, 0.75),
}

local function run_aa(self, input_rt, output_rt, pool, ctx)
    local p = self.params or M.params
    local ow, oh = pool:get_size(output_rt)
    local gbuffer_rt = pool:get_rt("gbuffer")

    render.set_render_target(output_rt)
    render.set_viewport(0, 0, ow, oh)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())
    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)

    render.enable_texture(0, input_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_texture(1, gbuffer_rt, gfx.BUFFER_COLOR3_BIT)
    render.enable_material("fx_aa")
    self.v4_aa.x = 1.0 / math.max(ow, 1)
    self.v4_aa.y = 1.0 / math.max(oh, 1)
    self.v4_aa.z = p.denoise_strength or 0.65
    self.v4_aa.w = p.fxaa_strength or 0.75
    ctx.effect_constants.u_aa_params = self.v4_aa
    ctx:draw_fullscreen(ctx.effect_constants)
    render.disable_material()
    render.disable_texture(1)
    render.disable_texture(0)
end

function M.execute(self, input_rt, output_rt, pool, ctx)
    run_aa(self, input_rt, output_rt, pool, ctx)
end

function M.configure(opts)
    if not opts then return end
    for k, v in pairs(opts) do
        M.params[k] = v
    end
end

function M.new(opts)
    local inst = {
        name = (opts and opts.name) or "fx_aa",
        enabled = true,
        params = {
            denoise_strength = (opts and opts.denoise_strength) or 0.65,
            fxaa_strength = (opts and opts.fxaa_strength) or 0.75,
        },
        v4_aa = vmath.vector4(1.0 / 960.0, 1.0 / 640.0, 0.65, 0.75),
    }
    function inst:execute(input_rt, output_rt, pool, ctx)
        run_aa(self, input_rt, output_rt, pool, ctx)
    end
    return inst
end

return M
