// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <native_window/external_window.h>
#include <rawfile/raw_file_manager.h>

#include "core_host/ohos_window.h"
#include "core_host/rom_loader_info.h"
#include "input/ohos_gamepad.h"
#include "input/ohos_input.h"

namespace AzaharOhos {

/// Clean 4-state emulation thread state machine
enum class RunnerState : int32_t {
    Idle = 0,
    Running = 1,
    Paused = 2,
    Stopping = 3,
};

enum class GraphicsBackend : int32_t {
    OpenGLES = 1,
    Vulkan = 2,
};

struct SaveDirectories {
    std::string user_dir;
    std::string sdmc_dir;
    std::string nand_dir;
    std::string states_dir;
    std::string log_dir;
};

struct DirectoryProbeResult {
    bool ok{false};
    int32_t errno_code{0};
    std::string stage;
    std::string message;
};

constexpr int32_t kMinSaveStateSlot = 1;
constexpr int32_t kMaxSaveStateSlot = 2;

enum class SaveStateErrorCode : int32_t {
    Success = 0,
    InvalidSlot = 1,
    NotRunning = 2,
    SlotNotFound = 3,
    BuildMismatch = 4,
    AsyncPendingTimeout = 5,
    Busy = 6,
    IoError = 7,
    InternalError = 8,
};

struct SaveStateResult {
    bool ok{false};
    SaveStateErrorCode code{SaveStateErrorCode::Success};
    std::string message;
};

struct SaveStateSlotInfo {
    int32_t slot{0};
    bool exists{false};
    int64_t timestamp_ms{0};
    std::string status{"empty"}; // "empty" | "ok" | "outdated"
};

struct CheatEntryInfo {
    int32_t index{0};
    std::string name;
    std::string code;
    std::string comments;
    bool enabled{false};
};

struct RuntimeStats {
    int32_t state{static_cast<int32_t>(RunnerState::Idle)};
    int32_t backend{static_cast<int32_t>(GraphicsBackend::Vulkan)};
    bool audio_muted{false};
    bool surface_ready{false};
    int32_t surface_width{0};
    int32_t surface_height{0};
    double system_fps{0.0};
    double game_fps{0.0};
    double emulation_speed{0.0};
    uint64_t total_frames{0};
    std::string status_text;
    int32_t last_error_code{static_cast<int32_t>(LaunchErrorCode::Success)};
    std::string last_error;
    int32_t gamepad_connected_count{0};
    std::string active_gamepad_name;
    int64_t last_gamepad_input_ms{0};
};

class EmuWindow_OHOS;

class CoreRunner {
public:
    static CoreRunner& GetInstance();

    /// Initializes user directories (either validated `user_dir_override` or sandbox fallback
    /// `<filesDir>/surong/` plus `<filesDir>/roms`), starts Common::Log (`surong_log.txt`),
    /// extracts rawfile/test.3dsx if bundled, and returns a default test ROM path.
    std::string InitializeEnvironment(const std::string& files_dir,
                                      NativeResourceManager* res_mgr = nullptr,
                                      const std::string& user_dir_override = "");

    /// Verifies native POSIX read/write/mkdir/rename/opendir/unlink capability on `dir_path`.
    DirectoryProbeResult ProbeDirectoryWritable(const std::string& dir_path) const;

    /// Switches the active user directory while idle, updating all FileUtil::UserPath entries and
    /// reopening the log file backend into the new `log/` directory.
    bool SwitchUserDirectory(const std::string& new_user_dir, std::string& out_error);

    /// Returns resolved paths for userDir, sdmcDir, nandDir, statesDir, and logDir.
    SaveDirectories GetSaveDirectories() const;

    /// Scans <filesDir>/roms for any .3ds/.cci/.zcci/.cxi/.zcxi/.3dsx/.z3dsx file or falls back to
    /// test.3dsx.
    std::string ResolveDefaultRomPath() const;

    /// Lists all .3ds/.cci/.zcci/.cxi/.zcxi/.3dsx/.z3dsx files (case-insensitive) under
    /// <filesDir>/roms.
    std::vector<std::string> ListRomFiles() const;

    /// XComponent surface lifecycle hooks (from XComponentController)
    bool OnSurfaceCreated(const std::string& surface_id_str, int32_t width, int32_t height);
    void OnSurfaceChanged(const std::string& surface_id_str, int32_t width, int32_t height);
    void OnSurfaceDestroyed(const std::string& surface_id_str);

    /// Selects Vulkan (2, default) or OpenGL ES 3.2 (1). Stops active session cleanly if running.
    bool SetGraphicsBackend(GraphicsBackend backend);
    GraphicsBackend GetGraphicsBackend() const;

    /// Runtime OHAudio mute & pause controls
    void SetAudioMuted(bool muted);
    bool IsAudioMuted() const;
    void SetAudioPaused(bool paused);
    bool IsAudioPaused() const;

    /// Async shader compilation preference (Vulkan only; forced off on GLES).
    /// Applied by ApplyCoreSettings() at the next Start/Restart, not hot-applied.
    void SetAsyncShaderCompilation(bool enabled);
    bool GetAsyncShaderCompilation() const;

    /// Internal resolution scaling factor (1 or 2, default 1).
    /// Applied by ApplyCoreSettings() at the next Start/Restart.
    void SetResolutionFactor(int32_t factor);
    int32_t GetResolutionFactor() const;

    /// Frame limiter toggle (default true -> 100%, false -> 0% unlimited).
    /// Applied by ApplyCoreSettings() and also synced to Settings::values.frame_limit.
    void SetFrameLimitEnabled(bool enabled);
    bool GetFrameLimitEnabled() const;

    /// SPIR-V shader generation, SPIR-V optimizer bypass & disk shader cache toggles.
    /// Default ON; applied by ApplyCoreSettings() at the next Start/Restart.
    void SetSpirvShaderGen(bool enabled);
    bool GetSpirvShaderGen() const;
    void SetDisableSpirvOptimizer(bool enabled);
    bool GetDisableSpirvOptimizer() const;
    void SetUseDiskShaderCache(bool enabled);
    bool GetUseDiskShaderCache() const;

    /// 3DS emulated hardware region (-1 = Auto-Select, 0..6 = JPN/USA/EUR/AUS/CHN/KOR/TWN).
    /// Applied by ApplyCoreSettings() at the next Start/Restart.
    void SetRegionValue(int32_t region);
    int32_t GetRegionValue() const;

    /// Apply region-free SMDH patch to installed applications (default true).
    /// Applied by ApplyCoreSettings() at the next Start/Restart.
    void SetApplyRegionFreePatch(bool enabled);
    bool GetApplyRegionFreePatch() const;

    /// 3DS NAND System Config Savegame (Service::CFG) country & language accessors.
    /// Read/write the active NANDDir directly (no cached CFG module) so directory switches stay
    /// in sync. Mutations require an initialized environment and Idle state.
    int32_t GetSystemLanguage() const;
    bool SetSystemLanguage(int32_t language);
    int32_t GetSystemCountryCode() const;
    bool SetSystemCountryCode(int32_t country_code);
    /// Returns mismatch bitmask: bit 0 = country invalid for `region`, bit 1 = invalid for
    /// SecureInfo_A console region. Returns 0 when compatible or Auto-Select with no SecureInfo_A.
    int32_t GetCountryCompatibility(int32_t region) const;

    /// Emulation lifecycle controls (thread-safe)
    bool Start(const std::string& rom_path);
    LaunchResult StartWithPath(const std::string& rom_path);
    LaunchResult StartWithFd(int fd, const std::string& file_name);
    bool Pause();
    bool Resume();
    LaunchResult Restart();
    /// Non-blocking stop/cancel signal (safe to invoke on UI thread even while booting)
    void RequestStop();
    void Stop();

    /// Stage UIAbility foreground/background hooks
    void OnAppBackground();
    void OnAppForeground();

    /// Virtual input, simulated blow & bottom-screen touch controls (thread-safe)
    void SetVirtualButton(Button3DS button, bool pressed);
    void SetVirtualAnalog(Analog3DS analog, float x, float y);
    void SetMicBlowing(bool active);
    void ResetAllInputs();
    bool TouchDown(float x, float y);
    bool TouchMove(float x, float y);
    void TouchUp();

    /// Dual-screen layout & safe-area controls (thread-safe hot update)
    ScreenLayoutMetrics SetScreenLayout(ScreenLayoutMode mode, bool swap_screen,
                                        const SafeAreaInsets& safe_area);
    ScreenLayoutMetrics SetSafeAreaInsets(const SafeAreaInsets& safe_area);
    ScreenLayoutMetrics GetScreenLayoutMetrics() const;

    /// Physical gamepad status & runtime button mapping
    GamepadStatus GetGamepadStatus() const;
    GamepadLastKeyEvent GetLastPressedGamepadKey() const;
    void DispatchGamepadKeyEvent(int32_t key_code, bool pressed);
    bool SetGamepadButtonMapping(int32_t physical_key_code, int32_t button_3ds);
    std::vector<GamepadButtonBinding> GetGamepadButtonMapping() const;
    void ResetGamepadMapping();
    void SetSwitchProFixEnabled(bool enabled);
    bool IsSwitchProFixEnabled() const;

    /// Thread-safe 2-slot Save States (works safely in both Running and Paused states)
    SaveStateResult SaveState(int32_t slot);
    SaveStateResult LoadState(int32_t slot);
    bool DeleteSaveState(int32_t slot);
    std::vector<SaveStateSlotInfo> ListSaveStates() const;

    /// Active session 16-digit uppercase hex Title ID (empty when idle or title ID is 0)
    std::string GetActiveTitleId() const;

    /// Thread-safe runtime CheatEngine accessors (persist automatically to cheats/<TitleID>.txt)
    std::vector<CheatEntryInfo> GetCheats() const;
    bool SetCheatEnabled(int32_t index, bool enabled);
    bool SetAllCheatsEnabled(bool enabled);
    int32_t AddCheat(const std::string& name, const std::string& code,
                     const std::string& comments, bool enabled);
    bool UpdateCheat(int32_t index, const std::string& name, const std::string& code,
                     const std::string& comments, bool enabled);
    bool RemoveCheat(int32_t index);

    RuntimeStats GetRuntimeStats() const;

    /// Exclusive non-emulation tasks (e.g. CIA install). Fails while a session is active; while
    /// held, Start* calls are rejected with BusyOrInvalidState.
    bool TryBeginExclusiveTask();
    void EndExclusiveTask();
    bool IsExclusiveTaskActive() const;

private:
    CoreRunner() = default;
    ~CoreRunner();
    CoreRunner(const CoreRunner&) = delete;
    CoreRunner& operator=(const CoreRunner&) = delete;

    LaunchResult StartInternalLocked(std::unique_lock<std::mutex>& ctrl_lock,
                                     const std::string& rom_source,
                                     const std::string& display_name, int owned_fd);
    void WaitForBootEndLocked(std::unique_lock<std::mutex>& ctrl_lock);
    void StopLocked(bool release_rom_source);
    void ReleaseOwnedFdLocked();
    bool IsPauseRequested() const noexcept;

    enum class SaveStateOp : int32_t {
        None = 0,
        Save = 1,
        Load = 2,
    };

    struct PendingSaveStateTask {
        SaveStateOp op{SaveStateOp::None};
        uint32_t slot{0};
        uint64_t request_id{0};
        bool in_progress{false};
        bool completed{true};
        std::chrono::steady_clock::time_point enqueued_at{};
        SaveStateResult result{};
    };

    SaveStateResult ExecuteSaveStateRequest(SaveStateOp op, int32_t slot);
    void ProcessPendingSaveStateOnEmuThread();
    void CancelPendingSaveStateLocked(const std::string& reason, bool force_in_progress = false);
    static std::string BuildSaveStatePath(uint64_t title_id, uint32_t slot);

    void ApplyCoreSettings(GraphicsBackend backend);
    void UpdateCachedLayoutLocked();
    void EmulationThreadMain(std::string rom_source, std::string display_name,
                             GraphicsBackend backend);
    void PresentThreadMain();
    void SetStatus(RunnerState state, const std::string& text,
                   LaunchErrorCode err_code = LaunchErrorCode::Success,
                   const std::string& error = "");

    // Top-level lifecycle serialization lock (never acquired by EmulationThreadMain/PresentThread;
    // released while StartInternalLocked waits on boot_cv_ so UI callbacks never block on load).
    mutable std::mutex control_mutex_;
    std::condition_variable control_cv_;
    bool boot_in_progress_{false};
    std::atomic<bool> boot_in_progress_atomic_{false};
    std::string active_rom_source_;
    std::string active_display_name_;
    int active_owned_fd_{-1};

    // Boot synchronization latch between StartInternalLocked and EmulationThreadMain
    std::mutex boot_mutex_;
    std::condition_variable boot_cv_;
    bool boot_done_{false};
    LaunchResult boot_result_{};

    // Pause / Resume & SaveState task synchronization
    mutable std::mutex pause_mutex_;
    std::condition_variable pause_cv_;
    std::condition_variable savestate_cv_;
    PendingSaveStateTask pending_savestate_{};
    uint64_t next_savestate_request_id_{1};
    std::atomic<bool> user_paused_{false};
    std::atomic<bool> bg_paused_{false};
    std::atomic<bool> session_loaded_{false};
    std::atomic<uint64_t> active_title_id_{0};

    // Leaf lock guarding paths and human-readable status/error strings
    mutable std::mutex state_mutex_;
    // Serializes runtime CheatEngine mutations and teardown synchronization
    mutable std::mutex cheats_api_mutex_;
    std::string files_dir_;
    std::string roms_dir_;
    std::string user_dir_;
    bool env_initialized_{false};

    mutable std::recursive_mutex surface_mutex_;
    OHNativeWindow* native_window_{nullptr};
    std::string active_surface_id_;
    int32_t surface_width_{0};
    int32_t surface_height_{0};
    // Lock-free mirror of surface readiness/dimensions for GetRuntimeStats() polling
    std::atomic<bool> cached_surface_ready_{false};
    std::atomic<int32_t> cached_surface_width_{0};
    std::atomic<int32_t> cached_surface_height_{0};
    ScreenLayoutConfig layout_config_{};
    Layout::FramebufferLayout cached_layout_{};
    ScreenLayoutMode cached_effective_mode_{ScreenLayoutMode::PortraitStacked};

    std::atomic<GraphicsBackend> selected_backend_{GraphicsBackend::Vulkan};
    std::atomic<bool> async_shader_compilation_{false};
    std::atomic<int32_t> resolution_factor_{1};
    std::atomic<bool> frame_limit_enabled_{true};
    std::atomic<bool> frame_limit_dirty_{false};
    std::atomic<bool> spirv_shader_gen_{true};
    std::atomic<bool> disable_spirv_optimizer_{true};
    std::atomic<bool> use_disk_shader_cache_{true};
    std::atomic<int32_t> region_value_{-1};
    std::atomic<bool> apply_region_free_patch_{true};
    std::atomic<RunnerState> state_{RunnerState::Idle};
    std::atomic<bool> emu_thread_active_{false};
    std::atomic<bool> stop_requested_{false};
    std::atomic<bool> exclusive_task_active_{false};
    std::atomic<bool> present_stop_{false};

    std::atomic<double> system_fps_{0.0};
    std::atomic<double> game_fps_{0.0};
    std::atomic<double> emulation_speed_{0.0};
    std::atomic<uint64_t> total_frames_{0};

    std::string status_text_{"空闲（等待 Surface 与 ROM）"};
    LaunchErrorCode last_error_code_{LaunchErrorCode::Success};
    std::string last_error_;

    std::unique_ptr<EmuWindow_OHOS> window_;
    std::thread emu_thread_;
    std::thread present_thread_;
};

} // namespace AzaharOhos
