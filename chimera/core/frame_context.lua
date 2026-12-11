--- Zero-GC Frame Context holding pre-allocated scratch vectors, constant buffers, predicates, and camera state.
-- @module chimera.core.frame_context

local M = {}

local IDENTITY = vmath.matrix4()

--- Creates a FrameContext instance.
-- @return table ctx
function M.new()
    local ctx = {
        frame_index = 0,
        time = 0.0,
        dt = 0.016,
        width = 960,
        height = 640,

        view = vmath.matrix4(),
        proj = vmath.matrix4(),
        inv_view = vmath.matrix4(),
        view_proj = vmath.matrix4(),
        prev_view_proj = vmath.matrix4(),
        manual_view = nil,
        manual_proj = nil,

        profile_name = "balanced",
        profile = nil,
        debug_mode = 0,
        debug_cascade = 0,
        debug_chain_rt = nil,

        predicates = {
            model = render.predicate({ "model" }),
            model_double_sided = render.predicate({ "model_double_sided" }),
            transparent_forward = render.predicate({ "transparent_forward" }),
            transparent_volume = render.predicate({ "transparent_volume" }),
            fullscreen_quad = render.predicate({ "chimera_fullscreen_quad" }),
            gui = render.predicate({ "gui" }),
            text = render.predicate({ "text" }),
        },

        -- Pre-allocated constant buffers
        constants = render.constant_buffer(),
        pass_constants = render.constant_buffer(),
        filter_constants = render.constant_buffer(),
        effect_constants = render.constant_buffer(),
        blit_constants = render.constant_buffer(),
        gbuffer_constants = render.constant_buffer(),

        -- Pre-allocated scratch vectors
        v4_origin = vmath.vector4(0, 0, 0, 1),
        v4_zero = vmath.vector4(0, 0, 0, 0),
        v4_camera_pos = vmath.vector4(0, 0, 0, 1),
        v4_screen_params = vmath.vector4(1 / 960, 1 / 640, 0.1, 100.0),
        v4_proj_params = vmath.vector4(1.0, 1.0, -1.002, -0.2),
        v4_frame_params = vmath.vector4(0, 0, 0.016, 0),
        v4_motion_params = vmath.vector4(0, 0, 0, 0),
        v4_hiz_texel = vmath.vector4(0, 0, 0, 0),
        v4_dyn_sdf_params = vmath.vector4(1, 0.25, 32.0, 0),
        v4_probe_params = vmath.vector4(0, 16, 0.35, 12),
        v4_rt_budget = vmath.vector4(1, 12, 12, 14),
        v4_shadow_params = vmath.vector4(24.0, 0.14, 0.28, 0.04),
        v4_resolve_params = vmath.vector4(480, 320, 5.0, 0),
        v4_ao_params = vmath.vector4(0.75, 0.95, 0.04, 1.8),
        v4_gi_params = vmath.vector4(0.65, 2.2, 4.5, 2.0),
        v4_ssr_budget = vmath.vector4(0.65, 32.0, 24.0, 1.0),
        v4_ssr_params = vmath.vector4(0.65, 0.12, 0.25, 14.0),
        v4_ssr_resolve = vmath.vector4(0.65, 1.8, 6.0, 0.65),
        v4_rt_texel = vmath.vector4(1 / 480, 1 / 320, 0, 0),
        v4_svgf_params = vmath.vector4(0.08, 0.08, 0.85, 0.04),
        v4_reproj_params = vmath.vector4(0, 0.12, 1.5, 0),
        v4_atrous_params = vmath.vector4(0.22, 0.30, 24.0, 1.0),
        v4_stage_params = vmath.vector4(0, 0, 2.2, 0),
        v4_filter_params = vmath.vector4(0.25, 0.35, 24.0, 1.0),
        v4_filter_texel = vmath.vector4(1 / 480, 1 / 320, 0, 0),
        v4_composite_params = vmath.vector4(6.5, 0.72, 0.0, 1.0),
        v4_inject_params = vmath.vector4(1.0, 2.0, 0.92, 0),
        v4_blit_params = vmath.vector4(1.0, 0, 0, 0),
        v4_debug_params = vmath.vector4(0, 0, 1.0, 2.2),
        v4_fog_color = vmath.vector4(0.55, 0.65, 0.82, 0.0),
        v4_fog_params = vmath.vector4(0.0, 0.15, 0.0, 2.0),
    }

    function ctx:resolve_camera()
        if self.manual_view and self.manual_proj then
            self.view = self.manual_view
            self.proj = self.manual_proj
            return
        end
        if camera and camera.get_cameras then
            local cams = camera.get_cameras()
            if cams and #cams > 0 then
                for _, cam in ipairs(cams) do
                    if camera.get_enabled(cam) then
                        self.view = camera.get_view(cam)
                        self.proj = camera.get_projection(cam)
                        return
                    end
                end
            end
        end
    end

    function ctx:begin_frame(dt, width, height)
        self.dt = dt or 0.016
        self.time = self.time + self.dt
        self.frame_index = (self.frame_index + 1) % 65536
        self.width = math.max(width or 1, 1)
        self.height = math.max(height or 1, 1)

        self:resolve_camera()
        self.inv_view = vmath.inv(self.view)
        self.view_proj = self.proj * self.view

        local cam_p = self.inv_view * self.v4_origin
        self.v4_camera_pos.x, self.v4_camera_pos.y, self.v4_camera_pos.z, self.v4_camera_pos.w = cam_p.x, cam_p.y, cam_p.z, 1.0

        self.v4_screen_params.x = 1.0 / self.width
        self.v4_screen_params.y = 1.0 / self.height

        -- Extract near/far from standard perspective projection matrix
        local p22 = self.proj.c2.z
        local p32 = self.proj.c3.z
        local denom_near = p22 - 1.0
        local denom_far = p22 + 1.0
        local near_z = (math.abs(denom_near) > 1e-5) and (p32 / denom_near) or 0.1
        local far_z = (math.abs(denom_far) > 1e-5) and (p32 / denom_far) or 100.0
        self.v4_screen_params.z = math.abs(near_z)
        self.v4_screen_params.w = math.abs(far_z)

        self.v4_proj_params.x = self.proj.c0.x
        self.v4_proj_params.y = self.proj.c1.y
        self.v4_proj_params.z = p22
        self.v4_proj_params.w = p32

        self.v4_frame_params.x = self.frame_index
        self.v4_frame_params.y = self.time
        self.v4_frame_params.z = self.dt
        self.v4_frame_params.w = 0.0
    end

    function ctx:end_frame()
        self.prev_view_proj = self.view_proj
    end

    function ctx:apply_camera_to_constants(cb)
        cb.u_camera_pos = self.v4_camera_pos
        cb.u_screen_params = self.v4_screen_params
        cb.u_proj_params = self.v4_proj_params
        cb.u_frame_params = self.v4_frame_params
        cb.u_mtx_view = self.view
        cb.u_mtx_inv_view = self.inv_view
        cb.u_mtx_view_proj = self.view_proj
        cb.u_mtx_prev_view_proj = self.prev_view_proj
    end

    function ctx:draw_fullscreen(constants)
        if constants then
            render.draw(self.predicates.fullscreen_quad, { constants = constants })
        else
            render.draw(self.predicates.fullscreen_quad)
        end
    end

    function ctx:get_identity()
        return IDENTITY
    end

    return ctx
end

return M
