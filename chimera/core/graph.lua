--- Hot-swappable render graph with Main Schedule and reusable Named Filter Chains.
-- @module chimera.core.graph

local gfx = require("chimera.core.gfx")
local M = {}

--- Creates a new Render Graph instance.
-- @return table graph
function M.new()
    local graph = {
        main = {},
        by_name = {},
        chains = {
            denoise = {},
            postfx = {},
        },
        stats = {
            active_passes = 0,
        },
    }

    local function find_index(name)
        for i, p in ipairs(graph.main) do
            if p.name == name then
                return i
            end
        end
        return nil
    end

    function graph:add_pass(pass_def)
        assert(type(pass_def) == "table" and type(pass_def.name) == "string", "Pass requires a string 'name'")
        assert(type(pass_def.execute) == "function", "Pass '" .. pass_def.name .. "' requires an 'execute' function")

        if pass_def.enabled == nil then
            pass_def.enabled = true
        end

        if pass_def.replace then
            local idx = find_index(pass_def.replace)
            if idx then
                local old = self.main[idx]
                self.by_name[old.name] = nil
                self.main[idx] = pass_def
                self.by_name[pass_def.name] = pass_def
                return pass_def
            end
        end

        -- Remove duplicate if re-registering same name without replace
        local existing_idx = find_index(pass_def.name)
        if existing_idx then
            table.remove(self.main, existing_idx)
        end

        local insert_idx = #self.main + 1
        if pass_def.before then
            local idx = find_index(pass_def.before)
            if idx then insert_idx = idx end
        elseif pass_def.after then
            local idx = find_index(pass_def.after)
            if idx then insert_idx = idx + 1 end
        end

        table.insert(self.main, insert_idx, pass_def)
        self.by_name[pass_def.name] = pass_def
        return pass_def
    end

    function graph:remove_pass(name)
        local idx = find_index(name)
        if idx then
            table.remove(self.main, idx)
            self.by_name[name] = nil
            return true
        end
        return false
    end

    function graph:get_pass(name)
        return self.by_name[name]
    end

    function graph:set_pass_enabled(name, enabled)
        local p = self.by_name[name]
        if p then
            p.enabled = enabled == true
            return true
        end
        return false
    end

    function graph:swap_pass(name, pass_def_or_fn)
        local existing = self.by_name[name]
        if not existing then
            if type(pass_def_or_fn) == "table" then
                pass_def_or_fn.name = pass_def_or_fn.name or name
                return self:add_pass(pass_def_or_fn)
            end
            return false, "Unknown pass: " .. tostring(name)
        end
        if type(pass_def_or_fn) == "function" then
            existing.execute = pass_def_or_fn
            return true
        elseif type(pass_def_or_fn) == "table" then
            pass_def_or_fn.name = pass_def_or_fn.name or name
            pass_def_or_fn.replace = name
            self:add_pass(pass_def_or_fn)
            return true
        end
        return false, "swap_pass expects a function or pass table"
    end

    function graph:swap_material(pass_name, material_name)
        local p = self.by_name[pass_name]
        if not p then
            return false, "Unknown pass: " .. tostring(pass_name)
        end
        p.material = material_name
        return true
    end

    function graph:get_schedule()
        local list = {}
        for i, p in ipairs(self.main) do
            list[i] = p.name
        end
        return list
    end

    -- Named Filter Chains API
    function graph:define_chain(name, effects)
        assert(type(name) == "string" and name ~= "", "Chain name must be a non-empty string")
        self.chains[name] = effects or {}
        return self.chains[name]
    end

    function graph:add_to_chain(name, effect, index)
        assert(type(name) == "string" and name ~= "", "Chain name must be a non-empty string")
        assert(effect ~= nil, "Effect cannot be nil")
        self.chains[name] = self.chains[name] or {}
        local chain = self.chains[name]
        if type(effect) == "function" then
            effect = { name = "effect_" .. (#chain + 1), enabled = true, execute = effect }
        elseif effect.enabled == nil then
            effect.enabled = true
        end
        if index then
            table.insert(chain, index, effect)
        else
            chain[#chain + 1] = effect
        end
        return effect
    end

    function graph:remove_from_chain(name, effect_name_or_index)
        local chain = self.chains[name]
        if not chain then return false end
        if type(effect_name_or_index) == "number" then
            if chain[effect_name_or_index] then
                table.remove(chain, effect_name_or_index)
                return true
            end
            return false
        end
        for i, fx in ipairs(chain) do
            if fx.name == effect_name_or_index then
                table.remove(chain, i)
                return true
            end
        end
        return false
    end

    function graph:clear_chain(name)
        if self.chains[name] then
            self.chains[name] = {}
            return true
        end
        return false
    end

    function graph:get_chain(name)
        return self.chains[name]
    end

    --- Runs a single named Filter Chain over a render target handle (ping-ponging if handle.ping_pong,
    -- or bouncing through a transient scratch target + final blit back if single-buffered).
    function graph:run_chain(chain_name, target_name, pool, ctx)
        local chain = self.chains[chain_name]
        if not chain or #chain == 0 then
            return
        end
        local handle = pool:get_handle(target_name)
        if not handle then
            return
        end

        local active_effects = {}
        for _, fx in ipairs(chain) do
            if fx.enabled ~= false and type(fx.execute) == "function" then
                active_effects[#active_effects + 1] = fx
            end
        end
        if #active_effects == 0 then
            return
        end

        if handle.ping_pong then
            for _, fx in ipairs(active_effects) do
                local input_rt = handle:read()
                local output_rt = handle:write()
                fx:execute(input_rt, output_rt, pool, ctx)
                handle:swap()
            end
        else
            local scratch_rt, sw, sh, scratch_name = pool:checkout_scratch(handle.scale)
            local curr_in = handle:read()
            local curr_out = scratch_rt
            for _, fx in ipairs(active_effects) do
                fx:execute(curr_in, curr_out, pool, ctx)
                curr_in, curr_out = curr_out, curr_in
            end
            -- If the final result landed in scratch_rt, blit it back into handle:read()
            if curr_in == scratch_rt then
                render.set_render_target(handle:read())
                render.set_viewport(0, 0, handle.w, handle.h)
                render.set_view(ctx:get_identity())
                render.set_projection(ctx:get_identity())
                render.disable_state(gfx.STATE_DEPTH_TEST)
                render.disable_state(gfx.STATE_CULL_FACE)
                render.disable_state(gfx.STATE_BLEND)
                render.enable_texture(0, scratch_rt, gfx.BUFFER_COLOR0_BIT)
                render.enable_material("blit")
                ctx.v4_blit_params.x = 1.0
                ctx.blit_constants.u_blit_params = ctx.v4_blit_params
                ctx:draw_fullscreen(ctx.blit_constants)
                render.disable_material()
                render.disable_texture(0)
            end
            pool:release_scratch(scratch_name)
        end
    end

    function graph:execute(pool, ctx)
        local active = 0
        for _, pass in ipairs(self.main) do
            if pass.enabled ~= false then
                active = active + 1
                pass:execute(pool, ctx)
                if pass.filters and pass.writes and not pass.run_filters_inside then
                    for _, chain_name in ipairs(pass.filters) do
                        self:run_chain(chain_name, pass.writes, pool, ctx)
                    end
                end
            end
        end
        self.stats.active_passes = active
    end

    return graph
end

return M
