--- Render Target Pool with automatic viewport scaling, dynamic profile resizing, and ping-pong handles.
-- @module chimera.core.rt_pool

local M = {}

local SCALE_FACTORS = {
    FULL = 1.0,
    HALF = 0.5,
    QUARTER = 0.25,
    DIV8 = 0.125,
    DIV16 = 0.0625,
}

local function compute_dim(base_w, base_h, scale, fixed_w, fixed_h)
    if scale == "FIXED" then
        return math.max(math.floor(fixed_w or 1), 1), math.max(math.floor(fixed_h or 1), 1)
    end
    local factor = SCALE_FACTORS[scale] or 1.0
    return math.max(math.floor(base_w * factor), 1), math.max(math.floor(base_h * factor), 1)
end

local function build_params_table(spec, w, h)
    if spec.attachments then
        local out = {}
        for bit, cfg in pairs(spec.attachments) do
            local att = {}
            for k, v in pairs(cfg) do
                att[k] = v
            end
            att.width = w
            att.height = h
            out[bit] = att
        end
        return out
    end

    local filter = spec.filter or render.FILTER_LINEAR
    local format = spec.format or render.FORMAT_RGBA16F
    local out = {
        [render.BUFFER_COLOR0_BIT] = {
            format = format,
            width = w,
            height = h,
            min_filter = filter,
            mag_filter = filter,
            u_wrap = spec.u_wrap or render.WRAP_CLAMP_TO_EDGE,
            v_wrap = spec.v_wrap or render.WRAP_CLAMP_TO_EDGE,
        },
    }
    if spec.depth then
        out[render.BUFFER_DEPTH_BIT] = {
            format = render.FORMAT_DEPTH,
            width = w,
            height = h,
            flags = render.TEXTURE_BIT,
            min_filter = render.FILTER_NEAREST,
            mag_filter = render.FILTER_NEAREST,
            u_wrap = render.WRAP_CLAMP_TO_EDGE,
            v_wrap = render.WRAP_CLAMP_TO_EDGE,
        }
    end
    return out
end

--- Creates a new Render Target Pool instance.
-- @param width number Initial window width
-- @param height number Initial window height
-- @return table pool
function M.new(width, height)
    local pool = {
        width = math.max(math.floor(width or 960), 1),
        height = math.max(math.floor(height or 640), 1),
        handles = {},
        rt_to_handle = {},
        scratch_in_use = {},
    }

    function pool:register(name, spec)
        local scale = spec.scale or "FULL"
        local w, h = compute_dim(self.width, self.height, scale, spec.width, spec.height)
        local params = build_params_table(spec, w, h)

        local handle = {
            name = name,
            scale = scale,
            fixed_w = spec.width,
            fixed_h = spec.height,
            w = w,
            h = h,
            ping_pong = spec.ping_pong == true,
            idx = 1,
            spec = spec,
        }

        if handle.ping_pong then
            local rt_a = render.render_target(name .. "_a", params)
            local rt_b = render.render_target(name .. "_b", params)
            handle.rts = { rt_a, rt_b }
            self.rt_to_handle[rt_a] = handle
            self.rt_to_handle[rt_b] = handle

            function handle:read()
                return self.rts[self.idx]
            end

            function handle:write()
                return self.rts[3 - self.idx]
            end

            function handle:swap()
                self.idx = 3 - self.idx
                return self.rts[self.idx]
            end
        else
            local rt = render.render_target(name, params)
            handle.rt = rt
            self.rt_to_handle[rt] = handle

            function handle:read()
                return self.rt
            end

            function handle:write()
                return self.rt
            end

            function handle:swap()
                return self.rt
            end
        end

        self.handles[name] = handle
        return handle
    end

    function pool:get_handle(name)
        return self.handles[name]
    end

    function pool:get_rt(name)
        local h = self.handles[name]
        if not h then
            return nil
        end
        return h:read()
    end

    function pool:get_size(name_or_rt)
        if type(name_or_rt) == "string" then
            local h = self.handles[name_or_rt]
            if h then
                return h.w, h.h
            end
        elseif name_or_rt ~= nil then
            local h = self.rt_to_handle[name_or_rt]
            if h then
                return h.w, h.h
            end
        end
        return self.width, self.height
    end

    function pool:set_scale(name, new_scale, fixed_w, fixed_h)
        local h = self.handles[name]
        if not h then
            return false
        end
        h.scale = new_scale
        if fixed_w then h.fixed_w = fixed_w end
        if fixed_h then h.fixed_h = fixed_h end
        local nw, nh = compute_dim(self.width, self.height, h.scale, h.fixed_w, h.fixed_h)
        if nw ~= h.w or nh ~= h.h then
            h.w, h.h = nw, nh
            if h.ping_pong then
                render.set_render_target_size(h.rts[1], nw, nh)
                render.set_render_target_size(h.rts[2], nw, nh)
            else
                render.set_render_target_size(h.rt, nw, nh)
            end
        end
        return true
    end

    function pool:resize(width, height)
        local w = math.max(math.floor(width or 1), 1)
        local h = math.max(math.floor(height or 1), 1)
        if w == self.width and h == self.height then
            return
        end
        self.width = w
        self.height = h
        for _, handle in pairs(self.handles) do
            if handle.scale ~= "FIXED" then
                local nw, nh = compute_dim(w, h, handle.scale, handle.fixed_w, handle.fixed_h)
                if nw ~= handle.w or nh ~= handle.h then
                    handle.w, handle.h = nw, nh
                    if handle.ping_pong then
                        render.set_render_target_size(handle.rts[1], nw, nh)
                        render.set_render_target_size(handle.rts[2], nw, nh)
                    else
                        render.set_render_target_size(handle.rt, nw, nh)
                    end
                end
            end
        end
    end

    function pool:checkout_scratch(scale)
        local s = scale or "HALF"
        local preferred = (s == "FULL") and "scratch_full" or (s == "QUARTER" and "scratch_quarter" or "scratch_half")
        local h = self.handles[preferred]
        if h and not self.scratch_in_use[preferred] then
            self.scratch_in_use[preferred] = true
            return h:read(), h.w, h.h, preferred
        end
        local name = "scratch_dyn_" .. s
        if not self.handles[name] then
            self:register(name, { scale = s, format = render.FORMAT_RGBA16F, filter = render.FILTER_LINEAR })
        end
        h = self.handles[name]
        self.scratch_in_use[name] = true
        return h:read(), h.w, h.h, name
    end

    function pool:release_scratch(name_or_rt)
        if type(name_or_rt) == "string" then
            self.scratch_in_use[name_or_rt] = nil
        elseif name_or_rt ~= nil then
            local h = self.rt_to_handle[name_or_rt]
            if h then
                self.scratch_in_use[h.name] = nil
            end
        end
    end

    return pool
end

return M
