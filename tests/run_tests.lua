-- Chimera v2 Automated Test Suite (Lua 5.1 / Defold API Mock)
package.path = "./?.lua;./?/init.lua;" .. package.path

-- ============================================================================
-- Defold Engine API Mock
-- ============================================================================
local mock_state = {
    window_w = 1280,
    window_h = 720,
    render_targets = {},
    bound_textures = {},
    active_material = nil,
    materials_used = {},
    draws = {},
    clears = 0,
    next_rt_id = 1,
}

local function reset_frame_counters()
    mock_state.materials_used = {}
    mock_state.draws = {}
    mock_state.clears = 0
end

function hash(s)
    return "hash:" .. tostring(s)
end

local vec_mt = {}
vec_mt.__index = vec_mt
function vec_mt.__add(a, b)
    return setmetatable({ x = a.x + b.x, y = a.y + b.y, z = a.z + b.z, w = (a.w or 0) + (b.w or 0) }, vec_mt)
end
function vec_mt.__sub(a, b)
    return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z, w = (a.w or 0) - (b.w or 0) }, vec_mt)
end

local mat_mt = {}
mat_mt.__index = mat_mt
function mat_mt.__mul(a, b)
    if getmetatable(b) == vec_mt then
        local x, y, z, w = b.x or 0, b.y or 0, b.z or 0, b.w or 1
        return setmetatable({
            x = a.c0.x * x + a.c1.x * y + a.c2.x * z + a.c3.x * w,
            y = a.c0.y * x + a.c1.y * y + a.c2.y * z + a.c3.y * w,
            z = a.c0.z * x + a.c1.z * y + a.c2.z * z + a.c3.z * w,
            w = a.c0.w * x + a.c1.w * y + a.c2.w * z + a.c3.w * w,
        }, vec_mt)
    end
    local res = {
        c0 = setmetatable({ x = 1, y = 0, z = 0, w = 0 }, vec_mt),
        c1 = setmetatable({ x = 0, y = 1, z = 0, w = 0 }, vec_mt),
        c2 = setmetatable({ x = 0, y = 0, z = 1, w = 0 }, vec_mt),
        c3 = setmetatable({ x = 0, y = 0, z = 0, w = 1 }, vec_mt),
    }
    return setmetatable(res, mat_mt)
end

vmath = {}
function vmath.vector3(x, y, z)
    if type(x) == "table" then
        return setmetatable({ x = x.x or 0, y = x.y or 0, z = x.z or 0 }, vec_mt)
    end
    return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec_mt)
end
function vmath.vector4(x, y, z, w)
    if type(x) == "table" then
        return setmetatable({ x = x.x or 0, y = x.y or 0, z = x.z or 0, w = x.w or 0 }, vec_mt)
    end
    return setmetatable({ x = x or 0, y = y or 0, z = z or 0, w = w or 0 }, vec_mt)
end
function vmath.matrix4()
    return setmetatable({
        c0 = vmath.vector4(1, 0, 0, 0),
        c1 = vmath.vector4(0, 1, 0, 0),
        c2 = vmath.vector4(0, 0, -1.002, -1),
        c3 = vmath.vector4(0, 0, -0.2, 0),
    }, mat_mt)
end
function vmath.matrix4_orthographic()
    return vmath.matrix4()
end
function vmath.inv(m)
    return vmath.matrix4()
end
function vmath.length_sqr(v)
    return v.x * v.x + v.y * v.y + v.z * v.z
end
function vmath.normalize(v)
    local l = math.sqrt(vmath.length_sqr(v))
    if l > 1e-6 then
        return vmath.vector3(v.x / l, v.y / l, v.z / l)
    end
    return vmath.vector3(0, -1, 0)
end

graphics = {
    BUFFER_TYPE_COLOR0_BIT = 1,
    BUFFER_TYPE_COLOR1_BIT = 2,
    BUFFER_TYPE_COLOR2_BIT = 4,
    BUFFER_TYPE_COLOR3_BIT = 8,
    BUFFER_TYPE_DEPTH_BIT = 16,
    TEXTURE_FORMAT_RGBA = "RGBA8",
    TEXTURE_FORMAT_RGBA16F = "RGBA16F",
    TEXTURE_FORMAT_DEPTH = "DEPTH",
    TEXTURE_FILTER_LINEAR = "LINEAR",
    TEXTURE_FILTER_NEAREST = "NEAREST",
    TEXTURE_WRAP_CLAMP_TO_EDGE = "CLAMP",
    STATE_DEPTH_TEST = 1,
    STATE_CULL_FACE = 2,
    STATE_BLEND = 3,
    FACE_TYPE_BACK = "BACK",
    FACE_TYPE_FRONT = "FRONT",
    BLEND_FACTOR_SRC_ALPHA = 1,
    BLEND_FACTOR_ONE_MINUS_SRC_ALPHA = 2,
    BLEND_FACTOR_ONE = 3,
    COMPARE_FUNC_ALWAYS = 1,
    COMPARE_FUNC_LEQUAL = 2,
}

render = {
    TEXTURE_BIT = 1,
    RENDER_TARGET_DEFAULT = { name = "DEFAULT_RT" },
}

function render.get_window_width() return mock_state.window_w end
function render.get_window_height() return mock_state.window_h end
function render.predicate(tags) return { tags = tags } end
function render.constant_buffer() return {} end
function render.render_target(name, params)
    local rt = { id = mock_state.next_rt_id, name = name, params = params }
    mock_state.next_rt_id = mock_state.next_rt_id + 1
    mock_state.render_targets[name] = rt
    return rt
end
function render.set_render_target_size(rt, w, h)
    rt.w = w
    rt.h = h
end
function render.set_render_target(rt) mock_state.current_rt = rt end
function render.set_viewport(x, y, w, h) end
function render.set_view(m) end
function render.set_projection(m) end
function render.set_depth_mask(b) mock_state.depth_mask = b end
function render.set_depth_func(f) mock_state.depth_func = f end
function render.clear(tbl) mock_state.clears = mock_state.clears + 1 end
function render.enable_state(s)
    if s == graphics.STATE_DEPTH_TEST then mock_state.depth_test = true end
end
function render.disable_state(s)
    if s == graphics.STATE_DEPTH_TEST then mock_state.depth_test = false end
end
function render.set_cull_face(f) end
function render.set_blend_func(a, b) end
function render.enable_texture(unit, rt, bit)
    assert(rt ~= nil, "enable_texture called with nil rt on unit " .. tostring(unit))
    mock_state.bound_textures[unit] = rt
end
function render.disable_texture(unit)
    mock_state.bound_textures[unit] = nil
end
function render.enable_material(mat)
    assert(mock_state.active_material == nil, "enable_material called while another material is active: " .. tostring(mock_state.active_material))
    mock_state.active_material = mat
    mock_state.materials_used[mat] = (mock_state.materials_used[mat] or 0) + 1
end
function render.disable_material()
    assert(mock_state.active_material ~= nil, "disable_material called with no active material")
    mock_state.active_material = nil
end
function render.draw(pred, opts)
    mock_state.draws[#mock_state.draws + 1] = {
        tags = pred.tags,
        material = mock_state.active_material,
        rt = mock_state.current_rt and mock_state.current_rt.name or "nil",
        constants = opts and opts.constants,
        depth_test = mock_state.depth_test,
        depth_func = mock_state.depth_func,
        depth_mask = mock_state.depth_mask,
    }
end

camera = nil

-- ============================================================================
-- Load & Test Chimera
-- ============================================================================
local function assert_eq(a, b, msg)
    if a ~= b then
        error(string.format("%s (expected %s, got %s)", msg or "Assertion failed", tostring(b), tostring(a)), 2)
    end
end

local function assert_true(v, msg)
    if not v then
        error(msg or "Expected true", 2)
    end
end

local function count_bound_textures()
    local c = 0
    for _ in pairs(mock_state.bound_textures) do c = c + 1 end
    return c
end

local chimera = require("chimera.chimera")
local fx_aa = require("chimera.examples.effects.fx_aa")
local fx_bloom = require("chimera.examples.effects.fx_bloom")
local fx_tonemap = require("chimera.examples.effects.fx_tonemap")
local environment = require("chimera.core.environment")

-- Load chimera.render_script into an isolated env so init/update/on_message are callable
local rs_env = setmetatable({}, { __index = _G })
local chunk, load_err = loadfile("chimera/chimera.render_script")
assert(chunk, "Failed to load chimera.render_script: " .. tostring(load_err))
setfenv(chunk, rs_env)
chunk()

local rs_self = {}
rs_env.init(rs_self)

print("[Test 1] Default H1 'balanced' profile & empty 'postfx' chain...")
local pname, pmanifest = chimera.get_profile()
assert_eq(pname, "balanced", "Default profile")
assert_eq(#chimera.get_chain("postfx"), 0, "postfx chain empty by default")
assert_eq(#chimera.get_chain("denoise"), 1, "denoise chain initialized with 1 effect")

reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_eq(count_bound_textures(), 0, "No leaked bound textures after balanced frame")
assert_eq(mock_state.active_material, nil, "No active material left bound")
assert_true(mock_state.materials_used["reflections"] == 1, "balanced runs H1 selective reflections")
assert_true(mock_state.materials_used["sdf_dynamic"] == 1, "balanced runs H1 dynamic depth-SDF merge")
assert_true(mock_state.materials_used["light_probes"] == 1, "balanced runs lightfield on warmup rebuild")
assert_true(mock_state.materials_used["radiance_inject"] == 1, "balanced runs radiance inject on warmup rebuild")
assert_true(mock_state.materials_used["hiz_downsample"] == nil, "balanced skips Hi-Z by default (H1)")
assert_true(mock_state.materials_used["fx_bloom_extract"] == nil, "empty postfx runs zero bloom")

-- Verify pass_composite hardware depth transfer state and pass_transparent LEQUAL state
local composite_draw, fwd_trans_draw
for _, d in ipairs(mock_state.draws) do
    if d.material == "deferred_composite" then
        composite_draw = d
    elseif d.tags and d.tags[1] == "transparent_forward" then
        fwd_trans_draw = d
    end
end
assert_true(composite_draw ~= nil, "deferred_composite draw recorded")
assert_eq(composite_draw.depth_test, true, "pass_composite enables depth test for gl_FragDepth write")
assert_eq(composite_draw.depth_func, graphics.COMPARE_FUNC_ALWAYS, "pass_composite uses COMPARE_FUNC_ALWAYS")
assert_eq(composite_draw.depth_mask, true, "pass_composite writes depth mask")
assert_true(fwd_trans_draw ~= nil, "transparent_forward draw recorded")
assert_eq(fwd_trans_draw.depth_test, true, "transparent_forward depth-tests against transferred lit depth")
assert_eq(fwd_trans_draw.depth_func, graphics.COMPARE_FUNC_LEQUAL, "transparent_forward uses COMPARE_FUNC_LEQUAL")

print("[Test 2] Scalability profiles: fast, quality, ultra...")
assert_true(chimera.set_profile("fast"))
assert_eq(rs_self.pool:get_handle("shadow").scale, "DIV8", "fast shadow scale")
assert_eq(rs_self.pool:get_handle("diffuse").scale, "DIV8", "fast diffuse scale")
assert_eq(environment.is_luminance_enabled(), false, "fast uses Lightfield fallback")
reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_true(mock_state.materials_used["reflections"] == nil, "fast skips SSRT reflections")
assert_true(mock_state.materials_used["sdf_dynamic"] == nil, "fast skips dynamic SDF")
assert_eq(count_bound_textures(), 0, "No leaked bound textures after fast frame")

assert_true(chimera.set_profile("quality"))
assert_eq(rs_self.pool:get_handle("shadow").scale, "QUARTER", "quality shadow scale")
assert_eq(rs_self.pool:get_handle("diffuse").scale, "QUARTER", "quality diffuse scale")
assert_eq(rs_self.pool:get_handle("specular").scale, "HALF", "quality specular scale")
assert_eq(environment.is_luminance_enabled(), true, "quality enables luminance volume")
reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_true(mock_state.materials_used["sdf_dynamic"] == 1, "quality runs dynamic SDF")
assert_eq(count_bound_textures(), 0, "No leaked bound textures after quality frame")

assert_true(chimera.set_profile("ultra"))
assert_eq(rs_self.pool:get_handle("shadow").scale, "HALF", "ultra shadow scale")
assert_eq(rs_self.pool:get_handle("diffuse").scale, "HALF", "ultra diffuse scale")
assert_eq(rs_self.pool:get_handle("specular").scale, "FULL", "ultra specular scale")
reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_eq(count_bound_textures(), 0, "No leaked bound textures after ultra frame")

print("[Test 3] Built-in 'postfx' Filter Chain (fx_aa + fx_bloom + fx_tonemap)...")
chimera.add_to_chain("postfx", fx_aa.new({ denoise_strength = 0.65, fxaa_strength = 0.75 }))
chimera.add_to_chain("postfx", fx_bloom.new({ threshold = 1.1, intensity = 0.65 }))
chimera.add_to_chain("postfx", fx_tonemap.new({ exposure = 1.1, curve = "agx" }))
assert_eq(#chimera.get_chain("postfx"), 3, "postfx has 3 effects")
reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_true(mock_state.materials_used["fx_aa"] == 1, "fx_aa executed")
assert_true(mock_state.materials_used["fx_bloom_extract"] == 1, "fx_bloom executed")
assert_true(mock_state.materials_used["fx_bloom_blur"] == 2, "fx_bloom 2-pass blur executed")
assert_true(mock_state.materials_used["fx_bloom_composite"] == 1, "fx_bloom composite executed")
assert_true(mock_state.materials_used["fx_tonemap"] == 1, "fx_tonemap executed")
assert_eq(count_bound_textures(), 0, "No leaked bound textures after postfx")

print("[Test 4] Custom pass with filters = { 'denoise' }, hot-swap pass & material...")
rs_self.pool:register("vol_rays_rt", { scale = "HALF", format = render.FORMAT_RGBA16F })
local custom_ran = false
chimera.add_pass({
    name = "custom_volumetric_rays",
    after = "transparent",
    writes = "vol_rays_rt",
    filters = { "denoise" },
    execute = function(self, pool, ctx)
        custom_ran = true
    end,
})
chimera.swap_material("composite", "my_custom_composite_mat")
reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_true(custom_ran, "Custom pass executed")
assert_true(mock_state.materials_used["atrous_filter"] == 2, "Reusable 'denoise' Filter Chain ran 2 A-Trous steps")
assert_true(mock_state.materials_used["my_custom_composite_mat"] == 1, "swap_material took effect")
assert_eq(count_bound_textures(), 0, "No leaked bound textures after custom pass + denoise chain")

-- Swap back & clean up custom pass
chimera.swap_material("composite", "deferred_composite")
chimera.remove_pass("custom_volumetric_rays")

print("[Test 5] Configurable Multi-Cascade SDF (1..8) & Lightfield Fallback...")
local ok_zero = pcall(function() chimera.configure_sdf({ cascades = 0 }) end)
assert_eq(ok_zero, false, "Reject 0 cascades")
local ok_nine = pcall(function() chimera.configure_sdf({ cascades = 9 }) end)
assert_eq(ok_nine, false, "Reject 9 cascades")

local levels_8 = {}
for i = 1, 8 do
    levels_8[i] = { res = { 64, 16, 64 }, voxel_size = 0.25 * i, mode = (i == 2) and "dynamic" or "baked" }
end
chimera.configure_sdf({ cascades = 8, levels = levels_8, luminance_enabled = false })
local cb = {}
environment.apply_sdf_to_constants(cb, vmath.vector4(3.0, 0.0, -2.0, 1.0))
assert_eq(cb.u_sdf_meta.x, 8, "8 SDF cascades packed")
assert_eq(cb.u_sdf_meta.y, 0, "Lightfield fallback active when luminance_enabled=false")
assert_eq(cb.u_sdf_meta.w, 1, "Dynamic cascade index is 1 (0-based)")

print("[Test 6] Lights (Incl. Area Box), Environment, Window Resize & Debug Views...")
chimera.set_sun({ dir = vmath.vector3(0, -1, 0), intensity = 3.0 })
local pid = chimera.add_point_light({ pos = vmath.vector3(1, 2, 3), radius = 10, intensity = 5 })
assert_true(pid ~= nil, "Point light added")
local sid = chimera.add_spot_light({ pos = vmath.vector3(0, 4, 0), dir = vmath.vector3(0, -1, 0), radius = 12, intensity = 4 })
assert_true(sid ~= nil, "Spot light added")
local aid = chimera.add_area_box_light({
    pos = vmath.vector3(2, 3, -1),
    half_extents = vmath.vector3(1.5, 0.25, 1.5),
    falloff = 6.0,
    color = vmath.vector3(1.0, 0.85, 0.6),
    intensity = 3.5,
})
assert_true(aid ~= nil, "Area Box light added")
assert_true(chimera.update_area_box_light(aid, { intensity = 4.2 }), "Area Box light updated")
local bw, bh = rs_self.pool:get_size("sdf_baked")
assert_eq(bw, 2048, "sdf_baked default width is 2048")
assert_eq(bh, 1024, "sdf_baked default height is 1024")
chimera.set_baked_sdf({ origin = { -48.0, -4.5, -16.0 }, voxel_size = 0.5 })
chimera.upload_baked_sdf()
reset_frame_counters()
rs_env.update(rs_self, 0.016)
local baked_draw_seen = false
for _, d in ipairs(mock_state.draws) do
    if d.tags and d.tags[1] == "baked_sdf_init" then
        baked_draw_seen = true
    end
end
assert_true(baked_draw_seen, "baked_sdf_init predicate drawn into sdf_baked")
chimera.set_sky({ zenith = vmath.vector3(0.1, 0.2, 0.5) })
chimera.set_exposure(1.25)

rs_env.on_message(rs_self, hash("window_resized"), { width = 1920, height = 1080 })
assert_eq(rs_self.pool.width, 1920, "Pool resized width")
assert_eq(rs_self.pool.height, 1080, "Pool resized height")
local lw, lh = rs_self.pool:get_size("lit")
assert_eq(lw, 1920, "lit resized to 1920")
assert_eq(lh, 1080, "lit resized to 1080")

chimera.set_debug_view(12, 3)
reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_true(mock_state.materials_used["debug_visualize"] == 1, "Debug mode 12 uses debug_visualize")
assert_eq(count_bound_textures(), 0, "No leaked bound textures in debug mode")

local stats = chimera.get_stats()
assert_eq(stats.sdf_cascades, 8, "Stats report 8 SDF cascades")
assert_eq(stats.area_lights, 1, "Stats report 1 Area Box light")
assert_true(stats.pass_count >= 12, "Stats report all main passes")
chimera.remove_area_box_light(aid)
assert_eq(chimera.get_stats().area_lights, 0, "Area Box light removed")

print("[Test 7] Runtime luminance toggle, Slice 3 cadence & hot-swap pass/profile...")
chimera.set_profile("balanced")
assert_eq(environment.is_luminance_enabled(), true, "balanced starts with luminance on (H1)")
chimera.set_luminance_enabled(false)
assert_eq(environment.is_luminance_enabled(), false, "luminance toggled off")
reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_true(mock_state.materials_used["radiance_inject"] == nil, "radiance_inject skipped when luminance toggled off")

chimera.set_luminance_enabled(true)
chimera.notify_camera_cut()
reset_frame_counters()
rs_env.update(rs_self, 0.016)
assert_true(mock_state.materials_used["radiance_inject"] == 1, "radiance_inject runs on camera cut rebuild")

local custom_rt_denoise_ran = false
local orig_denoise = chimera.get_pass("rt_denoise").execute
chimera.swap_pass("rt_denoise", function(self, pool, ctx)
    custom_rt_denoise_ran = true
end)
rs_env.update(rs_self, 0.016)
assert_true(custom_rt_denoise_ran, "swap_pass replaced rt_denoise execute")
chimera.swap_pass("rt_denoise", orig_denoise)

local custom_prof = {
    name = "custom_balanced",
    dynamic_sdf = false,
    luminance_inject = false,
    lightfield = { enabled = true, update_hz = 10, slice_count = 8, shadow_steps = 12 },
    shadows = { enabled = true, scale = "HALF", rays = 2, hiz_steps = 12, sdf_steps = 12, max_dist = 24.0, cone_angle = 0.04 },
    diffuse_gi = { enabled = true, scale = "QUARTER", rays = 2, ao_strength = 0.75, gi_strength = 0.65 },
    reflections = { enabled = true, scale = "FULL", max_roughness = 0.65, mirror_steps = 32, glossy_steps = 24, checkerboard = true },
    denoise_preset = "balanced",
}
chimera.register_profile("custom_balanced", custom_prof)
assert_true(chimera.set_profile("custom_balanced"), "Registered custom profile activated")
assert_eq(rs_self.pool:get_handle("shadow").scale, "HALF", "Custom profile shadow scale applied")

print("ALL CHIMERA LUA TESTS PASSED!")
