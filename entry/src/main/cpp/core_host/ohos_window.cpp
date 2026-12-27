// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "core_host/ohos_window.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <utility>

#include <glad/glad.h>
#include <hilog/log.h>

#include "common/logging/log.h"
#include "common/settings.h"
#include "core/3ds.h"
#include "core/core.h"
#include "video_core/gpu.h"
#include "video_core/renderer_base.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD001
#define LOG_TAG "AzaharWindow"

namespace AzaharOhos {

namespace {

constexpr std::array<EGLint, 17> kEglConfigAttribsRgba{
    EGL_SURFACE_TYPE,    EGL_WINDOW_BIT,
    EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
    EGL_RED_SIZE,        8,
    EGL_GREEN_SIZE,      8,
    EGL_BLUE_SIZE,       8,
    EGL_ALPHA_SIZE,      8,
    EGL_DEPTH_SIZE,      0,
    EGL_STENCIL_SIZE,    0,
    EGL_NONE,
};

constexpr std::array<EGLint, 15> kEglConfigAttribsRgb{
    EGL_SURFACE_TYPE,    EGL_WINDOW_BIT,
    EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
    EGL_RED_SIZE,        8,
    EGL_GREEN_SIZE,      8,
    EGL_BLUE_SIZE,       8,
    EGL_DEPTH_SIZE,      0,
    EGL_STENCIL_SIZE,    0,
    EGL_NONE,
};

constexpr std::array<EGLint, 5> kEglPbufferAttribs{
    EGL_WIDTH,  1,
    EGL_HEIGHT, 1,
    EGL_NONE,
};

constexpr std::array<EGLint, 3> kEglContextAttribs{
    EGL_CONTEXT_CLIENT_VERSION,
    3,
    EGL_NONE,
};

Common::Rectangle<u32> MakeRect(int32_t left, int32_t top, int32_t width, int32_t height,
                                int32_t max_w, int32_t max_h) {
    const int32_t clamped_l = std::clamp(left, 0, std::max(0, max_w - 1));
    const int32_t clamped_t = std::clamp(top, 0, std::max(0, max_h - 1));
    const int32_t clamped_r = std::clamp(clamped_l + std::max(1, width), clamped_l + 1, max_w);
    const int32_t clamped_b = std::clamp(clamped_t + std::max(1, height), clamped_t + 1, max_h);
    return Common::Rectangle<u32>{
        static_cast<u32>(clamped_l),
        static_cast<u32>(clamped_t),
        static_cast<u32>(clamped_r),
        static_cast<u32>(clamped_b),
    };
}

class GraphicsContext_OHOS_Vulkan final : public Frontend::GraphicsContext {
public:
    GraphicsContext_OHOS_Vulkan() = default;
    ~GraphicsContext_OHOS_Vulkan() override = default;
};

class SharedContext_OHOS_GLES final : public Frontend::GraphicsContext {
public:
    SharedContext_OHOS_GLES(EGLDisplay display, EGLConfig config, EGLContext share_context)
        : egl_display_{display},
          egl_surface_{eglCreatePbufferSurface(display, config, kEglPbufferAttribs.data())},
          egl_context_{eglCreateContext(display, config, share_context, kEglContextAttribs.data())} {
        if (egl_surface_ == EGL_NO_SURFACE || egl_context_ == EGL_NO_CONTEXT) {
            OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                         "SharedContext_OHOS_GLES creation failed (err=0x%{public}x)",
                         eglGetError());
        }
    }

    ~SharedContext_OHOS_GLES() override {
        DoneCurrent();
        if (egl_display_ != EGL_NO_DISPLAY) {
            if (egl_surface_ != EGL_NO_SURFACE) {
                eglDestroySurface(egl_display_, egl_surface_);
                egl_surface_ = EGL_NO_SURFACE;
            }
            if (egl_context_ != EGL_NO_CONTEXT) {
                eglDestroyContext(egl_display_, egl_context_);
                egl_context_ = EGL_NO_CONTEXT;
            }
        }
    }

    bool IsGLES() override {
        return true;
    }

    bool IsValid() const {
        return egl_surface_ != EGL_NO_SURFACE && egl_context_ != EGL_NO_CONTEXT;
    }

    void MakeCurrent() override {
        if (egl_display_ != EGL_NO_DISPLAY && egl_surface_ != EGL_NO_SURFACE &&
            egl_context_ != EGL_NO_CONTEXT) {
            eglMakeCurrent(egl_display_, egl_surface_, egl_surface_, egl_context_);
        }
    }

    void DoneCurrent() override {
        if (egl_display_ != EGL_NO_DISPLAY && eglGetCurrentContext() == egl_context_) {
            eglMakeCurrent(egl_display_, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        }
    }

private:
    EGLDisplay egl_display_{EGL_NO_DISPLAY};
    EGLSurface egl_surface_{EGL_NO_SURFACE};
    EGLContext egl_context_{EGL_NO_CONTEXT};
};

void QueryNativeWindowSize(OHNativeWindow* surface, int& width, int& height) {
    if (!surface) {
        return;
    }
    if (width > 0 && height > 0) {
        return;
    }
    // Note: In OHOS external_window.h, GET_BUFFER_GEOMETRY outputs (int32_t* height, int32_t* width)
    int32_t queried_h = 0;
    int32_t queried_w = 0;
    if (OH_NativeWindow_NativeWindowHandleOpt(surface, GET_BUFFER_GEOMETRY, &queried_h,
                                              &queried_w) == 0) {
        if (queried_w > 0 && queried_h > 0) {
            width = queried_w;
            height = queried_h;
        }
    }
}

} // namespace

Layout::FramebufferLayout ComputeOhosFramebufferLayout(int32_t surface_width,
                                                       int32_t surface_height,
                                                       const ScreenLayoutConfig& config,
                                                       ScreenLayoutMode* out_effective_mode) {
    Layout::FramebufferLayout layout{};
    layout.is_rotated = true;
    layout.render_3d_mode = Settings::StereoRenderOption::Off;

    const ScreenLayoutMode effective =
        (config.mode == ScreenLayoutMode::Auto)
            ? ((surface_height >= surface_width) ? ScreenLayoutMode::PortraitStacked
                                                 : ScreenLayoutMode::LandscapeSideBySide)
            : config.mode;
    if (out_effective_mode) {
        *out_effective_mode = effective;
    }

    if (surface_width <= 0 || surface_height <= 0) {
        layout.width = 0;
        layout.height = 0;
        layout.top_screen_enabled = false;
        layout.bottom_screen_enabled = false;
        return layout;
    }

    const int32_t W = surface_width;
    const int32_t H = surface_height;
    layout.width = static_cast<u32>(W);
    layout.height = static_cast<u32>(H);

    // Clamp safe area insets so available draw region always stays at least 2x2 pixels
    const int32_t in_l = std::clamp(config.safe_area.left, 0, std::max(0, W - 2));
    const int32_t in_r = std::clamp(config.safe_area.right, 0, std::max(0, W - 2 - in_l));
    const int32_t in_t = std::clamp(config.safe_area.top, 0, std::max(0, H - 2));
    const int32_t in_b = std::clamp(config.safe_area.bottom, 0, std::max(0, H - 2 - in_t));

    const int32_t avail_l = in_l;
    const int32_t avail_t = in_t;
    const int32_t avail_w = std::max(1, W - in_l - in_r);
    const int32_t avail_h = std::max(1, H - in_t - in_b);

    constexpr float kTopNatW = static_cast<float>(Core::kScreenTopWidth);       // 400
    constexpr float kTopNatH = static_cast<float>(Core::kScreenTopHeight);      // 240
    constexpr float kBotNatW = static_cast<float>(Core::kScreenBottomWidth);    // 320
    constexpr float kBotNatH = static_cast<float>(Core::kScreenBottomHeight);   // 240

    switch (effective) {
    case ScreenLayoutMode::PortraitStacked: {
        layout.top_screen_enabled = true;
        layout.bottom_screen_enabled = true;

        const float upper_nat_w = config.swap_screen ? kBotNatW : kTopNatW;
        const float upper_nat_h = config.swap_screen ? kBotNatH : kTopNatH;
        const float lower_nat_w = config.swap_screen ? kTopNatW : kBotNatW;
        const float lower_nat_h = config.swap_screen ? kTopNatH : kBotNatH;

        const float total_nat_w = std::max(upper_nat_w, lower_nat_w);
        const float total_nat_h = upper_nat_h + lower_nat_h;
        const float scale = std::min(static_cast<float>(avail_w) / total_nat_w,
                                     static_cast<float>(avail_h) / total_nat_h);

        int32_t uw = std::max(1, static_cast<int32_t>(std::lround(upper_nat_w * scale)));
        int32_t uh = std::max(1, static_cast<int32_t>(std::lround(upper_nat_h * scale)));
        int32_t lw = std::max(1, static_cast<int32_t>(std::lround(lower_nat_w * scale)));
        int32_t lh = std::max(1, static_cast<int32_t>(std::lround(lower_nat_h * scale)));

        uw = std::min(uw, avail_w);
        lw = std::min(lw, avail_w);
        if (uh + lh > avail_h) {
            lh = std::max(1, avail_h - uh);
        }

        // Top-align inside safe area in portrait to reserve lower space for virtual pad
        const int32_t ux = avail_l + (avail_w - uw) / 2;
        const int32_t uy = avail_t;
        const int32_t lx = avail_l + (avail_w - lw) / 2;
        const int32_t ly = uy + uh;

        const auto upper_rect = MakeRect(ux, uy, uw, uh, W, H);
        const auto lower_rect = MakeRect(lx, ly, lw, lh, W, H);
        layout.top_screen = config.swap_screen ? lower_rect : upper_rect;
        layout.bottom_screen = config.swap_screen ? upper_rect : lower_rect;
        break;
    }

    case ScreenLayoutMode::LandscapeSideBySide: {
        layout.top_screen_enabled = true;
        layout.bottom_screen_enabled = true;

        // Large primary on the left + smaller secondary on the right (1.5:1 proportion)
        constexpr float kSecondaryRatio = 1.0f / 1.5f;
        constexpr float kGapNat = 6.0f;

        const float prim_nat_w = config.swap_screen ? kBotNatW : kTopNatW;
        const float prim_nat_h = config.swap_screen ? kBotNatH : kTopNatH;
        const float sec_nat_w = (config.swap_screen ? kTopNatW : kBotNatW) * kSecondaryRatio;
        const float sec_nat_h = (config.swap_screen ? kTopNatH : kBotNatH) * kSecondaryRatio;

        const float total_nat_w = prim_nat_w + kGapNat + sec_nat_w;
        const float total_nat_h = std::max(prim_nat_h, sec_nat_h);
        const float scale = std::min(static_cast<float>(avail_w) / total_nat_w,
                                     static_cast<float>(avail_h) / total_nat_h);

        int32_t pw = std::max(1, static_cast<int32_t>(std::lround(prim_nat_w * scale)));
        int32_t ph = std::max(1, static_cast<int32_t>(std::lround(prim_nat_h * scale)));
        int32_t sw = std::max(1, static_cast<int32_t>(std::lround(sec_nat_w * scale)));
        int32_t sh = std::max(1, static_cast<int32_t>(std::lround(sec_nat_h * scale)));
        int32_t gap_px = std::max(0, static_cast<int32_t>(std::lround(kGapNat * scale)));

        ph = std::min(ph, avail_h);
        sh = std::min(sh, avail_h);
        if (pw + gap_px + sw > avail_w) {
            gap_px = std::max(0, avail_w - pw - sw);
            if (pw + sw > avail_w) {
                sw = std::max(1, avail_w - pw);
            }
        }

        const int32_t group_w = pw + gap_px + sw;
        const int32_t x0 = avail_l + (avail_w - group_w) / 2;
        const int32_t py = avail_t + (avail_h - ph) / 2;
        const int32_t sx = x0 + pw + gap_px;
        const int32_t sy = avail_t + (avail_h - sh) / 2;

        const auto prim_rect = MakeRect(x0, py, pw, ph, W, H);
        const auto sec_rect = MakeRect(sx, sy, sw, sh, W, H);
        layout.top_screen = config.swap_screen ? sec_rect : prim_rect;
        layout.bottom_screen = config.swap_screen ? prim_rect : sec_rect;
        break;
    }

    case ScreenLayoutMode::LandscapeSingleScreen:
    default: {
        layout.top_screen_enabled = !config.swap_screen;
        layout.bottom_screen_enabled = config.swap_screen;

        const float top_scale = std::min(static_cast<float>(avail_w) / kTopNatW,
                                         static_cast<float>(avail_h) / kTopNatH);
        const int32_t tw =
            std::clamp(static_cast<int32_t>(std::lround(kTopNatW * top_scale)), 1, avail_w);
        const int32_t th =
            std::clamp(static_cast<int32_t>(std::lround(kTopNatH * top_scale)), 1, avail_h);
        layout.top_screen =
            MakeRect(avail_l + (avail_w - tw) / 2, avail_t + (avail_h - th) / 2, tw, th, W, H);

        const float bot_scale = std::min(static_cast<float>(avail_w) / kBotNatW,
                                         static_cast<float>(avail_h) / kBotNatH);
        const int32_t bw =
            std::clamp(static_cast<int32_t>(std::lround(kBotNatW * bot_scale)), 1, avail_w);
        const int32_t bh =
            std::clamp(static_cast<int32_t>(std::lround(kBotNatH * bot_scale)), 1, avail_h);
        layout.bottom_screen =
            MakeRect(avail_l + (avail_w - bw) / 2, avail_t + (avail_h - bh) / 2, bw, bh, W, H);
        break;
    }
    }

    return layout;
}

ScreenLayoutMetrics BuildScreenLayoutMetrics(const Layout::FramebufferLayout& layout,
                                             const ScreenLayoutConfig& config,
                                             ScreenLayoutMode effective_mode) {
    ScreenLayoutMetrics m{};
    m.surface_width = static_cast<int32_t>(layout.width);
    m.surface_height = static_cast<int32_t>(layout.height);
    m.layout_mode = static_cast<int32_t>(config.mode);
    m.effective_mode = static_cast<int32_t>(effective_mode);
    m.swap_screen = config.swap_screen;
    m.safe_area = config.safe_area;

    m.top_screen.left = static_cast<int32_t>(layout.top_screen.left);
    m.top_screen.top = static_cast<int32_t>(layout.top_screen.top);
    m.top_screen.width = static_cast<int32_t>(layout.top_screen.GetWidth());
    m.top_screen.height = static_cast<int32_t>(layout.top_screen.GetHeight());
    m.top_screen.visible = layout.top_screen_enabled && m.top_screen.width > 0 &&
                           m.top_screen.height > 0;

    m.bottom_screen.left = static_cast<int32_t>(layout.bottom_screen.left);
    m.bottom_screen.top = static_cast<int32_t>(layout.bottom_screen.top);
    m.bottom_screen.width = static_cast<int32_t>(layout.bottom_screen.GetWidth());
    m.bottom_screen.height = static_cast<int32_t>(layout.bottom_screen.GetHeight());
    m.bottom_screen.visible = layout.bottom_screen_enabled && m.bottom_screen.width > 0 &&
                              m.bottom_screen.height > 0;
    return m;
}

EmuWindow_OHOS::EmuWindow_OHOS(OHNativeWindow* surface, int width, int height,
                               const ScreenLayoutConfig& initial_layout)
    : EmuWindow{false}, host_window{surface}, layout_config_{initial_layout} {
    if (host_window) {
        OH_NativeWindow_NativeObjectReference(host_window);
    }
    QueryNativeWindowSize(host_window, width, height);
    window_width = width > 0 ? width : 800;
    window_height = height > 0 ? height : 960;

    window_info.type = Frontend::WindowSystemType::OHOS;
    window_info.render_surface = host_window;
    RecomputeLayout(window_width, window_height, layout_config_, /*apply_immediately=*/true);
}

EmuWindow_OHOS::~EmuWindow_OHOS() {
    if (pending_window) {
        OH_NativeWindow_NativeObjectUnreference(pending_window);
        pending_window = nullptr;
    }
    ReleaseHostWindow();
}

void EmuWindow_OHOS::ReleaseHostWindow() {
    if (host_window) {
        OH_NativeWindow_NativeObjectUnreference(host_window);
        host_window = nullptr;
    }
    window_info.render_surface = nullptr;
}

void EmuWindow_OHOS::RecomputeLayout(int width, int height, const ScreenLayoutConfig& config,
                                     bool apply_immediately) {
    window_width = std::max(width, 1);
    window_height = std::max(height, 1);
    const Layout::FramebufferLayout computed =
        ComputeOhosFramebufferLayout(window_width, window_height, config);

    {
        std::scoped_lock lock(layout_mutex_);
        layout_config_ = config;
        pending_layout_ = computed;
    }
    if (apply_immediately) {
        NotifyFramebufferLayoutChanged(computed);
        layout_dirty_.store(false, std::memory_order_release);
    } else {
        layout_dirty_.store(true, std::memory_order_release);
    }
}

void EmuWindow_OHOS::CommitPendingLayout() {
    if (!layout_dirty_.exchange(false, std::memory_order_acq_rel)) {
        return;
    }
    Layout::FramebufferLayout next_layout;
    {
        std::scoped_lock lock(layout_mutex_);
        next_layout = pending_layout_;
    }
    NotifyFramebufferLayoutChanged(next_layout);
}

Layout::FramebufferLayout EmuWindow_OHOS::GetLatestLayoutSnapshot() const {
    std::scoped_lock lock(layout_mutex_);
    return pending_layout_;
}

void EmuWindow_OHOS::SetLayoutConfig(const ScreenLayoutConfig& layout_config,
                                     bool apply_immediately) {
    RecomputeLayout(window_width, window_height, layout_config, apply_immediately);
}

bool EmuWindow_OHOS::OnSurfaceChanged(OHNativeWindow* surface, int width, int height,
                                      const ScreenLayoutConfig& layout_config,
                                      bool apply_immediately) {
    QueryNativeWindowSize(surface, width, height);
    const int next_w = width > 0 ? width : window_width;
    const int next_h = height > 0 ? height : window_height;
    const bool handle_changed = (surface != host_window);
    const bool size_changed = (next_w != window_width || next_h != window_height);

    if (!handle_changed && !size_changed) {
        return false;
    }

    if (handle_changed) {
        StopPresenting();
        if (pending_window) {
            OH_NativeWindow_NativeObjectUnreference(pending_window);
        }
        pending_window = surface;
        if (pending_window) {
            OH_NativeWindow_NativeObjectReference(pending_window);
        }
        surface_rebind_pending.store(true, std::memory_order_release);
    }

    // Defer layout publication while Running so GPU/emulation thread applies it in PollEvents()
    RecomputeLayout(next_w, next_h, layout_config, apply_immediately);
    return true;
}

void EmuWindow_OHOS::MakeCurrent() {
    if (core_context) {
        core_context->MakeCurrent();
    }
}

void EmuWindow_OHOS::DoneCurrent() {
    if (core_context) {
        core_context->DoneCurrent();
    }
}

// ============================================================================
// Vulkan Backend Window (VK_OHOS_surface)
// ============================================================================

EmuWindow_OHOS_Vulkan::EmuWindow_OHOS_Vulkan(OHNativeWindow* surface, int width, int height,
                                             const ScreenLayoutConfig& initial_layout)
    : EmuWindow_OHOS{surface, width, height, initial_layout} {
    if (!host_window) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "EmuWindow_OHOS_Vulkan: null OHNativeWindow");
        return;
    }
    core_context = CreateSharedContext();
    initialized_ = (core_context != nullptr);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "EmuWindow_OHOS_Vulkan initialized (%{public}dx%{public}d)", window_width,
                 window_height);
}

void EmuWindow_OHOS_Vulkan::PollEvents() {
    CommitPendingLayout();
    // Never release host_window while VkSurfaceKHR is still active; CoreRunner::OnSurfaceCreated
    // stops the active session cleanly before replacing an OHNativeWindow with a new surfaceId.
    if (surface_rebind_pending.exchange(false, std::memory_order_acq_rel)) {
        if (pending_window) {
            OH_NativeWindow_NativeObjectUnreference(pending_window);
            pending_window = nullptr;
        }
    }
}

std::unique_ptr<Frontend::GraphicsContext> EmuWindow_OHOS_Vulkan::CreateSharedContext() const {
    return std::make_unique<GraphicsContext_OHOS_Vulkan>();
}

// ============================================================================
// OpenGL ES 3.2 Backend Window (EGL + OHNativeWindow)
// ============================================================================

EmuWindow_OHOS_GLES::EmuWindow_OHOS_GLES(Core::System& system, OHNativeWindow* surface, int width,
                                         int height, const ScreenLayoutConfig& initial_layout)
    : EmuWindow_OHOS{surface, width, height, initial_layout}, system_{system} {
    if (!host_window) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "EmuWindow_OHOS_GLES: null OHNativeWindow");
        return;
    }

    egl_display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (egl_display == EGL_NO_DISPLAY) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "eglGetDisplay failed");
        return;
    }

    EGLint major = 0;
    EGLint minor = 0;
    if (eglInitialize(egl_display, &major, &minor) != EGL_TRUE) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "eglInitialize failed (err=0x%{public}x)", eglGetError());
        return;
    }

    eglBindAPI(EGL_OPENGL_ES_API);

    EGLint num_configs = 0;
    if (eglChooseConfig(egl_display, kEglConfigAttribsRgba.data(), &egl_config, 1, &num_configs) !=
            EGL_TRUE ||
        num_configs < 1) {
        if (eglChooseConfig(egl_display, kEglConfigAttribsRgb.data(), &egl_config, 1,
                            &num_configs) != EGL_TRUE ||
            num_configs < 1) {
            OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                         "eglChooseConfig failed (err=0x%{public}x)", eglGetError());
            return;
        }
    }

    if (!CreateWindowSurface()) {
        return;
    }

    EGLint surf_w = 0;
    EGLint surf_h = 0;
    if (eglQuerySurface(egl_display, egl_surface, EGL_WIDTH, &surf_w) == EGL_TRUE &&
        eglQuerySurface(egl_display, egl_surface, EGL_HEIGHT, &surf_h) == EGL_TRUE && surf_w > 0 &&
        surf_h > 0) {
        RecomputeLayout(surf_w, surf_h, initial_layout, /*apply_immediately=*/true);
    }

    egl_context = eglCreateContext(egl_display, egl_config, EGL_NO_CONTEXT,
                                   kEglContextAttribs.data());
    if (egl_context == EGL_NO_CONTEXT) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "eglCreateContext failed (err=0x%{public}x)", eglGetError());
        return;
    }

    // Optional optimization hint; not all mobile TBDR drivers support setting EGL_BUFFER_DESTROYED
    (void)eglSurfaceAttrib(egl_display, egl_surface, EGL_SWAP_BEHAVIOR, EGL_BUFFER_DESTROYED);

    auto shared_ctx = std::make_unique<SharedContext_OHOS_GLES>(egl_display, egl_config, egl_context);
    if (!shared_ctx->IsValid()) {
        return;
    }
    core_context = std::move(shared_ctx);

    if (eglMakeCurrent(egl_display, egl_surface, egl_surface, egl_context) != EGL_TRUE) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "eglMakeCurrent failed during GLAD init (err=0x%{public}x)", eglGetError());
        return;
    }

    if (!gladLoadGLES2Loader(reinterpret_cast<GLADloadproc>(eglGetProcAddress))) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "gladLoadGLES2Loader failed");
        eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        return;
    }

    const char* gl_ver = reinterpret_cast<const char*>(glGetString(GL_VERSION));
    const char* gl_ren = reinterpret_cast<const char*>(glGetString(GL_RENDERER));
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "EmuWindow_OHOS_GLES ready: %{public}s | %{public}s (%{public}dx%{public}d)",
                 gl_ver ? gl_ver : "unknown", gl_ren ? gl_ren : "unknown", window_width,
                 window_height);

    (void)eglSwapInterval(egl_display, Settings::values.use_vsync.GetValue() ? 1 : 0);

    // Release presentation egl_surface/egl_context from emulation thread so GLPresent thread can
    // bind them without EGL_BAD_ACCESS, then bind core_context on the emulation thread.
    eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    core_context->MakeCurrent();

    initialized_ = true;
}

EmuWindow_OHOS_GLES::~EmuWindow_OHOS_GLES() {
    StopPresenting();
    if (core_context) {
        core_context->DoneCurrent();
        core_context.reset();
    }
    DestroyWindowSurface();
    DestroyContext();
}

bool EmuWindow_OHOS_GLES::CreateWindowSurface() {
    if (!host_window || egl_display == EGL_NO_DISPLAY) {
        return false;
    }
    egl_surface = eglCreateWindowSurface(egl_display, egl_config, host_window, nullptr);
    if (egl_surface == EGL_NO_SURFACE) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "eglCreateWindowSurface failed (err=0x%{public}x)", eglGetError());
        return false;
    }
    return true;
}

void EmuWindow_OHOS_GLES::DestroyWindowSurface() {
    if (egl_display == EGL_NO_DISPLAY || egl_surface == EGL_NO_SURFACE) {
        return;
    }
    if (eglGetCurrentSurface(EGL_DRAW) == egl_surface) {
        eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    }
    eglDestroySurface(egl_display, egl_surface);
    egl_surface = EGL_NO_SURFACE;
}

void EmuWindow_OHOS_GLES::DestroyContext() {
    if (egl_display == EGL_NO_DISPLAY) {
        return;
    }
    if (egl_context != EGL_NO_CONTEXT) {
        if (eglGetCurrentContext() == egl_context) {
            eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        }
        eglDestroyContext(egl_display, egl_context);
        egl_context = EGL_NO_CONTEXT;
    }
    eglTerminate(egl_display);
    eglReleaseThread();
    egl_display = EGL_NO_DISPLAY;
}

std::unique_ptr<Frontend::GraphicsContext> EmuWindow_OHOS_GLES::CreateSharedContext() const {
    auto ctx = std::make_unique<SharedContext_OHOS_GLES>(egl_display, egl_config, egl_context);
    if (!ctx->IsValid()) {
        return nullptr;
    }
    return ctx;
}

void EmuWindow_OHOS_GLES::PollEvents() {
    CommitPendingLayout();
    {
        std::scoped_lock lock{frame_mutex_};
        frame_ready_ = true;
    }
    frame_cv_.notify_one();
}

bool EmuWindow_OHOS_GLES::WaitForFrame(std::chrono::milliseconds timeout) {
    std::unique_lock lock{frame_mutex_};
    frame_cv_.wait_for(lock, timeout, [this] {
        return frame_ready_ || surface_rebind_pending.load(std::memory_order_acquire) ||
               presenting_state.load(std::memory_order_acquire) == PresentingState::Stopped;
    });
    return std::exchange(frame_ready_, false) ||
           surface_rebind_pending.load(std::memory_order_acquire);
}

void EmuWindow_OHOS_GLES::DonePresenting() {
    if (surface_current_ && egl_display != EGL_NO_DISPLAY) {
        eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        surface_current_ = false;
    }
    eglReleaseThread();
}

void EmuWindow_OHOS_GLES::StopPresenting() {
    presenting_state.store(PresentingState::Stopped, std::memory_order_release);
    frame_cv_.notify_all();
}

void EmuWindow_OHOS_GLES::ProcessPendingSurfaceRebind() {
    // Caller (PresentThreadMain) holds surface_mutex_. Perform any pending EGL window surface
    // rebind exclusively on the presenting thread so egl_surface & surface_current_ never race.
    if (!surface_rebind_pending.exchange(false, std::memory_order_acq_rel)) {
        return;
    }
    if (surface_current_ && egl_display != EGL_NO_DISPLAY) {
        eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        surface_current_ = false;
    }
    DestroyWindowSurface();
    ReleaseHostWindow();
    host_window = std::exchange(pending_window, nullptr);
    window_info.render_surface = host_window;
    if (host_window && CreateWindowSurface()) {
        (void)eglSurfaceAttrib(egl_display, egl_surface, EGL_SWAP_BEHAVIOR,
                               EGL_BUFFER_DESTROYED);
        presenting_state.store(PresentingState::Initial, std::memory_order_release);
    }
}

void EmuWindow_OHOS_GLES::TryPresenting() {
    ProcessPendingSurfaceRebind();

    if (!system_.IsPoweredOn() || egl_display == EGL_NO_DISPLAY || egl_surface == EGL_NO_SURFACE) {
        return;
    }

    auto state = PresentingState::Initial;
    if (presenting_state.compare_exchange_strong(state, PresentingState::Running)) {
        state = PresentingState::Running;
    }
    if (state != PresentingState::Running) {
        if (surface_current_) {
            eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
            surface_current_ = false;
        }
        return;
    }

    if (!surface_current_) {
        if (eglMakeCurrent(egl_display, egl_surface, egl_surface, egl_context) != EGL_TRUE) {
            OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                         "GLPresent eglMakeCurrent failed (err=0x%{public}x)", eglGetError());
            return;
        }
        surface_current_ = true;
        (void)eglSwapInterval(egl_display, Settings::values.use_vsync.GetValue() ? 1 : 0);
    }

    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
    system_.GPU().Renderer().TryPresent(0, false);
    eglSwapBuffers(egl_display, egl_surface);
}

} // namespace AzaharOhos
