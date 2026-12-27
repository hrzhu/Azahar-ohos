// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>

#include <EGL/egl.h>
#include <native_window/external_window.h>

#include "core/frontend/emu_window.h"

namespace Core {
class System;
}

namespace AzaharOhos {

/// Dual-screen mobile layout presets (PRD FR-04)
enum class ScreenLayoutMode : int32_t {
    Auto = 0,                  ///< Portrait -> PortraitStacked; Landscape -> LandscapeSideBySide
    PortraitStacked = 1,       ///< Top & bottom screens stacked vertically inside safe area
    LandscapeSideBySide = 2,   ///< Large primary screen + smaller secondary screen side-by-side
    LandscapeSingleScreen = 3, ///< Single focused screen (use swapScreen to toggle top/bottom)
};

struct SafeAreaInsets {
    int32_t top{0};
    int32_t bottom{0};
    int32_t left{0};
    int32_t right{0};
};

struct ScreenLayoutConfig {
    ScreenLayoutMode mode{ScreenLayoutMode::Auto};
    bool swap_screen{false};
    SafeAreaInsets safe_area{};
};

struct ScreenRectMetrics {
    int32_t left{0};
    int32_t top{0};
    int32_t width{0};
    int32_t height{0};
    bool visible{false};
};

struct ScreenLayoutMetrics {
    int32_t surface_width{0};
    int32_t surface_height{0};
    int32_t layout_mode{static_cast<int32_t>(ScreenLayoutMode::Auto)};
    int32_t effective_mode{static_cast<int32_t>(ScreenLayoutMode::PortraitStacked)};
    bool swap_screen{false};
    SafeAreaInsets safe_area{};
    ScreenRectMetrics top_screen{};
    ScreenRectMetrics bottom_screen{};
};

/// Computes pixel-accurate 3DS dual-screen FramebufferLayout inside the safe area of an XComponent
Layout::FramebufferLayout ComputeOhosFramebufferLayout(int32_t surface_width,
                                                       int32_t surface_height,
                                                       const ScreenLayoutConfig& config,
                                                       ScreenLayoutMode* out_effective_mode = nullptr);

/// Converts a FramebufferLayout and config into ArkTS-facing pixel metrics
ScreenLayoutMetrics BuildScreenLayoutMetrics(const Layout::FramebufferLayout& layout,
                                             const ScreenLayoutConfig& config,
                                             ScreenLayoutMode effective_mode);

class EmuWindow_OHOS : public Frontend::EmuWindow {
public:
    EmuWindow_OHOS(OHNativeWindow* surface, int width, int height,
                   const ScreenLayoutConfig& initial_layout);
    ~EmuWindow_OHOS() override;

    virtual bool IsValid() const {
        return host_window != nullptr;
    }

    /// Updates surface handle and/or pixel dimensions from UI thread (caller holds surface_mutex)
    bool OnSurfaceChanged(OHNativeWindow* surface, int width, int height,
                          const ScreenLayoutConfig& layout_config, bool apply_immediately = true);

    /// Thread-safe runtime layout preset / safe-area update (never tears active draw)
    void SetLayoutConfig(const ScreenLayoutConfig& layout_config, bool apply_immediately);

    /// Returns the latest computed FramebufferLayout (thread-safe snapshot)
    Layout::FramebufferLayout GetLatestLayoutSnapshot() const;

    void MakeCurrent() override;
    void DoneCurrent() override;

    /// Returns true if a surface handle swap is queued for the presenting thread
    bool HasPendingSurfaceRebind() const noexcept {
        return surface_rebind_pending.load(std::memory_order_acquire);
    }

    virtual void ProcessPendingSurfaceRebind() {}
    virtual void TryPresenting() {}
    virtual bool WaitForFrame(std::chrono::milliseconds /*timeout*/) {
        return false;
    }
    virtual void DonePresenting() {}
    virtual void StopPresenting() {}

protected:
    void RecomputeLayout(int width, int height, const ScreenLayoutConfig& config,
                         bool apply_immediately);
    void CommitPendingLayout();
    void ReleaseHostWindow();

    OHNativeWindow* host_window{nullptr};
    OHNativeWindow* pending_window{nullptr};
    std::atomic<bool> surface_rebind_pending{false};

    int window_width{800};
    int window_height{960};

    mutable std::mutex layout_mutex_;
    ScreenLayoutConfig layout_config_{};
    Layout::FramebufferLayout pending_layout_{};
    std::atomic<bool> layout_dirty_{false};

    std::unique_ptr<Frontend::GraphicsContext> core_context;
};

class EmuWindow_OHOS_Vulkan final : public EmuWindow_OHOS {
public:
    EmuWindow_OHOS_Vulkan(OHNativeWindow* surface, int width, int height,
                          const ScreenLayoutConfig& initial_layout);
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
    EmuWindow_OHOS_GLES(Core::System& system, OHNativeWindow* surface, int width, int height,
                        const ScreenLayoutConfig& initial_layout);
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

    void ProcessPendingSurfaceRebind() override;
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
