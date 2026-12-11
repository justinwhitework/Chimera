--- Opt-in, strippable debug hook & stats collector.
-- Safe to delete the entire `chimera/debug/` folder in shipping builds.
-- @module chimera.debug.debug_hook

local M = {}

local ok_http, http_buffers = pcall(require, "chimera.debug.http_buffers")

local state = {
    mode = 0,
    cascade = 0,
    chain_rt = nil,
    server_running = false,
    port = 8001,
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

function M.end_frame(ctx, chimera_api)
    state.last_frame_ms = (ctx.dt or 0.016) * 1000.0
    if state.server_running and ok_http and http_buffers then
        http_buffers.poll(chimera_api, state)
    end
end

function M.start_server(port, chimera_api)
    if not ok_http or not http_buffers then
        return false, "http_buffers unavailable"
    end
    state.port = port or 8001
    local started, err = http_buffers.start(state.port, chimera_api, state)
    state.server_running = started == true
    return started, err
end

function M.stop_server()
    if ok_http and http_buffers then
        http_buffers.stop()
    end
    state.server_running = false
end

function M.get_state()
    return state
end

return M
