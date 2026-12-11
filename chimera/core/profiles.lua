--- Preconfigured scalability profiles ("fast", "balanced", "quality", "ultra") aligned to Heretic (H1).
-- @module chimera.core.profiles

local M = {}

local registry = {
    fast = {
        name = "fast",
        dynamic_sdf = false,
        luminance_inject = false,
        hiz_enabled = false,
        lightfield = { enabled = true, update_hz = 5, slice_count = 4, shadow_steps = 8 },
        shadows = { enabled = true, scale = "DIV8", rays = 1, hiz_steps = 4, sdf_steps = 8, max_dist = 20.0, cone_angle = 0.045 },
        diffuse_gi = { enabled = true, scale = "DIV8", rays = 2, ao_strength = 0.85, gi_strength = 1.0 },
        reflections = { enabled = false, scale = "HALF", max_roughness = 0.0, mirror_steps = 0, glossy_steps = 0, checkerboard = true },
        denoise_preset = "fast",
    },
    balanced = {
        name = "balanced",
        dynamic_sdf = true,
        luminance_inject = true,
        hiz_enabled = false,
        lightfield = { enabled = true, update_hz = 15, slice_count = 16, shadow_steps = 12 },
        shadows = { enabled = true, scale = "QUARTER", rays = 1, hiz_steps = 6, sdf_steps = 12, max_dist = 26.0, cone_angle = 0.035 },
        diffuse_gi = { enabled = true, scale = "QUARTER", rays = 4, ao_strength = 1.0, gi_strength = 1.15 },
        reflections = { enabled = true, scale = "HALF", max_roughness = 0.65, mirror_steps = 20, glossy_steps = 12, checkerboard = false },
        denoise_preset = "balanced",
    },
    quality = {
        name = "quality",
        dynamic_sdf = true,
        luminance_inject = true,
        hiz_enabled = false,
        lightfield = { enabled = true, update_hz = 15, slice_count = 16, shadow_steps = 12 },
        shadows = { enabled = true, scale = "QUARTER", rays = 1, hiz_steps = 8, sdf_steps = 12, max_dist = 28.0, cone_angle = 0.035 },
        diffuse_gi = { enabled = true, scale = "QUARTER", rays = 4, ao_strength = 1.0, gi_strength = 1.15 },
        reflections = { enabled = true, scale = "HALF", max_roughness = 0.65, mirror_steps = 24, glossy_steps = 12, checkerboard = false },
        denoise_preset = "quality",
    },
    ultra = {
        name = "ultra",
        dynamic_sdf = true,
        luminance_inject = true,
        hiz_enabled = false,
        lightfield = { enabled = true, update_hz = 30, slice_count = 16, shadow_steps = 16 },
        shadows = { enabled = true, scale = "HALF", rays = 2, hiz_steps = 12, sdf_steps = 16, max_dist = 32.0, cone_angle = 0.03 },
        diffuse_gi = { enabled = true, scale = "HALF", rays = 4, ao_strength = 1.0, gi_strength = 1.2 },
        reflections = { enabled = true, scale = "FULL", max_roughness = 0.72, mirror_steps = 32, glossy_steps = 16, checkerboard = false },
        denoise_preset = "ultra",
    },
}

-- Alias "default" to "balanced"
registry.default = registry.balanced

function M.get(name)
    return registry[name]
end

function M.register(name, manifest)
    assert(type(name) == "string" and name ~= "", "Profile name must be a non-empty string")
    assert(type(manifest) == "table", "Profile manifest must be a table")
    manifest.name = manifest.name or name
    registry[name] = manifest
    if name == "balanced" then
        registry.default = manifest
    end
    return manifest
end

function M.list()
    local names = {}
    for k, _ in pairs(registry) do
        if k ~= "default" then
            names[#names + 1] = k
        end
    end
    table.sort(names)
    return names
end

return M
