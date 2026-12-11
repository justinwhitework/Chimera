--- Example Composite Effect: Exposure, ACES Filmic / Reinhard / AgX tone mapping, vignette & gamma.
-- Usable directly (`chimera.add_to_chain("postfx", require("chimera.examples.effects.fx_tonemap"))`)
-- or instantiated via `fx_tonemap.new({ exposure = 1.0, curve = "aces" })`.
-- @module chimera.examples.effects.fx_tonemap

local gfx = require("chimera.core.gfx")
local CURVE_IDS = {
    aces = 0.0,
    reinhard = 1.0,
    agx = 2.0,
}

local M = {
    name = "fx_tonemap",
    enabled = true,
    params = {
        exposure = 1.0,
        curve = "aces",
        vignette = 0.25,
        gamma = 2.2,
    },
    v4_tonemap = vmath.vector4(1.0, 0.0, 0.25, 2.2),
}

local function resolve_curve(curve)
    if type(curve) == "number" then
        return curve
    end
    return CURVE_IDS[string.lower(tostring(curve or "aces"))] or 0.0
end

local function run_tonemap(self, input_rt, output_rt, pool, ctx)
    local p = self.params or M.params
    local ow, oh = pool:get_size(output_rt)

    render.set_render_target(output_rt)
    render.set_viewport(0, 0, ow, oh)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())
    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)

    render.enable_texture(0, input_rt, gfx.BUFFER_COLOR0_BIT)
    render.enable_material("fx_tonemap")
    self.v4_tonemap.x = p.exposure or 1.0
    self.v4_tonemap.y = resolve_curve(p.curve)
    self.v4_tonemap.z = p.vignette or 0.25
    self.v4_tonemap.w = p.gamma or 2.2
    ctx.effect_constants.u_tonemap_params = self.v4_tonemap
    ctx:draw_fullscreen(ctx.effect_constants)
    render.disable_material()
    render.disable_texture(0)
end

function M.execute(self, input_rt, output_rt, pool, ctx)
    run_tonemap(self, input_rt, output_rt, pool, ctx)
end

function M.configure(opts)
    if not opts then return end
    for k, v in pairs(opts) do
        M.params[k] = v
    end
end

function M.new(opts)
    local inst = {
        name = (opts and opts.name) or "fx_tonemap",
        enabled = true,
        params = {
            exposure = (opts and opts.exposure) or 1.0,
            curve = (opts and opts.curve) or "aces",
            vignette = (opts and opts.vignette) or 0.25,
            gamma = (opts and opts.gamma) or 2.2,
        },
        v4_tonemap = vmath.vector4(1.0, 0.0, 0.25, 2.2),
    }
    function inst:execute(input_rt, output_rt, pool, ctx)
        run_tonemap(self, input_rt, output_rt, pool, ctx)
    end
    return inst
end

return M
