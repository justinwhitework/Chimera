--- Directional sun, dynamic point (max 16), spot (max 8), and area box (max 4) light registry with zero-GC packing.
-- @module chimera.core.lights

local M = {}

M.MAX_POINT_LIGHTS = 16
M.MAX_SPOT_LIGHTS = 8
M.MAX_AREA_LIGHTS = 4

local DEFAULT_SUN = {
    dir = vmath.normalize(vmath.vector3(-0.55, -0.62, -0.56)),
    r = 1.0,
    g = 0.84,
    b = 0.64,
    intensity = 3.2,
    cone_angle = 0.035,
}

local sun = {
    dir = vmath.vector3(DEFAULT_SUN.dir),
    r = DEFAULT_SUN.r,
    g = DEFAULT_SUN.g,
    b = DEFAULT_SUN.b,
    intensity = DEFAULT_SUN.intensity,
    cone_angle = DEFAULT_SUN.cone_angle,
}

local point_lights = {}
local spot_lights = {}
local area_lights = {}

-- Pre-allocated uniform scratch buffers (zero GC churn)
local u_sun_dir = vmath.vector4(-0.55, -0.62, -0.56, 0.035)
local u_sun_color = vmath.vector4(1.0, 0.84, 0.64, 3.2)

local point_pos_buf = {}
local point_color_buf = {}
for i = 1, M.MAX_POINT_LIGHTS do
    point_pos_buf[i] = vmath.vector4(0, 0, 0, 0)
    point_color_buf[i] = vmath.vector4(0, 0, 0, 0)
end

local spot_pos_buf = {}
local spot_dir_buf = {}
local spot_color_buf = {}
local spot_params_buf = {}
for i = 1, M.MAX_SPOT_LIGHTS do
    spot_pos_buf[i] = vmath.vector4(0, 0, 0, 0)
    spot_dir_buf[i] = vmath.vector4(0, -1, 0, 0.8)
    spot_color_buf[i] = vmath.vector4(0, 0, 0, 0)
    spot_params_buf[i] = vmath.vector4(0.9, 0, 0, 0)
end

local area_pos_buf = {}
local area_ext_buf = {}
local area_color_buf = {}
for i = 1, M.MAX_AREA_LIGHTS do
    area_pos_buf[i] = vmath.vector4(0, 0, 0, 0)
    area_ext_buf[i] = vmath.vector4(0, 0, 0, 0)
    area_color_buf[i] = vmath.vector4(0, 0, 0, 0)
end

local function normalize_dir(v, fallback_y)
    local x = (v and v.x) or 0.0
    local y = (v and v.y) or (fallback_y or -1.0)
    local z = (v and v.z) or 0.0
    local len_sq = x * x + y * y + z * z
    if len_sq > 1e-6 then
        local inv = 1.0 / math.sqrt(len_sq)
        return vmath.vector3(x * inv, y * inv, z * inv)
    end
    return vmath.vector3(0, -1, 0)
end

--- Sets the directional sun light using either an options table or positional arguments.
function M.set_directional(dir_or_opts, r, g, b, intensity, cone_angle)
    if type(dir_or_opts) == "table" and not dir_or_opts.x then
        local opts = dir_or_opts
        if opts.dir then
            sun.dir = normalize_dir(opts.dir, -1.0)
        end
        if opts.color then
            sun.r = opts.color.x or opts.color.r or opts.color[1] or sun.r
            sun.g = opts.color.y or opts.color.g or opts.color[2] or sun.g
            sun.b = opts.color.z or opts.color.b or opts.color[3] or sun.b
        else
            if opts.r ~= nil then sun.r = opts.r end
            if opts.g ~= nil then sun.g = opts.g end
            if opts.b ~= nil then sun.b = opts.b end
        end
        if opts.intensity ~= nil then sun.intensity = opts.intensity end
        if opts.cone_angle ~= nil then sun.cone_angle = opts.cone_angle end
        return
    end

    if dir_or_opts then
        sun.dir = normalize_dir(dir_or_opts, -1.0)
    end
    sun.r = r or 1.0
    sun.g = g or 1.0
    sun.b = b or 1.0
    sun.intensity = intensity or 1.0
    if cone_angle ~= nil then
        sun.cone_angle = cone_angle
    end
end

M.set_sun = M.set_directional

--- Adds a dynamic point light (up to 16). Returns numeric ID or nil.
function M.add_point(pos_or_opts, radius, r, g, b, intensity)
    local opts = (type(pos_or_opts) == "table" and not pos_or_opts.x) and pos_or_opts or nil
    local p = opts and opts.pos or pos_or_opts
    local col = opts and opts.color or nil
    for i = 1, M.MAX_POINT_LIGHTS do
        if point_lights[i] == nil then
            point_lights[i] = {
                x = (p and p.x) or 0.0,
                y = (p and p.y) or 0.0,
                z = (p and p.z) or 0.0,
                radius = (opts and opts.radius) or radius or 6.0,
                r = (col and (col.x or col.r or col[1])) or (opts and opts.r) or r or 1.0,
                g = (col and (col.y or col.g or col[2])) or (opts and opts.g) or g or 1.0,
                b = (col and (col.z or col.b or col[3])) or (opts and opts.b) or b or 1.0,
                intensity = (opts and opts.intensity) or intensity or 1.0,
            }
            return i
        end
    end
    return nil
end

function M.update_point(id, pos_or_opts, radius, r, g, b, intensity)
    local l = id and point_lights[id]
    if not l then return false end
    if type(pos_or_opts) == "table" and not pos_or_opts.x then
        local opts = pos_or_opts
        if opts.pos then
            l.x = opts.pos.x or l.x
            l.y = opts.pos.y or l.y
            l.z = opts.pos.z or l.z
        end
        if opts.radius ~= nil then l.radius = opts.radius end
        if opts.color then
            l.r = opts.color.x or opts.color.r or opts.color[1] or l.r
            l.g = opts.color.y or opts.color.g or opts.color[2] or l.g
            l.b = opts.color.z or opts.color.b or opts.color[3] or l.b
        else
            if opts.r ~= nil then l.r = opts.r end
            if opts.g ~= nil then l.g = opts.g end
            if opts.b ~= nil then l.b = opts.b end
        end
        if opts.intensity ~= nil then l.intensity = opts.intensity end
        return true
    end
    if pos_or_opts then
        l.x = pos_or_opts.x or l.x
        l.y = pos_or_opts.y or l.y
        l.z = pos_or_opts.z or l.z
    end
    if radius ~= nil then l.radius = radius end
    if r ~= nil then l.r = r end
    if g ~= nil then l.g = g end
    if b ~= nil then l.b = b end
    if intensity ~= nil then l.intensity = intensity end
    return true
end

function M.remove_point(id)
    if id then point_lights[id] = nil end
end

--- Adds a dynamic spot light (up to 8). Returns numeric ID or nil.
function M.add_spot(opts)
    opts = opts or {}
    local p = opts.pos or {}
    local d = normalize_dir(opts.dir, -1.0)
    local col = opts.color
    local inner = opts.inner_angle or (opts.inner_deg and math.rad(opts.inner_deg)) or 0.35
    local outer = math.max(opts.outer_angle or (opts.outer_deg and math.rad(opts.outer_deg)) or 0.55, inner + 0.02)
    for i = 1, M.MAX_SPOT_LIGHTS do
        if spot_lights[i] == nil then
            spot_lights[i] = {
                x = p.x or 0.0,
                y = p.y or 0.0,
                z = p.z or 0.0,
                dx = d.x,
                dy = d.y,
                dz = d.z,
                radius = opts.radius or 10.0,
                cos_inner = math.cos(inner),
                cos_outer = math.cos(outer),
                r = (col and (col.x or col.r or col[1])) or opts.r or 1.0,
                g = (col and (col.y or col.g or col[2])) or opts.g or 1.0,
                b = (col and (col.z or col.b or col[3])) or opts.b or 1.0,
                intensity = opts.intensity or 2.0,
            }
            return i
        end
    end
    return nil
end

function M.update_spot(id, opts)
    local l = id and spot_lights[id]
    if not l or not opts then return false end
    if opts.pos then
        l.x = opts.pos.x or l.x
        l.y = opts.pos.y or l.y
        l.z = opts.pos.z or l.z
    end
    if opts.dir then
        local d = normalize_dir(opts.dir, -1.0)
        l.dx, l.dy, l.dz = d.x, d.y, d.z
    end
    if opts.radius ~= nil then l.radius = opts.radius end
    if opts.inner_angle ~= nil then l.cos_inner = math.cos(opts.inner_angle) end
    if opts.inner_deg ~= nil then l.cos_inner = math.cos(math.rad(opts.inner_deg)) end
    if opts.outer_angle ~= nil then l.cos_outer = math.cos(opts.outer_angle) end
    if opts.outer_deg ~= nil then l.cos_outer = math.cos(math.rad(opts.outer_deg)) end
    if opts.color then
        l.r = opts.color.x or opts.color.r or opts.color[1] or l.r
        l.g = opts.color.y or opts.color.g or opts.color[2] or l.g
        l.b = opts.color.z or opts.color.b or opts.color[3] or l.b
    end
    if opts.intensity ~= nil then l.intensity = opts.intensity end
    return true
end

function M.remove_spot(id)
    if id then spot_lights[id] = nil end
end

--- Adds a dynamic Area Box light (up to 4) illuminating a world-space AABB with smooth exterior falloff.
-- opts: { min, max } OR { center, half_extents }, plus { falloff, color, intensity }
function M.add_area_box(opts)
    opts = opts or {}
    local cx, cy, cz = 0.0, 2.0, 0.0
    local hx, hy, hz = 2.0, 1.5, 2.0
    if opts.min and opts.max then
        cx = (opts.min.x + opts.max.x) * 0.5
        cy = (opts.min.y + opts.max.y) * 0.5
        cz = (opts.min.z + opts.max.z) * 0.5
        hx = math.abs(opts.max.x - opts.min.x) * 0.5
        hy = math.abs(opts.max.y - opts.min.y) * 0.5
        hz = math.abs(opts.max.z - opts.min.z) * 0.5
    else
        if opts.center then
            cx = opts.center.x or cx
            cy = opts.center.y or cy
            cz = opts.center.z or cz
        end
        if opts.half_extents then
            hx = opts.half_extents.x or hx
            hy = opts.half_extents.y or hy
            hz = opts.half_extents.z or hz
        end
    end
    local col = opts.color
    for i = 1, M.MAX_AREA_LIGHTS do
        if area_lights[i] == nil then
            area_lights[i] = {
                cx = cx, cy = cy, cz = cz,
                hx = hx, hy = hy, hz = hz,
                falloff = opts.falloff or 1.5,
                r = (col and (col.x or col.r or col[1])) or opts.r or 0.7,
                g = (col and (col.y or col.g or col[2])) or opts.g or 0.85,
                b = (col and (col.z or col.b or col[3])) or opts.b or 1.0,
                intensity = opts.intensity or 1.5,
            }
            return i
        end
    end
    return nil
end

function M.update_area_box(id, opts)
    local l = id and area_lights[id]
    if not l or not opts then return false end
    if opts.min and opts.max then
        l.cx = (opts.min.x + opts.max.x) * 0.5
        l.cy = (opts.min.y + opts.max.y) * 0.5
        l.cz = (opts.min.z + opts.max.z) * 0.5
        l.hx = math.abs(opts.max.x - opts.min.x) * 0.5
        l.hy = math.abs(opts.max.y - opts.min.y) * 0.5
        l.hz = math.abs(opts.max.z - opts.min.z) * 0.5
    else
        if opts.center then
            l.cx = opts.center.x or l.cx
            l.cy = opts.center.y or l.cy
            l.cz = opts.center.z or l.cz
        end
        if opts.half_extents then
            l.hx = opts.half_extents.x or l.hx
            l.hy = opts.half_extents.y or l.hy
            l.hz = opts.half_extents.z or l.hz
        end
    end
    if opts.falloff ~= nil then l.falloff = opts.falloff end
    if opts.color then
        l.r = opts.color.x or opts.color.r or opts.color[1] or l.r
        l.g = opts.color.y or opts.color.g or opts.color[2] or l.g
        l.b = opts.color.z or opts.color.b or opts.color[3] or l.b
    end
    if opts.intensity ~= nil then l.intensity = opts.intensity end
    return true
end

function M.remove_area_box(id)
    if id then area_lights[id] = nil end
end

function M.clear()
    for i = 1, M.MAX_POINT_LIGHTS do point_lights[i] = nil end
    for i = 1, M.MAX_SPOT_LIGHTS do spot_lights[i] = nil end
    for i = 1, M.MAX_AREA_LIGHTS do area_lights[i] = nil end
end

function M.reset()
    M.clear()
    sun.dir = vmath.vector3(DEFAULT_SUN.dir)
    sun.r = DEFAULT_SUN.r
    sun.g = DEFAULT_SUN.g
    sun.b = DEFAULT_SUN.b
    sun.intensity = DEFAULT_SUN.intensity
    sun.cone_angle = DEFAULT_SUN.cone_angle
end

function M.get_counts()
    local pc, sc, ac = 0, 0, 0
    for i = 1, M.MAX_POINT_LIGHTS do
        if point_lights[i] then pc = pc + 1 end
    end
    for i = 1, M.MAX_SPOT_LIGHTS do
        if spot_lights[i] then sc = sc + 1 end
    end
    for i = 1, M.MAX_AREA_LIGHTS do
        if area_lights[i] then ac = ac + 1 end
    end
    return pc, sc, ac
end

function M.apply_to_constants(cb, env, include_area)
    if env and env.apply_to_lights_cb then
        env.apply_to_lights_cb(cb)
    end

    u_sun_dir.x, u_sun_dir.y, u_sun_dir.z, u_sun_dir.w = sun.dir.x, sun.dir.y, sun.dir.z, sun.cone_angle
    u_sun_color.x, u_sun_color.y, u_sun_color.z, u_sun_color.w = sun.r, sun.g, sun.b, sun.intensity
    cb.u_sun_dir = u_sun_dir
    cb.u_sun_color = u_sun_color

    for i = 1, M.MAX_POINT_LIGHTS do
        local l = point_lights[i]
        local pv = point_pos_buf[i]
        local cv = point_color_buf[i]
        if l then
            pv.x, pv.y, pv.z, pv.w = l.x, l.y, l.z, l.radius
            cv.x, cv.y, cv.z, cv.w = l.r, l.g, l.b, l.intensity
        else
            pv.x, pv.y, pv.z, pv.w = 0, 0, 0, 0
            cv.x, cv.y, cv.z, cv.w = 0, 0, 0, 0
        end
    end
    cb.u_point_pos = point_pos_buf
    cb.u_point_color = point_color_buf

    for i = 1, M.MAX_SPOT_LIGHTS do
        local l = spot_lights[i]
        local pv = spot_pos_buf[i]
        local dv = spot_dir_buf[i]
        local cv = spot_color_buf[i]
        local pm = spot_params_buf[i]
        if l then
            pv.x, pv.y, pv.z, pv.w = l.x, l.y, l.z, l.radius
            dv.x, dv.y, dv.z, dv.w = l.dx, l.dy, l.dz, l.cos_outer
            cv.x, cv.y, cv.z, cv.w = l.r, l.g, l.b, l.intensity
            pm.x, pm.y, pm.z, pm.w = l.cos_inner, 0, 0, 0
        else
            pv.x, pv.y, pv.z, pv.w = 0, 0, 0, 0
            dv.x, dv.y, dv.z, dv.w = 0, -1, 0, 0.8
            cv.x, cv.y, cv.z, cv.w = 0, 0, 0, 0
            pm.x, pm.y, pm.z, pm.w = 0.9, 0, 0, 0
        end
    end
    cb.u_spot_pos = spot_pos_buf
    cb.u_spot_dir = spot_dir_buf
    cb.u_spot_color = spot_color_buf
    cb.u_spot_params = spot_params_buf

    if include_area then
        for i = 1, M.MAX_AREA_LIGHTS do
            local l = area_lights[i]
            local pv = area_pos_buf[i]
            local ev = area_ext_buf[i]
            local cv = area_color_buf[i]
            if l then
                pv.x, pv.y, pv.z, pv.w = l.cx, l.cy, l.cz, 1.0
                ev.x, ev.y, ev.z, ev.w = l.hx, l.hy, l.hz, l.falloff
                cv.x, cv.y, cv.z, cv.w = l.r, l.g, l.b, l.intensity
            else
                pv.x, pv.y, pv.z, pv.w = 0, 0, 0, 0
                ev.x, ev.y, ev.z, ev.w = 0, 0, 0, 0
                cv.x, cv.y, cv.z, cv.w = 0, 0, 0, 0
            end
        end
        cb.u_area_pos = area_pos_buf
        cb.u_area_ext = area_ext_buf
        cb.u_area_color = area_color_buf
    end
end

return M
