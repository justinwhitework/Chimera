--- Pass 3D: Exclusive RT SVGF Temporal Moments + Motion-Vector Reprojection + 3x3 A-Trous.
-- @module chimera.passes.pass_rt_denoise

local denoise_profiles = require("chimera.core.denoise_profiles")

local M = {
    name = "rt_denoise",
    material = "atrous_denoise",
    moments_material = "svgf_moments",
    reproject_material = "svgf_reproject",
    enabled = true,
}

local function blit_rt(src_rt, dst_rt, w, h, ctx)
    render.set_render_target(dst_rt)
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, src_rt, render.BUFFER_COLOR0_BIT)
    render.enable_material("blit")
    ctx.v4_blit_params.x = 1.0
    ctx.blit_constants.u_blit_params = ctx.v4_blit_params
    ctx:draw_fullscreen(ctx.blit_constants)
    render.disable_material()
    render.disable_texture(0)
end

local function run_svgf_signal(self, src_name, dst_name, curr_svgf, ch_idx, sig_cfg, pool, ctx)
    local src_rt = pool:get_rt(src_name)
    local dst_handle = pool:get_handle(dst_name)
    local dst_rt = dst_handle:read()
    local w, h = dst_handle.w, dst_handle.h
    local gbuffer_rt = pool:get_rt("gbuffer")

    local scratch_rt, _, _, scratch_name = pool:checkout_scratch(dst_handle.scale)

    ctx.v4_rt_texel.x = 1.0 / math.max(w, 1)
    ctx.v4_rt_texel.y = 1.0 / math.max(h, 1)
    ctx.pass_constants.u_rt_texel = ctx.v4_rt_texel

    -- Stage 1A-2: Motion-vector reprojection + variance-relaxed clamp -> scratch_rt
    ctx.v4_reproj_params.x = ch_idx
    ctx.v4_reproj_params.y = (ch_idx == 0.0) and 0.10 or 0.14
    ctx.v4_reproj_params.z = 1.5
    ctx.v4_reproj_params.w = 0.0
    ctx.pass_constants.u_reproj_params = ctx.v4_reproj_params

    render.set_render_target(scratch_rt)
    render.set_viewport(0, 0, w, h)
    render.enable_texture(0, src_rt, render.BUFFER_COLOR0_BIT)
    render.enable_texture(1, dst_rt, render.BUFFER_COLOR0_BIT)
    render.enable_texture(2, gbuffer_rt, render.BUFFER_COLOR1_BIT)
    render.enable_texture(3, curr_svgf, render.BUFFER_COLOR2_BIT)
    render.enable_material(self.reproject_material or "svgf_reproject")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    for u = 0, 3 do
        render.disable_texture(u)
    end

    -- Stage 1B + Stage 2/3: Profile-scaled 3x3 A-Trous
    local steps = sig_cfg.atrous_steps or { 1, 2, 4 }
    local mat = self.material or "atrous_denoise"

    render.enable_texture(1, gbuffer_rt, render.BUFFER_COLOR1_BIT)
    render.enable_texture(2, gbuffer_rt, render.BUFFER_DEPTH_BIT)
    render.enable_texture(3, curr_svgf, render.BUFFER_COLOR2_BIT)
    render.enable_texture(4, gbuffer_rt, render.BUFFER_COLOR2_BIT)

    local curr_in = scratch_rt
    local curr_out = dst_rt
    for i, step_sz in ipairs(steps) do
        local is_last = (i == #steps)
        local mode = is_last and (sig_cfg.stage2_mode or 1.0) or 0.0

        ctx.v4_atrous_params.x = sig_cfg.phi_color or 0.25
        ctx.v4_atrous_params.y = sig_cfg.depth_sigma or 0.30
        ctx.v4_atrous_params.z = sig_cfg.norm_pow or 24.0
        ctx.v4_atrous_params.w = step_sz
        ctx.pass_constants.u_atrous_params = ctx.v4_atrous_params

        ctx.v4_stage_params.x = mode
        ctx.v4_stage_params.y = ch_idx
        ctx.v4_stage_params.z = sig_cfg.var_phi or 2.2
        ctx.v4_stage_params.w = 0.0
        ctx.pass_constants.u_stage_params = ctx.v4_stage_params

        render.set_render_target(curr_out)
        render.set_viewport(0, 0, w, h)
        render.enable_texture(0, curr_in, render.BUFFER_COLOR0_BIT)
        render.enable_material(mat)
        ctx:draw_fullscreen(ctx.pass_constants)
        render.disable_material()
        render.disable_texture(0)

        curr_in, curr_out = curr_out, curr_in
    end

    for u = 1, 4 do
        render.disable_texture(u)
    end

    -- Ensure final denoised output always resides in dst_rt
    if curr_in == scratch_rt then
        blit_rt(scratch_rt, dst_rt, w, h, ctx)
    end

    pool:release_scratch(scratch_name)
end

function M.execute(self, pool, ctx)
    local dprof = denoise_profiles.get()
    local gbuffer_rt = pool:get_rt("gbuffer")
    local svgf_handle = pool:get_handle("svgf_moments")
    local curr_svgf = svgf_handle:write()
    local prev_svgf = svgf_handle:read()
    local mw, mh = svgf_handle.w, svgf_handle.h

    render.disable_state(render.STATE_DEPTH_TEST)
    render.disable_state(render.STATE_CULL_FACE)
    render.disable_state(render.STATE_BLEND)
    render.set_depth_mask(false)
    render.set_view(ctx:get_identity())
    render.set_projection(ctx:get_identity())

    ctx:apply_camera_to_constants(ctx.pass_constants)

    -- Stage 1A-1: Temporal Moments & Shared Variance -> curr_svgf (4-MRT)
    local s_cfg = dprof.svgf or {}
    ctx.v4_svgf_params.x = s_cfg.alpha_min or 0.08
    ctx.v4_svgf_params.y = s_cfg.depth_thresh or 0.08
    ctx.v4_svgf_params.z = s_cfg.norm_thresh or 0.85
    ctx.v4_svgf_params.w = s_cfg.relax_boost or 0.04
    ctx.pass_constants.u_svgf_params = ctx.v4_svgf_params

    ctx.v4_rt_texel.x = 1.0 / math.max(mw, 1)
    ctx.v4_rt_texel.y = 1.0 / math.max(mh, 1)
    ctx.pass_constants.u_rt_texel = ctx.v4_rt_texel

    render.set_render_target(curr_svgf)
    render.set_viewport(0, 0, mw, mh)
    render.enable_texture(0, pool:get_rt("shadow"), render.BUFFER_COLOR0_BIT)
    render.enable_texture(1, pool:get_rt("diffuse"), render.BUFFER_COLOR0_BIT)
    render.enable_texture(2, pool:get_rt("specular"), render.BUFFER_COLOR0_BIT)
    render.enable_texture(3, gbuffer_rt, render.BUFFER_COLOR3_BIT)
    render.enable_texture(4, gbuffer_rt, render.BUFFER_COLOR1_BIT)
    render.enable_texture(5, prev_svgf, render.BUFFER_COLOR0_BIT)
    render.enable_texture(6, prev_svgf, render.BUFFER_COLOR1_BIT)
    render.enable_texture(7, prev_svgf, render.BUFFER_COLOR3_BIT)

    render.enable_material(self.moments_material or "svgf_moments")
    ctx:draw_fullscreen(ctx.pass_constants)
    render.disable_material()
    for u = 0, 7 do
        render.disable_texture(u)
    end
    svgf_handle:swap()

    local active_svgf = svgf_handle:read()
    local prof = ctx.profile

    if not prof or not prof.shadows or prof.shadows.enabled ~= false then
        run_svgf_signal(self, "shadow", "shadow_denoised", active_svgf, 0.0, dprof.shadows or {}, pool, ctx)
    end
    if not prof or not prof.diffuse_gi or prof.diffuse_gi.enabled ~= false then
        run_svgf_signal(self, "diffuse", "diffuse_denoised", active_svgf, 1.0, dprof.diffuse or {}, pool, ctx)
    end
    if prof and prof.reflections and prof.reflections.enabled then
        run_svgf_signal(self, "specular", "specular_denoised", active_svgf, 2.0, dprof.specular or {}, pool, ctx)
    end
end

return M
