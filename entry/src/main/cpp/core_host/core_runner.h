// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#include <native_window/external_window.h>
#include <rawfile/raw_file_manager.h>

namespace AzaharOhos {

enum class RunnerState : int32_t {
    Idle = 0,
    Starting = 1,
    Running = 2,
    Stopping = 3,
    Stopped = 4,
    Error = 5,
};

enum class GraphicsBackend : int32_t {
    OpenGLES = 1,
    Vulkan = 2,
};

struct RuntimeStats {
    int32_t state{static_cast<int32_t>(RunnerState::Idle)};
    int32_t backend{static_cast<int32_t>(GraphicsBackend::Vulkan)};
    bool surface_ready{false};
    int32_t surface_width{0};
    int32_t surface_height{0};
    double system_fps{0.0};
    double game_fps{0.0};
    double emulation_speed{0.0};
    uint64_t total_frames{0};
    std::string status_text;
    std::string last_error;
};

class EmuWindow_OHOS;

class CoreRunner {
public:
    static CoreRunner& GetInstance();

    /// Initializes sandbox directories (<filesDir>/azahar and <filesDir>/roms), starts Common::Log,
    /// extracts rawfile/test.3dsx if bundled, and returns a default .3dsx smoke path.
    std::string InitializeEnvironment(const std::string& files_dir,
                                      NativeResourceManager* res_mgr = nullptr);

    /// Scans <filesDir>/roms for any .3dsx/.cci file or falls back to <filesDir>/roms/test.3dsx.
    std::string ResolveDefaultRomPath() const;

    /// Lists all .3dsx and .cci files (case-insensitive) under <filesDir>/roms sorted by filename.
    std::vector<std::string> ListRomFiles() const;

    /// XComponent surface lifecycle hooks (from XComponentController)
    bool OnSurfaceCreated(const std::string& surface_id_str, int32_t width, int32_t height);
    void OnSurfaceChanged(const std::string& surface_id_str, int32_t width, int32_t height);
    void OnSurfaceDestroyed(const std::string& surface_id_str);

    /// Selects Vulkan (2, default) or OpenGL ES 3.2 (1). Must be stopped before switching.
    bool SetGraphicsBackend(GraphicsBackend backend);
    GraphicsBackend GetGraphicsBackend() const;

    /// Runtime OHAudio mute & pause controls
    void SetAudioMuted(bool muted);
    bool IsAudioMuted() const;
    void SetAudioPaused(bool paused);
    bool IsAudioPaused() const;

    /// Starts or stops the dedicated emulation thread for a single .3dsx file.
    bool Start(const std::string& rom_path);
    void Stop();

    RuntimeStats GetRuntimeStats() const;

private:
    CoreRunner() = default;
    ~CoreRunner();
    CoreRunner(const CoreRunner&) = delete;
    CoreRunner& operator=(const CoreRunner&) = delete;

    void ApplyPhase1Settings(GraphicsBackend backend);
    void EmulationThreadMain(std::string rom_path, GraphicsBackend backend);
    void PresentThreadMain();
    void SetStatus(RunnerState state, const std::string& text, const std::string& error = "");

    mutable std::mutex state_mutex_;
    std::string files_dir_;
    std::string roms_dir_;
    std::string user_dir_;
    bool env_initialized_{false};

    mutable std::recursive_mutex surface_mutex_;
    OHNativeWindow* native_window_{nullptr};
    std::string active_surface_id_;
    int32_t surface_width_{0};
    int32_t surface_height_{0};

    std::atomic<GraphicsBackend> selected_backend_{GraphicsBackend::Vulkan};
    std::atomic<RunnerState> state_{RunnerState::Idle};
    std::atomic<bool> stop_requested_{false};
    std::atomic<bool> present_stop_{false};

    std::atomic<double> system_fps_{0.0};
    std::atomic<double> game_fps_{0.0};
    std::atomic<double> emulation_speed_{0.0};
    std::atomic<uint64_t> total_frames_{0};

    std::string status_text_{"未启动（等待 Surface 与 .3dsx）"};
    std::string last_error_;

    std::unique_ptr<EmuWindow_OHOS> window_;
    std::thread emu_thread_;
    std::thread present_thread_;
};

} // namespace AzaharOhos
