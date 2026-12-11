--- Opt-in non-blocking LuaSocket HTTP buffer inspector on :8001/buffers (PicoCSS UI).
-- @module chimera.debug.http_buffers

local M = {}

local server_sock = nil

local HTML_TEMPLATE = [[<!DOCTYPE html>
<html lang="en" data-theme="dark">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Chimera v2 Buffer Inspector</title>
  <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/@picocss/pico@2/css/pico.min.css" />
</head>
<body>
<main class="container">
  <h2>Chimera v2 — Render Graph & Buffer Inspector</h2>
  <div class="grid">
    <article>
      <header><strong>Scalability Profile</strong></header>
      <p>Active: <mark>%s</mark></p>
      <div role="group">
        <a href="/set?profile=fast" role="button" class="outline">fast</a>
        <a href="/set?profile=balanced" role="button" class="outline">balanced</a>
        <a href="/set?profile=quality" role="button" class="outline">quality</a>
        <a href="/set?profile=ultra" role="button" class="outline">ultra</a>
      </div>
    </article>
    <article>
      <header><strong>SDF & Lightfield State</strong></header>
      <p>Cascades: <code>%d</code> | Mode: <code>%s</code></p>
      <p>
        <a href="/set?luminance=0" role="button" class="secondary outline">Lightfield Fallback</a>
        <a href="/set?luminance=1" role="button" class="secondary outline">Luminance Volume</a>
      </p>
      <p>Inspect SDF Cascade: %s</p>
    </article>
  </div>
  <article>
    <header><strong>Debug Visualization Mode (Active: %d, Cascade: %d)</strong></header>
    <p>%s</p>
  </article>
  <article>
    <header><strong>Main Schedule & Filter Chains</strong></header>
    <pre><code>%s</code></pre>
  </article>
</main>
</body>
</html>]]

local DEBUG_LABELS = {
    [0] = "Final",
    [1] = "Albedo",
    [2] = "Oct Normals",
    [3] = "PBR ORM",
    [4] = "Motion Vectors",
    [5] = "Shading IDs",
    [6] = "Linear Depth",
    [7] = "Hi-Z",
    [8] = "Shadows",
    [9] = "Diffuse GI",
    [10] = "Reflections",
    [11] = "SVGF Variance",
    [12] = "SDF Cascade Raycast",
    [13] = "3D Lightfield",
    [14] = "Luminance Volume",
    [15] = "Chain RT",
}

local function build_html(chimera_api, debug_state)
    local prof_name = chimera_api and chimera_api.get_profile and chimera_api.get_profile() or "balanced"
    local sdf_cfg = chimera_api and chimera_api.get_sdf_config and chimera_api.get_sdf_config() or { cascades = 1, luminance_enabled = false }
    local lum_str = sdf_cfg.luminance_enabled and "3D Luminance Volume + Lightfield" or "3D Lightfield (Standard Fallback)"

    local cascade_links = {}
    for c = 0, (sdf_cfg.cascades or 1) - 1 do
        cascade_links[#cascade_links + 1] = string.format('<a href="/set?mode=12&cascade=%d">C%d</a>', c, c)
    end

    local mode_links = {}
    for m = 0, 15 do
        mode_links[#mode_links + 1] = string.format('<a href="/set?mode=%d">[%d] %s</a>', m, m, DEBUG_LABELS[m] or "?")
    end

    local graph_lines = {}
    if chimera_api and chimera_api.get_schedule then
        local sched = chimera_api.get_schedule()
        for i, pname in ipairs(sched) do
            local p = chimera_api.get_pass(pname)
            local en = (p and p.enabled ~= false) and "ON " or "OFF"
            local flt = (p and p.filters and #p.filters > 0) and (" filters={" .. table.concat(p.filters, ",") .. "}") or ""
            graph_lines[#graph_lines + 1] = string.format("%2d. [%s] %-18s mat=%s%s", i, en, pname, tostring(p and p.material or "-"), flt)
        end
        local postfx = chimera_api.get_chain("postfx") or {}
        local denoise = chimera_api.get_chain("denoise") or {}
        graph_lines[#graph_lines + 1] = ""
        graph_lines[#graph_lines + 1] = "Chain 'denoise': " .. #denoise .. " effect(s)"
        graph_lines[#graph_lines + 1] = "Chain 'postfx':  " .. #postfx .. " effect(s)"
    end

    return string.format(
        HTML_TEMPLATE,
        tostring(prof_name),
        sdf_cfg.cascades or 1,
        lum_str,
        table.concat(cascade_links, " | "),
        debug_state.mode or 0,
        debug_state.cascade or 0,
        table.concat(mode_links, " &bull; "),
        table.concat(graph_lines, "\n")
    )
end

local function handle_query(query, chimera_api, debug_state)
    if not query or not chimera_api then return end
    for k, v in string.gmatch(query, "([^&=?]+)=([^&=?]+)") do
        if k == "profile" and chimera_api.set_profile then
            chimera_api.set_profile(v)
        elseif k == "mode" then
            debug_state.mode = tonumber(v) or 0
        elseif k == "cascade" then
            debug_state.cascade = math.max(0, math.min(7, tonumber(v) or 0))
        elseif k == "luminance" and chimera_api.set_luminance_enabled then
            chimera_api.set_luminance_enabled(v == "1" or v == "true")
        end
    end
end

function M.start(port, chimera_api, debug_state)
    if server_sock then
        return true
    end
    local ok, socket = pcall(require, "socket")
    if not ok or not socket or not socket.bind then
        return false, "LuaSocket unavailable"
    end
    local sock, err = socket.bind("127.0.0.1", port or 8001)
    if not sock then
        return false, err
    end
    sock:settimeout(0)
    server_sock = sock
    return true
end

function M.poll(chimera_api, debug_state)
    if not server_sock then return end
    for _ = 1, 4 do
        local client = server_sock:accept()
        if not client then break end
        client:settimeout(0.01)
        local req = client:receive("*l")
        if req then
            local path, query = string.match(req, "^%u+%s+([^%s?]+)%??([^%s]*)")
            if path == "/set" then
                handle_query(query, chimera_api, debug_state)
                local resp = "HTTP/1.1 302 Found\r\nLocation: /buffers\r\nConnection: close\r\n\r\n"
                client:send(resp)
            else
                local body = build_html(chimera_api, debug_state)
                local resp = string.format(
                    "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s",
                    #body,
                    body
                )
                client:send(resp)
            end
        end
        client:close()
    end
end

function M.stop()
    if server_sock then
        pcall(function() server_sock:close() end)
        server_sock = nil
    end
end

return M
