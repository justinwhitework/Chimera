--- Opt-in, strippable debug hook & stats collector.
-- Safe to delete the entire `chimera/debug/` folder in shipping builds.
-- @module chimera.debug.debug_hook

local M = {}

local state = {
    mode = 0,
    cascade = 0,
    chain_rt = nil,
    last_frame_ms = 0.0,
}

function M.set_debug_view(mode, cascade_idx, chain_rt_name)
    state.mode = mode or 0
    if cascade_idx ~= nil then
        state.cascade = math.max(0, math.min(7, math.floor(cascade_idx)))
    end
    if chain_rt_name ~= nil then
        state.chain_rt = chain_rt_name
    end
end

function M.apply_to_context(ctx)
    ctx.debug_mode = state.mode
    ctx.debug_cascade = state.cascade
    ctx.debug_chain_rt = state.chain_rt
end

function M.begin_frame(ctx)
    M.apply_to_context(ctx)
end

function M.end_frame(ctx)
    state.last_frame_ms = (ctx.dt or 0.016) * 1000.0
end

function M.get_state()
    return state
end

return M
