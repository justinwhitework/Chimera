--- Pass 1: 4-MRT G-Buffer Geometry + Octahedral Normals + Motion Vectors.
-- @module chimera.passes.pass_gbuffer

local gfx = require("chimera.core.gfx")
local M = {
    name = "gbuffer",
    writes = "gbuffer",
    material = "gbuffer",
    enabled = true,
}

function M.execute(self, pool, ctx)
    local rt = pool:get_rt("gbuffer")
    local w, h = pool:get_size("gbuffer")

    render.set_render_target(rt)
    render.set_viewport(0, 0, w, h)
    render.set_view(ctx.view)
    render.set_projection(ctx.proj)
    render.set_depth_mask(true)
    render.clear({
        [gfx.BUFFER_COLOR_BIT] = ctx.v4_zero,
        [gfx.BUFFER_DEPTH_BIT] = 1,
    })

    render.enable_state(gfx.STATE_DEPTH_TEST)
    render.disable_state(gfx.STATE_BLEND)

    ctx.v4_motion_params.x = 0.0
    ctx.gbuffer_constants.u_vs_prev_view_proj = ctx.prev_view_proj
    ctx.gbuffer_constants.u_vs_prev_world = ctx:get_identity()
    ctx.gbuffer_constants.u_vs_motion_params = ctx.v4_motion_params

    -- Standard opaque back-face culled geometry
    render.enable_state(gfx.STATE_CULL_FACE)
    render.set_cull_face(gfx.FACE_BACK)
    render.draw(ctx.predicates.model, { constants = ctx.gbuffer_constants })

    -- Double-sided opaque geometry (CULL_FACE_NONE)
    render.disable_state(gfx.STATE_CULL_FACE)
    render.draw(ctx.predicates.model_double_sided, { constants = ctx.gbuffer_constants })
end

return M
