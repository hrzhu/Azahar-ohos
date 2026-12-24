// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "core_host/ohos_window.h"

#include <algorithm>
#include <array>
#include <utility>

#include <glad/glad.h>
#include <hilog/log.h>

#include "common/logging/log.h"
#include "common/settings.h"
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

EmuWindow_OHOS::EmuWindow_OHOS(OHNativeWindow* surface, int width, int height)
    : EmuWindow{false}, host_window{surface} {
    if (host_window) {
        OH_NativeWindow_NativeObjectReference(host_window);
    }
    QueryNativeWindowSize(host_window, width, height);
    window_width = width > 0 ? width : 800;
    window_height = height > 0 ? height : 960;

    window_info.type = Frontend::WindowSystemType::OHOS;
    window_info.render_surface = host_window;
    UpdateFramebufferSize(window_width, window_height);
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

void EmuWindow_OHOS::UpdateFramebufferSize(int width, int height) {
    window_width = std::max(width, 1);
    window_height = std::max(height, 1);
    const bool is_portrait = window_height >= window_width;
    UpdateCurrentFramebufferLayout(static_cast<unsigned>(window_width),
                                   static_cast<unsigned>(window_height), is_portrait);
}

bool EmuWindow_OHOS::OnSurfaceChanged(OHNativeWindow* surface, int width, int height) {
    QueryNativeWindowSize(surface, width, height);
    const int next_w = width > 0 ? width : window_width;
    const int next_h = height > 0 ? height : window_height;
    if (surface == host_window && next_w == window_width && next_h == window_height) {
        return false;
    }

    StopPresenting();
    if (surface != host_window) {
        if (pending_window) {
            OH_NativeWindow_NativeObjectUnreference(pending_window);
        }
        pending_window = surface;
        if (pending_window) {
            OH_NativeWindow_NativeObjectReference(pending_window);
        }
        surface_rebind_pending.store(true, std::memory_order_release);
    }

    UpdateFramebufferSize(next_w, next_h);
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

EmuWindow_OHOS_Vulkan::EmuWindow_OHOS_Vulkan(OHNativeWindow* surface, int width, int height)
    : EmuWindow_OHOS{surface, width, height} {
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
    if (surface_rebind_pending.exchange(false, std::memory_order_acq_rel)) {
        ReleaseHostWindow();
        host_window = std::exchange(pending_window, nullptr);
        window_info.render_surface = host_window;
    }
}

std::unique_ptr<Frontend::GraphicsContext> EmuWindow_OHOS_Vulkan::CreateSharedContext() const {
    return std::make_unique<GraphicsContext_OHOS_Vulkan>();
}

// ============================================================================
// OpenGL ES 3.2 Backend Window (EGL + OHNativeWindow)
// ============================================================================

EmuWindow_OHOS_GLES::EmuWindow_OHOS_GLES(Core::System& system, OHNativeWindow* surface, int width,
                                         int height)
    : EmuWindow_OHOS{surface, width, height}, system_{system} {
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
        UpdateFramebufferSize(surf_w, surf_h);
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
    return std::make_unique<SharedContext_OHOS_GLES>(egl_display, egl_config, egl_context);
}

void EmuWindow_OHOS_GLES::PollEvents() {
    if (surface_rebind_pending.exchange(false, std::memory_order_acq_rel)) {
        DestroyWindowSurface();
        ReleaseHostWindow();
        host_window = std::exchange(pending_window, nullptr);
        window_info.render_surface = host_window;
        if (host_window) {
            CreateWindowSurface();
            presenting_state.store(PresentingState::Initial, std::memory_order_release);
        }
    }

    {
        std::scoped_lock lock{frame_mutex_};
        frame_ready_ = true;
    }
    frame_cv_.notify_one();
}

bool EmuWindow_OHOS_GLES::WaitForFrame(std::chrono::milliseconds timeout) {
    std::unique_lock lock{frame_mutex_};
    frame_cv_.wait_for(lock, timeout, [this] {
        return frame_ready_ ||
               presenting_state.load(std::memory_order_acquire) == PresentingState::Stopped;
    });
    return std::exchange(frame_ready_, false);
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

void EmuWindow_OHOS_GLES::TryPresenting() {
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
