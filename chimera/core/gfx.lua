--- Defold 1.14+ `graphics.*` / legacy `render.*` constant compatibility shim.
-- Ensures Chimera works seamlessly on Defold 1.9–1.14+ where buffer, format, filter,
-- wrap, state, face, and blend constants moved from `render.*` to `graphics.*`.
-- @module chimera.core.gfx

local g = graphics
local r = render

local M = {
    BUFFER_COLOR0_BIT = (g and g.BUFFER_TYPE_COLOR0_BIT) or (r and (r.BUFFER_COLOR0_BIT or r.BUFFER_COLOR_BIT)),
    BUFFER_COLOR1_BIT = (g and g.BUFFER_TYPE_COLOR1_BIT) or (r and r.BUFFER_COLOR1_BIT),
    BUFFER_COLOR2_BIT = (g and g.BUFFER_TYPE_COLOR2_BIT) or (r and r.BUFFER_COLOR2_BIT),
    BUFFER_COLOR3_BIT = (g and g.BUFFER_TYPE_COLOR3_BIT) or (r and r.BUFFER_COLOR3_BIT),
    BUFFER_DEPTH_BIT = (g and g.BUFFER_TYPE_DEPTH_BIT) or (r and r.BUFFER_DEPTH_BIT),
    BUFFER_COLOR_BIT = (g and g.BUFFER_TYPE_COLOR0_BIT) or (r and (r.BUFFER_COLOR_BIT or r.BUFFER_COLOR0_BIT)),

    FORMAT_RGBA = (g and g.TEXTURE_FORMAT_RGBA) or (r and r.FORMAT_RGBA),
    FORMAT_RGBA16F = (g and g.TEXTURE_FORMAT_RGBA16F) or (r and r.FORMAT_RGBA16F),
    FORMAT_DEPTH = (g and g.TEXTURE_FORMAT_DEPTH) or (r and r.FORMAT_DEPTH),

    FILTER_LINEAR = (g and g.TEXTURE_FILTER_LINEAR) or (r and r.FILTER_LINEAR),
    FILTER_NEAREST = (g and g.TEXTURE_FILTER_NEAREST) or (r and r.FILTER_NEAREST),

    WRAP_CLAMP_TO_EDGE = (g and g.TEXTURE_WRAP_CLAMP_TO_EDGE) or (r and r.WRAP_CLAMP_TO_EDGE),

    STATE_DEPTH_TEST = (g and g.STATE_DEPTH_TEST) or (r and r.STATE_DEPTH_TEST),
    STATE_CULL_FACE = (g and g.STATE_CULL_FACE) or (r and r.STATE_CULL_FACE),
    STATE_BLEND = (g and g.STATE_BLEND) or (r and r.STATE_BLEND),

    FACE_BACK = (g and g.FACE_TYPE_BACK) or (r and r.FACE_BACK),
    FACE_FRONT = (g and g.FACE_TYPE_FRONT) or (r and r.FACE_FRONT),

    BLEND_SRC_ALPHA = (g and g.BLEND_FACTOR_SRC_ALPHA) or (r and r.BLEND_SRC_ALPHA),
    BLEND_ONE_MINUS_SRC_ALPHA = (g and g.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA) or (r and r.BLEND_ONE_MINUS_SRC_ALPHA),
    BLEND_ONE = (g and g.BLEND_FACTOR_ONE) or (r and r.BLEND_ONE),

    COMPARE_FUNC_ALWAYS = (g and g.COMPARE_FUNC_ALWAYS) or (r and r.COMPARE_FUNC_ALWAYS) or 0,
    COMPARE_FUNC_LEQUAL = (g and g.COMPARE_FUNC_LEQUAL) or (r and r.COMPARE_FUNC_LEQUAL) or 1,

    TEXTURE_BIT = (r and r.TEXTURE_BIT) or 0,
}

return M
