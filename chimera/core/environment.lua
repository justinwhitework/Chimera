--- Environment settings (hemisphere sky, ambient, exposure, fog) and configurable 1..8 cascade 3D SDF + H1 1024x1024 asymmetric 4-cascade clipmap.
-- @module chimera.core.environment

local M = {}

M.MAX_SDF_CASCADES = 8

local H1_CASCADE_SIZES = { 0.25, 1.0, 3.0, 8.0 }
local H1_CASCADE_DIMS_XZ = { 192, 96, 64, 64 }

local env_state = {
    ambient = { r = 0.22, g = 0.24, b = 0.30, intensity = 0.22 },
    sky_zenith = { r = 0.14, g = 0.26, b = 0.48 },
    sky_horizon = { r = 0.78, g = 0.56, b = 0.40 },
    sky_ground = { r = 0.08, g = 0.09, b = 0.11 },
    exposure = 1.05,
    fog = { r = 0.46, g = 0.54, b = 0.62, density = 0.0, height_falloff = 0.55, base_height = -2.6, start_dist = 2.0 },
}

local sdf_config = {
    cascades = 4,
    levels = {
        { res = { 192, 16, 192 }, voxel_size = 0.25, mode = "dynamic", resource = nil },
        { res = { 96, 16, 96 },   voxel_size = 1.00, mode = "dynamic", resource = nil },
        { res = { 64, 16, 64 },   voxel_size = 3.00, mode = "dynamic", resource = nil },
        { res = { 64, 16, 64 },   voxel_size = 8.00, mode = "dynamic", resource = nil },
    },
    luminance_enabled = true,
    luminance_res = { 96, 16, 96 },
    luminance_voxel_size = 1.0,
    lightfield_res = { 96, 16, 96 },
    lightfield_voxel_size = 1.0,
    follow_camera = true,
    max_trace_dist = 24.0,
    dirty = true,
}

-- Pre-allocated UBO scratch objects
local u_ambient_color = vmath.vector4(0.22, 0.24, 0.30, 0.22)
local u_sky_zenith = vmath.vector4(0.14, 0.26, 0.48, 1.05)
local u_sky_horizon = vmath.vector4(0.78, 0.56, 0.40, 0.0)
local u_sky_ground = vmath.vector4(0.08, 0.09, 0.11, 0.0)

local u_sdf_meta = vmath.vector4(4, 1, 24.0, 0)
local u_sdf_bounds_min = {}
local u_sdf_bounds_max = {}
local u_sdf_atlas_layout = {}
local u_sdf_atlas_scale = {}
for i = 1, M.MAX_SDF_CASCADES do
    u_sdf_bounds_min[i] = vmath.vector4(-24, -2, -24, 0.25)
    u_sdf_bounds_max[i] = vmath.vector4(24, 2, 24, 16)
    u_sdf_atlas_layout[i] = vmath.vector4(4, 4, 0, 0)
    u_sdf_atlas_scale[i] = vmath.vector4(1, 1, 64, 64)
end
local u_lum_bounds_min = vmath.vector4(-48, -8, -48, 1.0)
local u_lum_bounds_max = vmath.vector4(48, 8, 48, 16)
local u_lum_atlas_layout = vmath.vector4(8, 2, 96, 16)

-- H1 Asymmetric 4-cascade clipmap state (packed into 1024x1024)
local h1_cascade_origins = {}
local h1_prev_cascade_origins = {}
local h1_cascade_shifts = {}
for c = 1, 4 do
    local s = H1_CASCADE_SIZES[c]
    local half_xz = 0.5 * H1_CASCADE_DIMS_XZ[c] * s
    h1_cascade_origins[c] = vmath.vector4(-half_xz, -8.0 * s, -half_xz, s)
    h1_prev_cascade_origins[c] = vmath.vector4(-half_xz, -8.0 * s, -half_xz, s)
    h1_cascade_shifts[c] = vmath.vector4(0, 0, 0, 0)
end
local h1_baked_origin = vmath.vector4(-48.0, -4.5, -16.0, 0.5)
local h1_baked_cfg = {
    width = 2048,
    height = 1024,
    predicate = "baked_sdf_init",
}
local h1_lightfield_origins = h1_prev_cascade_origins
local h1_rad_origins = h1_prev_cascade_origins

local function compute_grid_cols_rows(res_y)
    local cols = math.max(math.ceil(math.sqrt(res_y)), 1)
    local rows = math.max(math.ceil(res_y / cols), 1)
    return cols, rows
end

function M.set_ambient(r_or_opts, g, b, intensity)
    if type(r_or_opts) == "table" then
        local c = r_or_opts.color or r_or_opts
        env_state.ambient.r = c.x or c.r or c[1] or env_state.ambient.r
        env_state.ambient.g = c.y or c.g or c[2] or env_state.ambient.g
        env_state.ambient.b = c.z or c.b or c[3] or env_state.ambient.b
        if r_or_opts.intensity ~= nil then
            env_state.ambient.intensity = r_or_opts.intensity
        end
        return
    end
    env_state.ambient.r = r_or_opts or 0.0
    env_state.ambient.g = g or 0.0
    env_state.ambient.b = b or 0.0
    env_state.ambient.intensity = intensity or 1.0
end

function M.set_sky(opts)
    opts = opts or {}
    if opts.zenith then
        local z = opts.zenith
        env_state.sky_zenith.r = z.x or z.r or z[1] or env_state.sky_zenith.r
        env_state.sky_zenith.g = z.y or z.g or z[2] or env_state.sky_zenith.g
        env_state.sky_zenith.b = z.z or z.b or z[3] or env_state.sky_zenith.b
    end
    if opts.horizon then
        local h = opts.horizon
        env_state.sky_horizon.r = h.x or h.r or h[1] or env_state.sky_horizon.r
        env_state.sky_horizon.g = h.y or h.g or h[2] or env_state.sky_horizon.g
        env_state.sky_horizon.b = h.z or h.b or h[3] or env_state.sky_horizon.b
    end
    if opts.ground then
        local gr = opts.ground
        env_state.sky_ground.r = gr.x or gr.r or gr[1] or env_state.sky_ground.r
        env_state.sky_ground.g = gr.y or gr.g or gr[2] or env_state.sky_ground.g
        env_state.sky_ground.b = gr.z or gr.b or gr[3] or env_state.sky_ground.b
    end
end

function M.set_exposure(exposure)
    env_state.exposure = math.max(exposure or 1.0, 0.001)
end

function M.get_exposure()
    return env_state.exposure
end

function M.set_fog(opts)
    opts = opts or {}
    if opts.color then
        local c = opts.color
        env_state.fog.r = c.x or c.r or c[1] or env_state.fog.r
        env_state.fog.g = c.y or c.g or c[2] or env_state.fog.g
        env_state.fog.b = c.z or c.b or c[3] or env_state.fog.b
    end
    if opts.density ~= nil then env_state.fog.density = opts.density end
    if opts.height_falloff ~= nil then env_state.fog.height_falloff = opts.height_falloff end
    if opts.base_height ~= nil then env_state.fog.base_height = opts.base_height end
    if opts.start_dist ~= nil then env_state.fog.start_dist = opts.start_dist end
end

function M.get_environment()
    return env_state
end

function M.configure_baked_sdf(origin_xyz, voxel_size)
    if origin_xyz then
        h1_baked_origin.x = origin_xyz.x or origin_xyz[1] or h1_baked_origin.x
        h1_baked_origin.y = origin_xyz.y or origin_xyz[2] or h1_baked_origin.y
        h1_baked_origin.z = origin_xyz.z or origin_xyz[3] or h1_baked_origin.z
    end
    if voxel_size then
        h1_baked_origin.w = voxel_size
    end
end

function M.set_baked_sdf(opts)
    opts = opts or {}
    M.configure_baked_sdf(opts.origin, opts.voxel_size)
    if opts.width and opts.width > 0 then
        h1_baked_cfg.width = math.floor(opts.width)
    end
    if opts.height and opts.height > 0 then
        h1_baked_cfg.height = math.floor(opts.height)
    end
    if opts.predicate and opts.predicate ~= "" then
        h1_baked_cfg.predicate = opts.predicate
    end
    return h1_baked_cfg
end

function M.get_baked_sdf_config()
    return h1_baked_cfg
end

function M.get_baked_sdf_atlas_size()
    return h1_baked_cfg.width, h1_baked_cfg.height
end

function M.configure_sdf(cfg)
    assert(type(cfg) == "table", "configure_sdf expects a table")
    local count = cfg.cascades or (cfg.levels and #cfg.levels) or sdf_config.cascades
    assert(count >= 1 and count <= M.MAX_SDF_CASCADES, "SDF cascade count must be between 1 and 8")

    sdf_config.cascades = math.floor(count)
    if cfg.levels then
        sdf_config.levels = {}
        for i = 1, sdf_config.cascades do
            local src = cfg.levels[i] or {}
            local res = src.res or { 64, 16, 64 }
            sdf_config.levels[i] = {
                res = { res[1] or 64, res[2] or 16, res[3] or 64 },
                voxel_size = src.voxel_size or (0.25 * math.pow(2, i - 1)),
                bounds_min = src.bounds_min,
                bounds_max = src.bounds_max,
                mode = src.mode or "baked",
                resource = src.resource,
            }
        end
    end

    if cfg.luminance_enabled ~= nil then
        sdf_config.luminance_enabled = cfg.luminance_enabled == true
    end
    if cfg.luminance_res then
        sdf_config.luminance_res = { cfg.luminance_res[1] or 64, cfg.luminance_res[2] or 16, cfg.luminance_res[3] or 64 }
    end
    if cfg.luminance_voxel_size then
        sdf_config.luminance_voxel_size = cfg.luminance_voxel_size
    end
    if cfg.lightfield_res then
        sdf_config.lightfield_res = { cfg.lightfield_res[1] or 64, cfg.lightfield_res[2] or 16, cfg.lightfield_res[3] or 64 }
    end
    if cfg.lightfield_voxel_size then
        sdf_config.lightfield_voxel_size = cfg.lightfield_voxel_size
    end
    if cfg.follow_camera ~= nil then
        sdf_config.follow_camera = cfg.follow_camera == true
    end
    if cfg.max_trace_dist then
        sdf_config.max_trace_dist = cfg.max_trace_dist
    end
    sdf_config.dirty = true
    return sdf_config
end

function M.get_sdf_config()
    return sdf_config
end

function M.set_luminance_enabled(enabled)
    sdf_config.luminance_enabled = enabled == true
end

function M.is_luminance_enabled()
    return sdf_config.luminance_enabled
end

-- H1 1024x1024 asymmetric 4-cascade atlas dimensions
function M.get_lightfield_atlas_size()
    return 1024, 1024
end

function M.get_luminance_atlas_size()
    return 1024, 1024
end

function M.get_dynamic_sdf_atlas_size()
    return 1024, 1024
end

function M.update_h1_clipmap(cam_pos, frame_index, history_valid, full_rebuild)
    local cx = cam_pos and cam_pos.x or 0.0
    local cy = cam_pos and cam_pos.y or 0.0
    local cz = cam_pos and cam_pos.z or 0.0
    local slice = frame_index % 4

    if full_rebuild or slice == 0 then
        for c = 1, 4 do
            local s = H1_CASCADE_SIZES[c]
            local half_xz = 0.5 * H1_CASCADE_DIMS_XZ[c] * s
            local hy = 8.0 * s
            local ox = math.floor(cx / s) * s - half_xz
            local oz = math.floor(cz / s) * s - half_xz
            local oy
            if c <= 2 then
                oy = math.floor(cy / s) * s - hy
            elseif c == 3 then
                oy = -12.0
            else
                oy = -32.0
            end

            local p_org = h1_prev_cascade_origins[c]
            local c_org = h1_cascade_origins[c]
            local c_shf = h1_cascade_shifts[c]

            if full_rebuild then
                p_org.x, p_org.y, p_org.z, p_org.w = ox, oy, oz, s
            end
            c_org.x, c_org.y, c_org.z, c_org.w = ox, oy, oz, s

            c_shf.x = math.floor((ox - p_org.x) / s + 0.5)
            c_shf.y = math.floor((oy - p_org.y) / s + 0.5)
            c_shf.z = math.floor((oz - p_org.z) / s + 0.5)
            c_shf.w = history_valid
        end
    end

    local slice3 = full_rebuild or (slice == 3)
    h1_lightfield_origins = slice3 and h1_cascade_origins or h1_prev_cascade_origins
    h1_rad_origins = h1_prev_cascade_origins
end

function M.advance_h1_clipmap(frame_index, full_rebuild)
    if full_rebuild or (frame_index % 4) == 3 then
        for c = 1, 4 do
            local c_org = h1_cascade_origins[c]
            local p_org = h1_prev_cascade_origins[c]
            p_org.x, p_org.y, p_org.z, p_org.w = c_org.x, c_org.y, c_org.z, c_org.w
        end
    end
end

function M.get_h1_origins()
    return h1_cascade_origins, h1_lightfield_origins, h1_rad_origins, h1_cascade_shifts, h1_baked_origin
end

function M.apply_h1_clipmap_to_constants(cb)
    cb.u_h1_cascades = h1_lightfield_origins
    cb.u_h1_rad_origins = h1_rad_origins
    cb.u_h1_shifts = h1_cascade_shifts
    cb.u_baked_origin = h1_baked_origin
end

function M.apply_to_lights_cb(cb)
    local a = env_state.ambient
    u_ambient_color.x, u_ambient_color.y, u_ambient_color.z, u_ambient_color.w = a.r, a.g, a.b, a.intensity
    u_sky_zenith.x, u_sky_zenith.y, u_sky_zenith.z, u_sky_zenith.w = env_state.sky_zenith.r, env_state.sky_zenith.g, env_state.sky_zenith.b, env_state.exposure
    u_sky_horizon.x, u_sky_horizon.y, u_sky_horizon.z, u_sky_horizon.w = env_state.sky_horizon.r, env_state.sky_horizon.g, env_state.sky_horizon.b, 0.0
    u_sky_ground.x, u_sky_ground.y, u_sky_ground.z, u_sky_ground.w = env_state.sky_ground.r, env_state.sky_ground.g, env_state.sky_ground.b, 0.0

    cb.u_ambient_color = u_ambient_color
    cb.u_sky_zenith = u_sky_zenith
    cb.u_sky_horizon = u_sky_horizon
    cb.u_sky_ground = u_sky_ground
end

function M.apply_sdf_to_constants(cb, cam_pos)
    local cx = cam_pos and cam_pos.x or 0.0
    local cz = cam_pos and cam_pos.z or 0.0

    local count = sdf_config.cascades
    local dyn_idx = -1
    local uv_step_y = 1.0 / math.max(count, 1)

    for i = 1, M.MAX_SDF_CASCADES do
        if i <= count then
            local lvl = sdf_config.levels[i] or sdf_config.levels[1]
            local rx, ry, rz = lvl.res[1], lvl.res[2], lvl.res[3]
            local vs = lvl.voxel_size
            local half_x = rx * vs * 0.5
            local half_z = rz * vs * 0.5
            local size_y = ry * vs

            local min_x, min_y, min_z
            local max_x, max_y, max_z
            if lvl.bounds_min and lvl.bounds_max then
                min_x, min_y, min_z = lvl.bounds_min[1], lvl.bounds_min[2], lvl.bounds_min[3]
                max_x, max_y, max_z = lvl.bounds_max[1], lvl.bounds_max[2], lvl.bounds_max[3]
            else
                local snap_x = sdf_config.follow_camera and (math.floor(cx / vs + 0.5) * vs) or 0.0
                local snap_z = sdf_config.follow_camera and (math.floor(cz / vs + 0.5) * vs) or 0.0
                min_x, min_y, min_z = snap_x - half_x, -2.0, snap_z - half_z
                max_x, max_y, max_z = snap_x + half_x, -2.0 + size_y, snap_z + half_z
            end

            if lvl.mode == "dynamic" and dyn_idx == -1 then
                dyn_idx = i - 1
            end

            local cols, rows = compute_grid_cols_rows(ry)
            local bmin = u_sdf_bounds_min[i]
            local bmax = u_sdf_bounds_max[i]
            local lay = u_sdf_atlas_layout[i]
            local scl = u_sdf_atlas_scale[i]

            bmin.x, bmin.y, bmin.z, bmin.w = min_x, min_y, min_z, vs
            bmax.x, bmax.y, bmax.z, bmax.w = max_x, max_y, max_z, ry
            lay.x, lay.y, lay.z, lay.w = cols, rows, 0.0, (i - 1) * uv_step_y
            scl.x, scl.y, scl.z, scl.w = 1.0, uv_step_y, rx, rz
        end
    end

    u_sdf_meta.x = count
    u_sdf_meta.y = sdf_config.luminance_enabled and 1.0 or 0.0
    u_sdf_meta.z = sdf_config.max_trace_dist
    u_sdf_meta.w = dyn_idx

    local lres = sdf_config.luminance_enabled and sdf_config.luminance_res or sdf_config.lightfield_res
    local lvs = sdf_config.luminance_enabled and sdf_config.luminance_voxel_size or sdf_config.lightfield_voxel_size
    local lsnap_x = sdf_config.follow_camera and (math.floor(cx / lvs + 0.5) * lvs) or 0.0
    local lsnap_z = sdf_config.follow_camera and (math.floor(cz / lvs + 0.5) * lvs) or 0.0
    local lhx = lres[1] * lvs * 0.5
    local lhz = lres[3] * lvs * 0.5
    local lcols, lrows = compute_grid_cols_rows(lres[2])

    u_lum_bounds_min.x, u_lum_bounds_min.y, u_lum_bounds_min.z, u_lum_bounds_min.w = lsnap_x - lhx, -2.0, lsnap_z - lhz, lvs
    u_lum_bounds_max.x, u_lum_bounds_max.y, u_lum_bounds_max.z, u_lum_bounds_max.w = lsnap_x + lhx, -2.0 + lres[2] * lvs, lsnap_z + lhz, lres[2]
    u_lum_atlas_layout.x, u_lum_atlas_layout.y, u_lum_atlas_layout.z, u_lum_atlas_layout.w = lcols, lrows, lres[1], lres[3]

    cb.u_sdf_meta = u_sdf_meta
    cb.u_sdf_bounds_min = u_sdf_bounds_min
    cb.u_sdf_bounds_max = u_sdf_bounds_max
    cb.u_sdf_atlas_layout = u_sdf_atlas_layout
    cb.u_sdf_atlas_scale = u_sdf_atlas_scale
    cb.u_lum_bounds_min = u_lum_bounds_min
    cb.u_lum_bounds_max = u_lum_bounds_max
    cb.u_lum_atlas_layout = u_lum_atlas_layout
end

return M
