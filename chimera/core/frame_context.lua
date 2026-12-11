--- Zero-GC Frame Context holding pre-allocated scratch vectors, constant buffers, predicates, and camera state.
-- @module chimera.core.frame_context

local environment = require("chimera.core.environment")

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
        history_valid = 0.0,
        cut_flag = true,
        voxel_slice = 0,
        voxel_full_rebuild = true,
        baked_sdf_uploaded = false,

        view = vmath.matrix4(),
        proj = vmath.matrix4(),
        inv_view = vmath.matrix4(),
        view_proj = vmath.matrix4(),
        inv_view_proj = vmath.matrix4(),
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
            baked_sdf_init = render.predicate({ "baked_sdf_init" }),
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

        -- Dedicated per-draw constant buffers for multi-draw SVGF/A-Trous passes (zero command-queue aliasing)
        cb_reproj = {},
        v4_reproj_bufs = {},
        cb_atrous = {},
        v4_atrous_bufs = {},
        v4_stage_bufs = {},

        -- Pre-allocated scratch vectors
        v4_origin = vmath.vector4(0, 0, 0, 1),
        v4_zero = vmath.vector4(0, 0, 0, 0),
        v4_camera_pos = vmath.vector4(0, 0, 0, 1),
        v4_screen_params = vmath.vector4(1 / 960, 1 / 640, 0.1, 100.0),
        v4_proj_params = vmath.vector4(1.0, 1.0, -1.002, -0.2),
        v4_frame_params = vmath.vector4(0, 0, 0.016, 0),
        v4_motion_params = vmath.vector4(0, 0, 0, 0),
        v4_hiz_texel = vmath.vector4(0, 0, 0, 0),
        v4_dyn_sdf_params = vmath.vector4(1, 0.25, 24.0, 0),
        v4_probe_params = vmath.vector4(0, 16, 0.35, 12),
        v4_rt_budget = vmath.vector4(1, 6, 12, 20),
        v4_shadow_params = vmath.vector4(26.0, 0.25, 0.30, 0.035),
        v4_resolve_params = vmath.vector4(480, 320, 5.0, 0),
        v4_ao_params = vmath.vector4(1.0, 0.95, 0.04, 1.8),
        v4_gi_params = vmath.vector4(1.15, 2.2, 4.5, 4.0),
        v4_ssr_budget = vmath.vector4(0.65, 20.0, 12.0, 0.0),
        v4_ssr_params = vmath.vector4(0.85, 0.16, 0.45, 14.0),
        v4_ssr_resolve = vmath.vector4(0.85, 1.8, 6.0, 0.65),
        v4_rt_texel = vmath.vector4(1 / 480, 1 / 320, 0, 0),
        v4_svgf_params = vmath.vector4(0.08, 0.08, 0.85, 0.04),
        v4_reproj_params = vmath.vector4(0, 0.12, 1.5, 0),
        v4_atrous_params = vmath.vector4(3.5, 0.85, 64.0, 1.0),
        v4_stage_params = vmath.vector4(0, 0, 2.5, 0),
        v4_filter_params = vmath.vector4(0.25, 0.35, 24.0, 1.0),
        v4_filter_texel = vmath.vector4(1 / 480, 1 / 320, 0, 0),
        v4_composite_params = vmath.vector4(5.5, 0.32, 1.15, 1.0),
        v4_inject_params = vmath.vector4(1.0, 2.0, 0.92, 0),
        v4_blit_params = vmath.vector4(1.0, 0, 0, 0),
        v4_debug_params = vmath.vector4(0, 0, 1.0, 2.2),
        v4_fog_color = vmath.vector4(0.46, 0.54, 0.62, 0.0),
        v4_fog_params = vmath.vector4(0.0, 0.55, -2.6, 2.0),
    }

    for i = 1, 3 do
        ctx.cb_reproj[i] = render.constant_buffer()
        ctx.v4_reproj_bufs[i] = vmath.vector4(0, 0.12, 1.5, 0)
    end
    for i = 1, 16 do
        ctx.cb_atrous[i] = render.constant_buffer()
        ctx.v4_atrous_bufs[i] = vmath.vector4(3.5, 0.85, 64.0, 1.0)
        ctx.v4_stage_bufs[i] = vmath.vector4(0, 0, 2.5, 0)
    end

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

    function ctx:begin_frame(dt, width, height, resized)
        self.dt = dt or 0.016
        self.time = self.time + self.dt
        self.frame_index = (self.frame_index + 1) % 65536
        self.width = math.max(width or 1, 1)
        self.height = math.max(height or 1, 1)

        self:resolve_camera()
        self.inv_view = vmath.inv(self.view)
        self.view_proj = self.proj * self.view
        self.inv_view_proj = vmath.inv(self.view_proj)

        local cam_p = self.inv_view * self.v4_origin
        self.v4_camera_pos.x, self.v4_camera_pos.y, self.v4_camera_pos.z, self.v4_camera_pos.w = cam_p.x, cam_p.y, cam_p.z, 1.0

        local cut = self.cut_flag or resized or (self.frame_index <= 1)
        if cut then
            self.prev_view_proj = self.view_proj
            self.history_valid = 0.0
            self.cut_flag = false
        else
            self.history_valid = 1.0
        end

        self.voxel_slice = (self.frame_index - 1) % 4
        self.voxel_full_rebuild = (self.frame_index <= 2) or cut
        environment.update_h1_clipmap(self.v4_camera_pos, self.frame_index - 1, self.history_valid, self.voxel_full_rebuild)

        self.v4_screen_params.x = 1.0 / self.width
        self.v4_screen_params.y = 1.0 / self.height

        local p22 = self.proj.c2.z
        local p32 = self.proj.c3.z
        local denom_near = p22 - 1.0
        local denom_far = p22 + 1.0
        local near_z = (math.abs(denom_near) > 1e-5) and (p32 / denom_near) or 0.1
        local far_z = (math.abs(denom_far) > 1e-5) and (p32 / denom_far) or 180.0
        self.v4_screen_params.z = math.abs(near_z)
        self.v4_screen_params.w = math.abs(far_z)

        self.v4_proj_params.x = self.proj.c0.x
        self.v4_proj_params.y = self.proj.c1.y
        self.v4_proj_params.z = p22
        self.v4_proj_params.w = p32

        self.v4_frame_params.x = self.frame_index
        self.v4_frame_params.y = self.time
        self.v4_frame_params.z = self.dt
        self.v4_frame_params.w = self.history_valid
    end

    function ctx:end_frame()
        self.prev_view_proj = self.view_proj
        environment.advance_h1_clipmap(self.frame_index - 1, self.voxel_full_rebuild)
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
