// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "core_host/core_runner.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <filesystem>
#include <fstream>
#include <vector>

#include <hilog/log.h>

#include "audio/ohaudio_sink.h"
#include "audio_core/input_details.h"
#include "audio_core/sink_details.h"
#include "common/file_util.h"
#include "common/logging/backend.h"
#include "common/logging/filter.h"
#include "common/logging/log.h"
#include "common/scope_exit.h"
#include "common/settings.h"
#include "common/thread.h"
#include "core/core.h"
#include "core/frontend/applets/default_applets.h"
#include "core/hle/service/service.h"
#include "core/loader/loader.h"
#include "core/perf_stats.h"
#include "core_host/ohos_window.h"
#include "input_common/main.h"
#include "video_core/gpu.h"
#include "video_core/rasterizer_interface.h"
#include "video_core/renderer_base.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD001
#define LOG_TAG "AzaharSmoke"

namespace AzaharOhos {

namespace {

const char* BackendDisplayName(GraphicsBackend backend) {
    return backend == GraphicsBackend::Vulkan ? "Vulkan" : "OpenGL ES 3.2";
}

const char* LoaderResultToMessage(Core::System::ResultStatus status) {
    switch (status) {
    case Core::System::ResultStatus::Success:
        return "Success";
    case Core::System::ResultStatus::ErrorGetLoader:
        return "无法识别 ROM 加载器（请确认路径存在且为有效 .3dsx / .cci 文件）";
    case Core::System::ResultStatus::ErrorLoader_ErrorEncrypted:
        return "文件已加密（Phase 1 仅支持未加密 .3dsx / .cci 文件）";
    case Core::System::ResultStatus::ErrorLoader_ErrorInvalidFormat:
        return "无效的 ROM 格式（请使用合法未加密 .3dsx / .cci 文件）";
    case Core::System::ResultStatus::ErrorSystemFiles:
        return "缺少系统文件";
    case Core::System::ResultStatus::ErrorShaderCacheCrash:
        return "着色器缓存加载崩溃（可尝试切换图形后端）";
    case Core::System::ResultStatus::ErrorN3DSApplication:
        return "该程序仅支持 New 3DS 模式";
    default:
        return "模拟器核心初始化或运行异常";
    }
}

void TryExtractBundledRawfile(NativeResourceManager* res_mgr, const std::string& rawfile_name,
                              const std::string& dest_path) {
    if (!res_mgr || FileUtil::Exists(dest_path)) {
        return;
    }
    RawFile* raw_file = OH_ResourceManager_OpenRawFile(res_mgr, rawfile_name.c_str());
    if (!raw_file) {
        return;
    }
    SCOPE_EXIT({ OH_ResourceManager_CloseRawFile(raw_file); });

    const long size = OH_ResourceManager_GetRawFileSize(raw_file);
    if (size <= 0) {
        return;
    }

    std::ofstream out(dest_path, std::ios::binary | std::ios::trunc);
    if (!out.is_open()) {
        return;
    }

    std::vector<char> buffer(64 * 1024);
    long remaining = size;
    while (remaining > 0) {
        const int chunk = static_cast<int>(
            std::min<long>(remaining, static_cast<long>(buffer.size())));
        const int read_bytes = OH_ResourceManager_ReadRawFile(raw_file, buffer.data(), chunk);
        if (read_bytes <= 0) {
            break;
        }
        out.write(buffer.data(), read_bytes);
        remaining -= read_bytes;
    }
    out.close();
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Extracted bundled rawfile/%{public}s -> %{public}s (%{public}ld bytes)",
                 rawfile_name.c_str(), dest_path.c_str(), size);
}

} // namespace

CoreRunner& CoreRunner::GetInstance() {
    static CoreRunner instance;
    return instance;
}

CoreRunner::~CoreRunner() {
    Stop();
    std::scoped_lock lock(surface_mutex_);
    if (native_window_) {
        OH_NativeWindow_DestroyNativeWindow(native_window_);
        native_window_ = nullptr;
    }
}

std::string CoreRunner::InitializeEnvironment(const std::string& files_dir,
                                              NativeResourceManager* res_mgr) {
    {
        std::scoped_lock lock(state_mutex_);
        files_dir_ = files_dir;
        if (!files_dir_.empty() && files_dir_.back() == '/') {
            files_dir_.pop_back();
        }
        user_dir_ = files_dir_ + "/azahar/";
        roms_dir_ = files_dir_ + "/roms/";

        (void)FileUtil::CreateFullPath(user_dir_);
        (void)FileUtil::CreateFullPath(roms_dir_);

        if (!env_initialized_) {
            FileUtil::SetUserPath(user_dir_);
            Settings::values.log_filter.SetValue("*:Info");
            Common::Log::Initialize();
            Common::Log::Start();
            Common::Log::Filter filter;
            filter.ParseFilterString(Settings::values.log_filter.GetValue());
            Common::Log::SetGlobalFilter(filter);
            env_initialized_ = true;
        }
    }

    const std::string default_test_rom = roms_dir_ + "test.3dsx";
    TryExtractBundledRawfile(res_mgr, "test.3dsx", default_test_rom);

    const std::string resolved = ResolveDefaultRomPath();
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Environment initialized: userDir=%{public}s romsDir=%{public}s defaultRom=%{public}s",
                 user_dir_.c_str(), roms_dir_.c_str(), resolved.c_str());
    return resolved;
}

std::vector<std::string> CoreRunner::ListRomFiles() const {
    std::string roms_dir_copy;
    {
        std::scoped_lock lock(state_mutex_);
        roms_dir_copy = roms_dir_;
    }

    std::vector<std::string> roms;
    if (roms_dir_copy.empty()) {
        return roms;
    }

    std::error_code ec;
    for (const auto& entry : std::filesystem::directory_iterator(roms_dir_copy, ec)) {
        if (ec) {
            break;
        }
        if (!entry.is_regular_file(ec)) {
            continue;
        }
        std::string ext = entry.path().extension().string();
        std::transform(ext.begin(), ext.end(), ext.begin(),
                       [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
        if (ext == ".3dsx" || ext == ".cci") {
            roms.push_back(entry.path().string());
        }
    }

    std::sort(roms.begin(), roms.end(), [](const std::string& a, const std::string& b) {
        return std::filesystem::path(a).filename().string() <
               std::filesystem::path(b).filename().string();
    });
    return roms;
}

std::string CoreRunner::ResolveDefaultRomPath() const {
    std::string roms_dir_copy;
    {
        std::scoped_lock lock(state_mutex_);
        roms_dir_copy = roms_dir_;
    }
    if (roms_dir_copy.empty()) {
        return "/data/storage/el2/base/haps/entry/files/roms/test.3dsx";
    }

    const std::string preferred = roms_dir_copy + "test.3dsx";
    if (FileUtil::Exists(preferred)) {
        return preferred;
    }

    const auto roms = ListRomFiles();
    if (!roms.empty()) {
        return roms.front();
    }
    return preferred;
}

bool CoreRunner::OnSurfaceCreated(const std::string& surface_id_str, int32_t width,
                                  int32_t height) {
    uint64_t surface_id = 0;
    try {
        surface_id = std::stoull(surface_id_str);
    } catch (const std::exception&) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "Invalid XComponent surfaceId: %{public}s", surface_id_str.c_str());
        return false;
    }

    OHNativeWindow* created_window = nullptr;
    const int32_t ret = OH_NativeWindow_CreateNativeWindowFromSurfaceId(surface_id, &created_window);
    if (ret != 0 || !created_window) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "OH_NativeWindow_CreateNativeWindowFromSurfaceId failed: ret=%{public}d", ret);
        return false;
    }

    {
        std::scoped_lock lock(surface_mutex_);
        if (native_window_) {
            OH_NativeWindow_DestroyNativeWindow(native_window_);
        }
        native_window_ = created_window;
        active_surface_id_ = surface_id_str;
        surface_width_ = width;
        surface_height_ = height;

        if (window_) {
            const bool changed = window_->OnSurfaceChanged(native_window_, width, height);
            auto& system = Core::System::GetInstance();
            if (changed && system.IsPoweredOn()) {
                system.GPU().Renderer().NotifySurfaceChanged(false);
            }
        }
    }

    const auto current_state = state_.load(std::memory_order_acquire);
    if (current_state == RunnerState::Idle || current_state == RunnerState::Stopped) {
        SetStatus(current_state,
                  std::string("就绪 (") + BackendDisplayName(GetGraphicsBackend()) +
                      ") — XComponent Surface 已就绪");
    }

    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "OnSurfaceCreated: id=%{public}s size=%{public}dx%{public}d backend=%{public}s",
                 surface_id_str.c_str(), width, height,
                 BackendDisplayName(GetGraphicsBackend()));
    return true;
}

void CoreRunner::OnSurfaceChanged(const std::string& surface_id_str, int32_t width,
                                  int32_t height) {
    std::scoped_lock lock(surface_mutex_);
    if (!native_window_ || active_surface_id_ != surface_id_str) {
        return;
    }
    surface_width_ = width;
    surface_height_ = height;

    if (window_) {
        const bool changed = window_->OnSurfaceChanged(native_window_, width, height);
        auto& system = Core::System::GetInstance();
        if (changed && system.IsPoweredOn()) {
            system.GPU().Renderer().NotifySurfaceChanged(false);
        }
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "OnSurfaceChanged: id=%{public}s size=%{public}dx%{public}d",
                 surface_id_str.c_str(), width, height);
}

void CoreRunner::OnSurfaceDestroyed(const std::string& surface_id_str) {
    {
        std::scoped_lock lock(surface_mutex_);
        if (active_surface_id_ != surface_id_str) {
            // Stale surface destroy from a previous backend XComponent after a newer surface was
            // already created; ignore so we don't clobber the active surface.
            OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                         "Ignoring stale OnSurfaceDestroyed for id=%{public}s",
                         surface_id_str.c_str());
            return;
        }
    }

    // Ensure emulation stops before destroying the active surface
    Stop();

    {
        std::scoped_lock lock(surface_mutex_);
        if (native_window_ && active_surface_id_ == surface_id_str) {
            OH_NativeWindow_DestroyNativeWindow(native_window_);
            native_window_ = nullptr;
            active_surface_id_.clear();
            surface_width_ = 0;
            surface_height_ = 0;
        }
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, "OnSurfaceDestroyed: id=%{public}s",
                 surface_id_str.c_str());
}

bool CoreRunner::SetGraphicsBackend(GraphicsBackend backend) {
    const auto cur = state_.load(std::memory_order_acquire);
    if (cur == RunnerState::Starting || cur == RunnerState::Running ||
        cur == RunnerState::Stopping) {
        Stop();
    }
    selected_backend_.store(backend, std::memory_order_release);
    SetStatus(RunnerState::Idle,
              std::string("已切换渲染后端至 ") + BackendDisplayName(backend));
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, "Graphics backend set to %{public}s",
                 BackendDisplayName(backend));
    return true;
}

GraphicsBackend CoreRunner::GetGraphicsBackend() const {
    return selected_backend_.load(std::memory_order_acquire);
}

void CoreRunner::SetAudioMuted(bool muted) {
    AudioCore::OHAudioSink::SetGlobalMuted(muted);
}

bool CoreRunner::IsAudioMuted() const {
    return AudioCore::OHAudioSink::IsGlobalMuted();
}

void CoreRunner::SetAudioPaused(bool paused) {
    AudioCore::OHAudioSink::SetGlobalPaused(paused);
}

bool CoreRunner::IsAudioPaused() const {
    return AudioCore::OHAudioSink::IsGlobalPaused();
}

void CoreRunner::ApplyPhase1Settings(GraphicsBackend backend) {
    // 1. Strict Phase 1 Redline: Zero JIT / FastInterp only
    Settings::values.use_cpu_jit.SetValue(false);
    Settings::values.use_fastinterp.SetValue(true);
    Settings::values.use_shader_jit.SetValue(false);

    // 2. Strict Phase 1 Redline: Lock CECD (and all system modules) to HLE
    Settings::values.enable_required_online_lle_modules.SetValue(false);
    Settings::values.lle_applets.SetValue(false);
    Settings::values.lle_modules.clear();
    for (const auto& service_module : Service::service_module_map) {
        Settings::values.lle_modules.emplace(service_module.name, false);
    }

    // 3. Pure offline & OHAudio low-latency default Sink
    Settings::values.output_type.SetValue(AudioCore::SinkType::OHAudio);
    Settings::values.output_device.SetValue("Auto");
    Settings::values.input_type.SetValue(AudioCore::InputType::Null);
    Settings::values.input_device.SetValue("None");
    Settings::values.audio_emulation.SetValue(Settings::AudioEmulation::HLE);
    Settings::values.enable_audio_stretching.SetValue(false);
    Settings::values.enable_gamemode.SetValue(false);
    Settings::values.use_gdbstub.SetValue(false);
    Settings::values.enable_rpc_server.SetValue(false);
    Settings::values.web_api_url.SetValue("");
    Settings::values.network_token.SetValue("");
    Settings::values.use_artic_base_controller.SetValue(false);

    // 4. Blank cameras & default touch/motion engines
    for (std::size_t i = 0; i < Settings::values.camera_name.size(); ++i) {
        Settings::values.camera_name[i] = "blank";
        Settings::values.camera_config[i].clear();
        Settings::values.camera_flip[i] = 0;
    }
    Settings::values.current_input_profile.touch_device = "engine:emu_window";
    Settings::values.current_input_profile.motion_device =
        "engine:motion_emu,update_period:100,sensitivity:0.01,tilt_clamp:90.0";

    // 5. Dual Graphics Backends (Vulkan default / OpenGL ES 3.2 fallback) & 1x resolution
    if (backend == GraphicsBackend::Vulkan) {
        Settings::values.graphics_api.SetValue(Settings::GraphicsAPI::Vulkan);
        Settings::values.use_gles.SetValue(false);
    } else {
        Settings::values.graphics_api.SetValue(Settings::GraphicsAPI::OpenGL);
        Settings::values.use_gles.SetValue(true);
    }
    Settings::values.resolution_factor.SetValue(1);
    Settings::values.use_hw_shader.SetValue(true);
    Settings::values.shaders_accurate_mul.SetValue(true);
    Settings::values.spirv_shader_gen.SetValue(true);
    Settings::values.disable_spirv_optimizer.SetValue(true);
    Settings::values.async_shader_compilation.SetValue(false);
    Settings::values.async_presentation.SetValue(true);
    Settings::values.use_disk_shader_cache.SetValue(true);
    Settings::values.use_vsync.SetValue(false);
    Settings::values.frame_limit.SetValue(100.0);
    Settings::values.layout_option.SetValue(Settings::LayoutOption::Default);
    Settings::values.portrait_layout_option.SetValue(
        Settings::PortraitLayoutOption::PortraitTopFullWidth);
    Settings::values.render_3d.SetValue(Settings::StereoRenderOption::Off);
}

bool CoreRunner::Start(const std::string& rom_path) {
    const auto cur = state_.load(std::memory_order_acquire);
    if (cur == RunnerState::Starting || cur == RunnerState::Running ||
        cur == RunnerState::Stopping) {
        return false;
    }

    if (emu_thread_.joinable()) {
        emu_thread_.join();
    }

    if (rom_path.empty() || !FileUtil::Exists(rom_path)) {
        const std::string err =
            "未找到 .3dsx / .cci 测试文件: " + rom_path + "（请通过 hdc file send 推送至沙箱 roms 目录）";
        SetStatus(RunnerState::Error, "启动失败：未找到 ROM 文件", err);
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "%{public}s", err.c_str());
        return false;
    }

    {
        std::scoped_lock lock(surface_mutex_);
        if (!native_window_) {
            const std::string err = "XComponent Surface 尚未就绪，请稍候重试";
            SetStatus(RunnerState::Error, err, err);
            return false;
        }
    }

    const GraphicsBackend backend = GetGraphicsBackend();
    AudioCore::OHAudioSink::SetGlobalPaused(false);
    stop_requested_.store(false, std::memory_order_release);
    system_fps_.store(0.0, std::memory_order_relaxed);
    game_fps_.store(0.0, std::memory_order_relaxed);
    emulation_speed_.store(0.0, std::memory_order_relaxed);
    total_frames_.store(0, std::memory_order_relaxed);

    SetStatus(RunnerState::Starting,
              std::string("正在初始化 ") + BackendDisplayName(backend) + " + FastInterp...");

    emu_thread_ = std::thread(&CoreRunner::EmulationThreadMain, this, rom_path, backend);
    return true;
}

void CoreRunner::Stop() {
    const auto cur = state_.load(std::memory_order_acquire);
    const bool active =
        (cur == RunnerState::Starting || cur == RunnerState::Running ||
         cur == RunnerState::Stopping);
    if (!active && !emu_thread_.joinable()) {
        return;
    }

    stop_requested_.store(true, std::memory_order_release);
    if (active) {
        Core::System::GetInstance().SendSignal(Core::System::Signal::Shutdown);
    }

    if (cur == RunnerState::Starting || cur == RunnerState::Running) {
        SetStatus(RunnerState::Stopping, "正在安全停止模拟线程...");
    }

    if (emu_thread_.joinable() && emu_thread_.get_id() != std::this_thread::get_id()) {
        emu_thread_.join();
    }
}

void CoreRunner::PresentThreadMain() {
    Common::SetCurrentThreadName("AzaharGLPresent");
    while (!present_stop_.load(std::memory_order_acquire)) {
        if (!window_ || !window_->WaitForFrame(std::chrono::milliseconds(50))) {
            continue;
        }
        std::scoped_lock lock(surface_mutex_);
        if (present_stop_.load(std::memory_order_acquire) ||
            stop_requested_.load(std::memory_order_acquire) || !window_) {
            break;
        }
        window_->TryPresenting();
    }
    if (window_) {
        window_->DonePresenting();
    }
}

void CoreRunner::EmulationThreadMain(std::string rom_path, GraphicsBackend backend) {
    Common::SetCurrentThreadName("AzaharEmuThread");
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "EmulationThread starting: backend=%{public}s cpu=FastInterp(no-JIT) cecd=HLE rom=%{public}s",
                 BackendDisplayName(backend), rom_path.c_str());

    auto& system = Core::System::GetInstance();
    ApplyPhase1Settings(backend);
    InputCommon::Init();

    bool system_loaded = false;
    auto cleanup = [&]() {
        present_stop_.store(true, std::memory_order_release);
        if (window_) {
            window_->StopPresenting();
        }
        if (present_thread_.joinable()) {
            present_thread_.join();
        }

        std::scoped_lock lock(surface_mutex_);
        if (window_) {
            window_->DoneCurrent();
        }
        if (system_loaded || system.IsPoweredOn()) {
            system.Shutdown();
        }
        window_.reset();
        InputCommon::Shutdown();
    };
    SCOPE_EXIT({ cleanup(); });

    {
        std::unique_lock<std::recursive_mutex> surf_lock(surface_mutex_);
        if (!native_window_) {
            SetStatus(RunnerState::Error, "Surface 已销毁，终止启动",
                      "OHNativeWindow became null before system.Load");
            return;
        }

        system.RegisterOnInitCallback([this](bool init_start) {
            if (init_start) {
                surface_mutex_.lock();
            } else {
                surface_mutex_.unlock();
            }
        });

        try {
            u64 program_id = 0;
            FileUtil::SetCurrentRomPath(rom_path);
            auto early_loader = Loader::GetLoader(rom_path);
            if (early_loader) {
                early_loader->ReadProgramId(program_id);
                system.RegisterAppLoaderEarly(early_loader);
            }

            system.ApplySettings();
            Settings::LogSettings();

            if (backend == GraphicsBackend::Vulkan) {
                window_ = std::make_unique<EmuWindow_OHOS_Vulkan>(native_window_, surface_width_,
                                                                  surface_height_);
            } else {
                window_ = std::make_unique<EmuWindow_OHOS_GLES>(system, native_window_,
                                                                surface_width_, surface_height_);
            }

            if (!window_ || !window_->IsValid()) {
                const std::string err = std::string(BackendDisplayName(backend)) +
                                        " 窗口/上下文创建失败（可切换另一图形后端重试）";
                SetStatus(RunnerState::Error, err, err);
                OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "%{public}s", err.c_str());
                return;
            }

            Frontend::RegisterDefaultApplets(system);
            system.RegisterMicPermissionCheck([] { return false; });

            window_->MakeCurrent();

            const auto load_res = system.Load(*window_, rom_path, nullptr);
            if (load_res != Core::System::ResultStatus::Success) {
                const std::string details = system.GetStatusDetails();
                const std::string err = std::string(LoaderResultToMessage(load_res)) +
                                        (details.empty() ? "" : (" [" + details + "]"));
                SetStatus(RunnerState::Error, "加载失败", err);
                OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                             "system.Load failed (code=%{public}u): %{public}s",
                             static_cast<unsigned>(load_res), err.c_str());
                return;
            }
            system_loaded = true;
            system.GPU().ApplyPerProgramSettings(program_id);
        } catch (const std::exception& ex) {
            const std::string hint =
                backend == GraphicsBackend::Vulkan ? "（建议切换至 OpenGL ES 3.2 重试）" : "";
            const std::string err =
                std::string(BackendDisplayName(backend)) + " 初始化异常: " + ex.what() + hint;
            SetStatus(RunnerState::Error, "图形后端初始化失败", err);
            OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                         "Exception during core/renderer init: %{public}s", err.c_str());
            return;
        }
    }

    try {
        system.GPU().Renderer().Rasterizer()->LoadDefaultDiskResources(
            stop_requested_,
            [](VideoCore::LoadCallbackStage, std::size_t, std::size_t, const std::string&) {});
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "LoadDefaultDiskResources warning: %{public}s", ex.what());
    }

    if (backend == GraphicsBackend::OpenGLES) {
        present_stop_.store(false, std::memory_order_release);
        present_thread_ = std::thread(&CoreRunner::PresentThreadMain, this);
    }

    system.RegisterCoreLoopThreadId();
    SetStatus(RunnerState::Running,
              std::string("运行中 (") + BackendDisplayName(backend) + " | FastInterp | CECD HLE)");
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Emulation loop running (%{public}s)", BackendDisplayName(backend));

    auto last_stat_time = std::chrono::steady_clock::now();
    uint64_t loop_slices = 0;

    while (!stop_requested_.load(std::memory_order_relaxed)) {
        const auto run_res = system.RunLoop();
        if (run_res == Core::System::ResultStatus::ShutdownRequested) {
            break;
        }
        if (run_res != Core::System::ResultStatus::Success) {
            const std::string err =
                std::string("运行中断: ") + LoaderResultToMessage(run_res) +
                (system.GetStatusDetails().empty() ? "" : (" " + system.GetStatusDetails()));
            SetStatus(RunnerState::Error, "运行出错", err);
            OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "%{public}s", err.c_str());
            return;
        }

        ++loop_slices;
        const auto now = std::chrono::steady_clock::now();
        const auto elapsed_ms =
            std::chrono::duration_cast<std::chrono::milliseconds>(now - last_stat_time).count();
        if (elapsed_ms >= 1000) {
            const auto stats = system.GetAndResetPerfStats();
            const double sys_fps = std::isfinite(stats.system_fps) ? stats.system_fps : 0.0;
            const double g_fps = std::isfinite(stats.game_fps) ? stats.game_fps : 0.0;
            const double speed =
                std::isfinite(stats.emulation_speed) ? (stats.emulation_speed * 100.0) : 0.0;

            system_fps_.store(sys_fps, std::memory_order_relaxed);
            game_fps_.store(g_fps, std::memory_order_relaxed);
            emulation_speed_.store(speed, std::memory_order_relaxed);
            const uint64_t approx_frames =
                total_frames_.fetch_add(static_cast<uint64_t>(std::llround(sys_fps * elapsed_ms / 1000.0)),
                                        std::memory_order_relaxed) +
                static_cast<uint64_t>(std::llround(sys_fps * elapsed_ms / 1000.0));

            OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                         "[FPS] backend=%{public}s sys_fps=%{public}.1f game_fps=%{public}.1f "
                         "speed=%{public}.1f%% est_frames=%{public}llu slices=%{public}llu",
                         BackendDisplayName(backend), sys_fps, g_fps, speed,
                         static_cast<unsigned long long>(approx_frames),
                         static_cast<unsigned long long>(loop_slices));
            last_stat_time = now;
        }
    }

    system_fps_.store(0.0, std::memory_order_relaxed);
    game_fps_.store(0.0, std::memory_order_relaxed);
    emulation_speed_.store(0.0, std::memory_order_relaxed);
    if (state_.load(std::memory_order_acquire) != RunnerState::Error) {
        SetStatus(RunnerState::Stopped,
                  std::string("已停止 (") + BackendDisplayName(backend) + ")");
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, "EmulationThread exited cleanly");
}

void CoreRunner::SetStatus(RunnerState state, const std::string& text, const std::string& error) {
    std::scoped_lock lock(state_mutex_);
    state_.store(state, std::memory_order_release);
    status_text_ = text;
    last_error_ = error;
}

RuntimeStats CoreRunner::GetRuntimeStats() const {
    RuntimeStats out{};
    out.state = static_cast<int32_t>(state_.load(std::memory_order_acquire));
    out.backend = static_cast<int32_t>(selected_backend_.load(std::memory_order_acquire));
    out.system_fps = system_fps_.load(std::memory_order_relaxed);
    out.game_fps = game_fps_.load(std::memory_order_relaxed);
    out.emulation_speed = emulation_speed_.load(std::memory_order_relaxed);
    out.total_frames = total_frames_.load(std::memory_order_relaxed);

    {
        std::scoped_lock surf_lock(surface_mutex_);
        out.surface_ready = (native_window_ != nullptr);
        out.surface_width = surface_width_;
        out.surface_height = surface_height_;
    }
    {
        std::scoped_lock state_lock(state_mutex_);
        out.status_text = status_text_;
        out.last_error = last_error_;
    }
    return out;
}

} // namespace AzaharOhos
