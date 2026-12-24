// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <memory>
#include <mutex>

#include <EGL/egl.h>
#include <native_window/external_window.h>

#include "core/frontend/emu_window.h"

namespace Core {
class System;
}

namespace AzaharOhos {

class EmuWindow_OHOS : public Frontend::EmuWindow {
public:
    EmuWindow_OHOS(OHNativeWindow* surface, int width, int height);
    ~EmuWindow_OHOS() override;

    virtual bool IsValid() const {
        return host_window != nullptr;
    }

    /// Updates surface handle and/or pixel dimensions from UI thread (caller holds surface_mutex)
    bool OnSurfaceChanged(OHNativeWindow* surface, int width, int height);

    void MakeCurrent() override;
    void DoneCurrent() override;

    virtual void TryPresenting() {}
    virtual bool WaitForFrame(std::chrono::milliseconds /*timeout*/) {
        return false;
    }
    virtual void DonePresenting() {}
    virtual void StopPresenting() {}

protected:
    void UpdateFramebufferSize(int width, int height);
    void ReleaseHostWindow();

    OHNativeWindow* host_window{nullptr};
    OHNativeWindow* pending_window{nullptr};
    std::atomic<bool> surface_rebind_pending{false};

    int window_width{800};
    int window_height{960};

    std::unique_ptr<Frontend::GraphicsContext> core_context;
};

class EmuWindow_OHOS_Vulkan final : public EmuWindow_OHOS {
public:
    EmuWindow_OHOS_Vulkan(OHNativeWindow* surface, int width, int height);
    ~EmuWindow_OHOS_Vulkan() override = default;

    bool IsValid() const override {
        return initialized_ && host_window != nullptr;
    }

    void PollEvents() override;
    std::unique_ptr<Frontend::GraphicsContext> CreateSharedContext() const override;

private:
    bool initialized_{false};
};

class EmuWindow_OHOS_GLES final : public EmuWindow_OHOS {
public:
    EmuWindow_OHOS_GLES(Core::System& system, OHNativeWindow* surface, int width, int height);
    ~EmuWindow_OHOS_GLES() override;

    bool IsGLES() override {
        return true;
    }

    bool IsValid() const override {
        return initialized_ && egl_display != EGL_NO_DISPLAY && egl_context != EGL_NO_CONTEXT &&
               egl_surface != EGL_NO_SURFACE;
    }

    void PollEvents() override;
    std::unique_ptr<Frontend::GraphicsContext> CreateSharedContext() const override;

    void TryPresenting() override;
    bool WaitForFrame(std::chrono::milliseconds timeout) override;
    void DonePresenting() override;
    void StopPresenting() override;

private:
    bool CreateWindowSurface();
    void DestroyWindowSurface();
    void DestroyContext();

    Core::System& system_;
    EGLDisplay egl_display{EGL_NO_DISPLAY};
    EGLConfig egl_config{nullptr};
    EGLSurface egl_surface{EGL_NO_SURFACE};
    EGLContext egl_context{EGL_NO_CONTEXT};

    enum class PresentingState {
        Initial,
        Running,
        Stopped,
    };
    std::atomic<PresentingState> presenting_state{PresentingState::Initial};
    bool surface_current_{false};
    bool initialized_{false};

    std::mutex frame_mutex_;
    std::condition_variable frame_cv_;
    bool frame_ready_{false};
};

} // namespace AzaharOhos
