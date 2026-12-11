--- Pass 2A: 4-Level Hierarchical Min/Max Depth Pyramid (1/2 .. 1/16).
-- @module chimera.passes.pass_hiz

local gfx = require("chimera.core.gfx")
local M = {
    name = "hiz",
    writes = "hiz_4",
    material = "hiz_downsample",
    enabled = true,
}

function M.execute(self, pool, ctx)
    local gbuffer_rt = pool:get_rt("gbuffer")
    local src_w, src_h = pool:get_size("gbuffer")

    render.disable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.disable_state(gfx.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    local mat = self.material or "hiz_downsample"
    for i = 1, 4 do
        local name = "hiz_" .. i
        local dst_rt = pool:get_rt(name)
        local mw, mh = pool:get_size(name)

        render.set_render_target(dst_rt)
        render.set_viewport(0, 0, mw, mh)

        ctx.v4_hiz_texel.x = 1.0 / math.max(src_w, 1)
        ctx.v4_hiz_texel.y = 1.0 / math.max(src_h, 1)
        ctx.v4_hiz_texel.z = (i == 1) and 0.0 or 1.0
        ctx.v4_hiz_texel.w = 0.0
        ctx.pass_constants.u_hiz_params = ctx.v4_hiz_texel

        if i == 1 then
            render.enable_texture(0, gbuffer_rt, gfx.BUFFER_DEPTH_BIT)
        else
            render.enable_texture(0, pool:get_rt("hiz_" .. (i - 1)), gfx.BUFFER_COLOR0_BIT)
        end

        render.enable_material(mat)
        ctx:draw_fullscreen(ctx.pass_constants)
        render.disable_material()
        render.disable_texture(0)

        src_w, src_h = mw, mh
    end
end

return M
