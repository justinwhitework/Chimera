--- Chimera v2 Public API Facade.
-- @module chimera.chimera

local profiles = require("chimera.core.profiles")
local lights = require("chimera.core.lights")
local environment = require("chimera.core.environment")
local denoise_profiles = require("chimera.core.denoise_profiles")

local ok_dbg, debug_hook = pcall(require, "chimera.debug.debug_hook")

local M = {
    VERSION = "2.1.0",
}

local runtime = {
    pool = nil,
    graph = nil,
    ctx = nil,
    active_profile = "balanced",
    pending_ops = {},
}

local function apply_profile_to_runtime(name, manifest)
    if manifest.denoise_preset then
        denoise_profiles.select(manifest.denoise_preset)
    else
        denoise_profiles.select(name)
    end
    environment.set_luminance_enabled(manifest.luminance_inject == true)

    if runtime.ctx then
        runtime.ctx.profile_name = name
        runtime.ctx.profile = manifest
    end
    if runtime.pool then
        local sh_scale = (manifest.shadows and manifest.shadows.scale) or "QUARTER"
        local gi_scale = (manifest.diffuse_gi and manifest.diffuse_gi.scale) or "QUARTER"
        local refl_scale = (manifest.reflections and manifest.reflections.scale) or "HALF"
        runtime.pool:set_scale("shadow_res", sh_scale)
        runtime.pool:set_scale("shadow", sh_scale)
        runtime.pool:set_scale("shadow_denoised", sh_scale)
        runtime.pool:set_scale("diffuse", gi_scale)
        runtime.pool:set_scale("diffuse_denoised", gi_scale)
        runtime.pool:set_scale("svgf_moments", gi_scale)
        runtime.pool:set_scale("ssr_res", refl_scale)
        runtime.pool:set_scale("specular", refl_scale)
        runtime.pool:set_scale("specular_denoised", refl_scale)
    end
    if runtime.graph then
        runtime.graph:set_pass_enabled("hiz", manifest.hiz_enabled == true)
        runtime.graph:set_pass_enabled("sdf_dynamic", manifest.dynamic_sdf == true)
        runtime.graph:set_pass_enabled("radiance_inject", manifest.luminance_inject == true)
        runtime.graph:set_pass_enabled("light_probes", (not manifest.lightfield) or manifest.lightfield.enabled ~= false)
        runtime.graph:set_pass_enabled("shadows", (not manifest.shadows) or manifest.shadows.enabled ~= false)
        runtime.graph:set_pass_enabled("diffuse_gi", (not manifest.diffuse_gi) or manifest.diffuse_gi.enabled ~= false)
        runtime.graph:set_pass_enabled("reflections", (not manifest.reflections) or manifest.reflections.enabled ~= false)
    end
end

local function enqueue_or_run(fn)
    if runtime.graph and runtime.pool and runtime.ctx then
        return fn(runtime.pool, runtime.graph, runtime.ctx)
    else
        runtime.pending_ops[#runtime.pending_ops + 1] = fn
        return true
    end
end

--- Internal: called by chimera.render_script during init().
function M._bind_runtime(pool, graph, ctx)
    runtime.pool = pool
    runtime.graph = graph
    runtime.ctx = ctx

    local manifest = profiles.get(runtime.active_profile) or profiles.get("balanced")
    apply_profile_to_runtime(runtime.active_profile, manifest)

    for _, op in ipairs(runtime.pending_ops) do
        op(pool, graph, ctx)
    end
    runtime.pending_ops = {}
end

--- Internal: unbinds runtime (useful for tests or render script reset).
function M._unbind_runtime()
    runtime.pool = nil
    runtime.graph = nil
    runtime.ctx = nil
    runtime.pending_ops = {}
end

-- ============================================================================
-- Scalability Profiles
-- ============================================================================

function M.set_profile(name)
    local manifest = profiles.get(name)
    if not manifest then
        return false, "Unknown profile: " .. tostring(name)
    end
    runtime.active_profile = manifest.name or name
    apply_profile_to_runtime(runtime.active_profile, manifest)
    return true
end

function M.get_profile()
    local name = runtime.active_profile
    return name, profiles.get(name)
end

function M.register_profile(name, manifest)
    local reg = profiles.register(name, manifest)
    if runtime.active_profile == name or (name == "balanced" and runtime.active_profile == "default") then
        apply_profile_to_runtime(name, reg)
    end
    return reg
end

function M.list_profiles()
    return profiles.list()
end

-- ============================================================================
-- Hot-Swappable Render Graph
-- ============================================================================

function M.add_pass(pass_def)
    return enqueue_or_run(function(_, graph)
        return graph:add_pass(pass_def)
    end)
end

function M.remove_pass(name)
    return enqueue_or_run(function(_, graph)
        return graph:remove_pass(name)
    end)
end

function M.swap_pass(name, pass_def_or_fn)
    return enqueue_or_run(function(_, graph)
        return graph:swap_pass(name, pass_def_or_fn)
    end)
end

function M.swap_material(pass_name, material_name)
    return enqueue_or_run(function(_, graph)
        return graph:swap_material(pass_name, material_name)
    end)
end

function M.set_pass_enabled(pass_name, enabled)
    return enqueue_or_run(function(_, graph)
        return graph:set_pass_enabled(pass_name, enabled)
    end)
end

function M.get_pass(pass_name)
    if runtime.graph then
        return runtime.graph:get_pass(pass_name)
    end
    return nil
end

function M.get_schedule()
    if runtime.graph then
        return runtime.graph:get_schedule()
    end
    return {}
end

-- ============================================================================
-- Named Filter Chains ("denoise", "postfx", and user-defined chains)
-- ============================================================================

function M.define_chain(name, effects)
    return enqueue_or_run(function(_, graph)
        return graph:define_chain(name, effects)
    end)
end

function M.add_to_chain(name, effect, index)
    return enqueue_or_run(function(_, graph)
        return graph:add_to_chain(name, effect, index)
    end)
end

function M.remove_from_chain(name, effect_name_or_index)
    return enqueue_or_run(function(_, graph)
        return graph:remove_from_chain(name, effect_name_or_index)
    end)
end

function M.clear_chain(name)
    return enqueue_or_run(function(_, graph)
        return graph:clear_chain(name)
    end)
end

function M.get_chain(name)
    if runtime.graph then
        return runtime.graph:get_chain(name)
    end
    return nil
end

-- ============================================================================
-- Multi-Cascade 3D SDF (1..8) & 3D Lightfield Fallback
-- ============================================================================

function M.configure_sdf(cfg)
    return environment.configure_sdf(cfg)
end

function M.get_sdf_config()
    return environment.get_sdf_config()
end

function M.set_luminance_enabled(enabled)
    environment.set_luminance_enabled(enabled)
    if runtime.graph then
        local prof = runtime.ctx and runtime.ctx.profile
        local allow = (not prof) or (prof.luminance_inject ~= false) or enabled
        runtime.graph:set_pass_enabled("radiance_inject", enabled == true and allow)
    end
end

-- ============================================================================
-- Lights & Environment
-- ============================================================================

M.set_sun = lights.set_directional
M.set_directional = lights.set_directional
M.add_point_light = lights.add_point
M.update_point_light = lights.update_point
M.remove_point_light = lights.remove_point
M.add_spot_light = lights.add_spot
M.update_spot_light = lights.update_spot
M.remove_spot_light = lights.remove_spot
M.add_area_box_light = lights.add_area_box
M.update_area_box_light = lights.update_area_box
M.remove_area_box_light = lights.remove_area_box
M.clear_lights = lights.clear
M.reset_lights = lights.reset

M.configure_baked_sdf = environment.configure_baked_sdf

function M.set_baked_sdf(opts)
    local cfg = environment.set_baked_sdf(opts)
    enqueue_or_run(function(pool, _, ctx)
        local handle = pool:get_handle("sdf_baked")
        if handle and (handle.w ~= cfg.width or handle.h ~= cfg.height) then
            pool:register("sdf_baked", {
                scale = "FIXED",
                width = cfg.width,
                height = cfg.height,
                format = handle.spec.format,
                filter = handle.spec.filter,
            })
        end
        ctx.baked_sdf_uploaded = false
    end)
    return cfg
end

function M.upload_baked_sdf()
    enqueue_or_run(function(_, _, ctx)
        ctx.baked_sdf_uploaded = false
    end)
end
M.set_sky = environment.set_sky
M.set_ambient = environment.set_ambient
M.set_exposure = environment.set_exposure
M.set_fog = environment.set_fog
M.get_environment = environment.get_environment

-- ============================================================================
-- Denoiser & Camera
-- ============================================================================

function M.set_denoise_profile(signal_or_overrides, overrides)
    return denoise_profiles.set_override(signal_or_overrides, overrides)
end

function M.get_denoise_profile()
    return denoise_profiles.get()
end

function M.set_camera(view, proj)
    enqueue_or_run(function(_, _, ctx)
        ctx.manual_view = view
        ctx.manual_proj = proj
    end)
end

-- ============================================================================
-- Strippable Debug Inspector
-- ============================================================================

function M.set_debug_view(mode, cascade_idx, chain_rt_name)
    if ok_dbg and debug_hook then
        debug_hook.set_debug_view(mode, cascade_idx, chain_rt_name)
    end
    if runtime.ctx then
        runtime.ctx.debug_mode = mode or 0
        if cascade_idx ~= nil then
            runtime.ctx.debug_cascade = math.max(0, math.min(7, math.floor(cascade_idx)))
        end
        if chain_rt_name ~= nil then
            runtime.ctx.debug_chain_rt = chain_rt_name
        end
    end
end

function M.start_debug_server(port)
    if ok_dbg and debug_hook then
        return debug_hook.start_server(port or 8001, M)
    end
    return false, "chimera/debug/ stripped or unavailable"
end

function M.stop_debug_server()
    if ok_dbg and debug_hook then
        debug_hook.stop_server()
    end
end

function M.notify_camera_cut()
    if runtime.ctx then
        runtime.ctx.cut_flag = true
    end
end

function M.get_stats()
    local pc, sc, ac = lights.get_counts()
    local sdf_cfg = environment.get_sdf_config()
    local sched = M.get_schedule()
    return {
        frame_index = runtime.ctx and runtime.ctx.frame_index or 0,
        profile = runtime.active_profile,
        width = runtime.ctx and runtime.ctx.width or 0,
        height = runtime.ctx and runtime.ctx.height or 0,
        pass_count = #sched,
        active_passes = runtime.graph and runtime.graph.stats.active_passes or 0,
        point_lights = pc,
        spot_lights = sc,
        area_lights = ac,
        sdf_cascades = sdf_cfg.cascades,
        luminance_enabled = sdf_cfg.luminance_enabled,
    }
end

return M
