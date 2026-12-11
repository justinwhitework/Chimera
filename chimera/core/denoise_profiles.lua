--- Data-driven SVGF + 3x3 A-Trous denoiser presets aligned to Heretic (H1) tuning.
-- @module chimera.core.denoise_profiles

local M = {}

local PRESETS = {
    fast = {
        svgf = { alpha_min = 0.08, depth_thresh = 0.12, norm_thresh = 0.75, relax_boost = 0.06 },
        shadows = { phi_color = 3.5, depth_sigma = 0.95, norm_pow = 48.0, var_phi = 2.8, stage2_mode = 2.0, atrous_steps = { 2, 4, 8 } },
        diffuse = { phi_color = 7.5, depth_sigma = 1.25, norm_pow = 10.0, var_phi = 2.5, stage2_mode = 1.0, atrous_steps = { 4, 8, 12 } },
        specular = { phi_color = 1.8, depth_sigma = 0.55, norm_pow = 24.0, var_phi = 2.0, stage2_mode = 1.0, atrous_steps = {} },
    },
    balanced = {
        svgf = { alpha_min = 0.08, depth_thresh = 0.08, norm_thresh = 0.85, relax_boost = 0.04 },
        shadows = { phi_color = 3.5, depth_sigma = 0.85, norm_pow = 64.0, var_phi = 2.5, stage2_mode = 2.0, atrous_steps = { 1, 2, 4 } },
        diffuse = { phi_color = 7.5, depth_sigma = 1.15, norm_pow = 12.0, var_phi = 2.2, stage2_mode = 1.0, atrous_steps = { 1, 4, 8, 12 } },
        specular = { phi_color = 1.8, depth_sigma = 0.55, norm_pow = 32.0, var_phi = 1.8, stage2_mode = 1.0, atrous_steps = {} },
    },
    quality = {
        svgf = { alpha_min = 0.08, depth_thresh = 0.07, norm_thresh = 0.88, relax_boost = 0.03 },
        shadows = { phi_color = 3.2, depth_sigma = 0.80, norm_pow = 64.0, var_phi = 2.2, stage2_mode = 2.0, atrous_steps = { 1, 2, 4 } },
        diffuse = { phi_color = 6.5, depth_sigma = 1.05, norm_pow = 16.0, var_phi = 2.0, stage2_mode = 1.0, atrous_steps = { 1, 4, 8, 12 } },
        specular = { phi_color = 1.6, depth_sigma = 0.50, norm_pow = 36.0, var_phi = 1.6, stage2_mode = 1.0, atrous_steps = {} },
    },
    ultra = {
        svgf = { alpha_min = 0.10, depth_thresh = 0.05, norm_thresh = 0.92, relax_boost = 0.02 },
        shadows = { phi_color = 2.8, depth_sigma = 0.70, norm_pow = 64.0, var_phi = 1.8, stage2_mode = 2.0, atrous_steps = { 1, 2, 4 } },
        diffuse = { phi_color = 5.5, depth_sigma = 0.90, norm_pow = 20.0, var_phi = 1.8, stage2_mode = 1.0, atrous_steps = { 1, 2, 4, 8 } },
        specular = { phi_color = 1.4, depth_sigma = 0.45, norm_pow = 48.0, var_phi = 1.4, stage2_mode = 1.0, atrous_steps = { 1, 2 } },
    },
}

local function deep_copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do
        out[k] = deep_copy(v)
    end
    return out
end

local function merge_tables(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" and not v[1] then
            merge_tables(dst[k], v)
        else
            dst[k] = deep_copy(v)
        end
    end
end

local active_name = "balanced"
local active_profile = deep_copy(PRESETS.balanced)

function M.select(name)
    local preset = PRESETS[name]
    if not preset then
        return false
    end
    active_name = name
    active_profile = deep_copy(preset)
    return true
end

function M.set_override(signal_or_table, overrides)
    if type(signal_or_table) == "table" then
        merge_tables(active_profile, signal_or_table)
        return true
    end
    if type(signal_or_table) == "string" and type(overrides) == "table" then
        active_profile[signal_or_table] = active_profile[signal_or_table] or {}
        merge_tables(active_profile[signal_or_table], overrides)
        return true
    end
    return false
end

function M.get()
    return active_profile, active_name
end

function M.get_preset(name)
    return PRESETS[name]
end

return M
