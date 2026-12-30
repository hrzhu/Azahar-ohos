// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "core_host/core_runner.h"

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <exception>
#include <filesystem>
#include <fstream>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

#include <fmt/format.h>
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
#include "core/cheats/cheat_base.h"
#include "core/cheats/cheats.h"
#include "core/cheats/gateway_cheat.h"
#include "core/core.h"
#include "core/frontend/applets/default_applets.h"
#include "core/hle/kernel/kernel.h"
#include "core/hle/service/cfg/cfg.h"
#include "core/hle/service/service.h"
#include "core/hw/unique_data.h"
#include "core/loader/loader.h"
#include "core/perf_stats.h"
#include "core/savestate.h"
#include "core_host/ohos_window.h"
#include "input/ohos_gamepad.h"
#include "input/ohos_input.h"
#include "input_common/main.h"
#include "video_core/gpu.h"
#include "video_core/rasterizer_interface.h"
#include "video_core/renderer_base.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD001
#define LOG_TAG "AzaharCore"

namespace AzaharOhos {

namespace {

constexpr const char* kLogFileName = "surong_log.txt";
constexpr int32_t kDefaultSystemLanguage = static_cast<int32_t>(Service::CFG::LANGUAGE_EN);
constexpr int32_t kDefaultSystemCountryCode = 49; // United States (matches cfg_defaults.cpp)

bool IsValid3dsCountryCode(int32_t code) {
    if (code == 1) {
        return true; // Japan
    }
    if (code >= 8 && code <= 52) {
        return true; // Americas
    }
    if (code >= 64 && code <= 128) {
        return true; // Europe (64..127) & Taiwan (128)
    }
    if (code == 136 || code == 144 || code == 145 || code == 160) {
        return true; // South Korea, Hong Kong, Macau, China
    }
    if (code >= 152 && code <= 156) {
        return true; // Southeast Asia
    }
    if (code >= 168 && code <= 177) {
        return true; // Middle East & India
    }
    if (code >= 184 && code <= 186) {
        return true; // San Marino, Vatican City, Bermuda
    }
    return false;
}

std::string NormalizeDirPathWithTrailingSlash(const std::string& raw_path) {
    std::string clean = raw_path;
    while (clean.size() > 1 && clean.back() == '/') {
        clean.pop_back();
    }
    if (!clean.empty() && clean.back() != '/') {
        clean.push_back('/');
    }
    return clean;
}

std::string StripTrailingSlashes(const std::string& raw_path) {
    std::string clean = raw_path;
    while (clean.size() > 1 && clean.back() == '/') {
        clean.pop_back();
    }
    return clean;
}

std::string TrimAsciiWhitespace(const std::string& raw) {
    size_t start = 0;
    while (start < raw.size() && std::isspace(static_cast<unsigned char>(raw[start]))) {
        ++start;
    }
    size_t end = raw.size();
    while (end > start && std::isspace(static_cast<unsigned char>(raw[end - 1]))) {
        --end;
    }
    return raw.substr(start, end - start);
}

std::string SanitizeCheatName(const std::string& raw) {
    std::string s = raw;
    for (char& ch : s) {
        if (ch == '\r' || ch == '\n') {
            ch = ' ';
        }
    }
    return TrimAsciiWhitespace(s);
}

std::string SanitizeCheatComments(const std::string& raw) {
    std::string normalized;
    normalized.reserve(raw.size());
    for (size_t i = 0; i < raw.size(); ++i) {
        const char ch = raw[i];
        if (ch == '\r') {
            if (i + 1 < raw.size() && raw[i + 1] == '\n') {
                ++i;
            }
            normalized.push_back('\n');
        } else {
            normalized.push_back(ch);
        }
    }
    while (!normalized.empty() && normalized.back() == '\n') {
        normalized.pop_back();
    }
    if (normalized.empty()) {
        return normalized;
    }

    // Avoid upstream GatewayCheat::LoadFile enabled marker ("*citra_enabled") collision:
    // ToString() prefixes every comment line with '*' and LoadFile() strips outer whitespace.
    std::string out;
    out.reserve(normalized.size() + 16);
    size_t pos = 0;
    while (pos <= normalized.size()) {
        const size_t next = normalized.find('\n', pos);
        std::string line = (next == std::string::npos) ? normalized.substr(pos)
                                                       : normalized.substr(pos, next - pos);
        if (pos > 0) {
            out.push_back('\n');
        }
        if (TrimAsciiWhitespace(line) == "citra_enabled") {
            out += "note: citra_enabled";
        } else {
            out += line;
        }
        if (next == std::string::npos) {
            break;
        }
        pos = next + 1;
    }
    return out;
}

bool IsHex8(const std::string& token) {
    if (token.size() != 8) {
        return false;
    }
    for (char ch : token) {
        if (!std::isxdigit(static_cast<unsigned char>(ch))) {
            return false;
        }
    }
    return true;
}

bool NormalizeGatewayCheatCode(const std::string& raw_code, std::string& out_normalized) {
    out_normalized.clear();
    size_t pos = 0;
    size_t valid_lines = 0;
    while (pos <= raw_code.size()) {
        const size_t next = raw_code.find('\n', pos);
        std::string line = (next == std::string::npos) ? raw_code.substr(pos)
                                                       : raw_code.substr(pos, next - pos);
        line = TrimAsciiWhitespace(line);
        if (!line.empty()) {
            // Expect two 8-digit hex words separated by whitespace
            size_t split = 0;
            while (split < line.size() && !std::isspace(static_cast<unsigned char>(line[split]))) {
                ++split;
            }
            const std::string left = line.substr(0, split);
            const std::string right = TrimAsciiWhitespace(line.substr(split));
            if (!IsHex8(left) || !IsHex8(right)) {
                return false;
            }
            std::string formatted;
            formatted.reserve(17);
            for (char ch : left) {
                formatted.push_back(static_cast<char>(std::toupper(static_cast<unsigned char>(ch))));
            }
            formatted.push_back(' ');
            for (char ch : right) {
                formatted.push_back(static_cast<char>(std::toupper(static_cast<unsigned char>(ch))));
            }
            if (valid_lines > 0) {
                out_normalized.push_back('\n');
            }
            out_normalized += formatted;
            ++valid_lines;
        }
        if (next == std::string::npos) {
            break;
        }
        pos = next + 1;
    }
    return valid_lines > 0;
}

void EnsureUserSubdirectories() {
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::SDMCDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::NANDDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::SysDataDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::ConfigDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::ShaderDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::StatesDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::LogDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::CheatsDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::LoadDir));
    (void)FileUtil::CreateFullPath(FileUtil::GetUserPath(FileUtil::UserPath::DumpDir));
}

const char* BackendDisplayName(GraphicsBackend backend) {
    return backend == GraphicsBackend::Vulkan ? "Vulkan" : "OpenGL ES 3.2";
}

LaunchErrorCode MapCoreResultToErrorCode(Core::System::ResultStatus status) {
    switch (status) {
    case Core::System::ResultStatus::Success:
        return LaunchErrorCode::Success;
    case Core::System::ResultStatus::ErrorLoader_ErrorEncrypted:
        return LaunchErrorCode::EncryptedRom;
    case Core::System::ResultStatus::ErrorGetLoader:
    case Core::System::ResultStatus::ErrorLoader:
    case Core::System::ResultStatus::ErrorLoader_ErrorInvalidFormat:
    case Core::System::ResultStatus::ErrorSystemMode:
        return LaunchErrorCode::CorruptedOrInvalidFormat;
    case Core::System::ResultStatus::ErrorLoader_ErrorGbaTitle:
    case Core::System::ResultStatus::ErrorN3DSApplication:
        return LaunchErrorCode::UnsupportedFormat;
    case Core::System::ResultStatus::ErrorShaderCacheCrash:
        return LaunchErrorCode::GraphicsInitFailed;
    default:
        return LaunchErrorCode::InternalError;
    }
}

const char* CoreResultToMessage(Core::System::ResultStatus status) {
    switch (status) {
    case Core::System::ResultStatus::Success:
        return "Success";
    case Core::System::ResultStatus::ErrorGetLoader:
        return "无法识别 ROM 加载器（请确认为合法未加密 .3ds / .cci / .zcci / .cxi / .zcxi / "
               ".3dsx / .z3dsx 文件）";
    case Core::System::ResultStatus::ErrorLoader_ErrorEncrypted:
        return "不支持已加密的 ROM（ErrorEncrypted），请导入合法解密后的文件";
    case Core::System::ResultStatus::ErrorLoader_ErrorInvalidFormat:
        return "无效或已损坏的 ROM 格式";
    case Core::System::ResultStatus::ErrorLoader_ErrorGbaTitle:
        return "暂不支持 GBA Virtual Console 格式";
    case Core::System::ResultStatus::ErrorSystemFiles:
        return "缺少系统文件";
    case Core::System::ResultStatus::ErrorShaderCacheCrash:
        return "着色器缓存加载异常（可尝试切换图形后端）";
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
        const int chunk =
            static_cast<int>(std::min<long>(remaining, static_cast<long>(buffer.size())));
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
    OhosGamepad::GetInstance().Shutdown();
    std::scoped_lock lock(surface_mutex_);
    if (native_window_) {
        OH_NativeWindow_DestroyNativeWindow(native_window_);
        native_window_ = nullptr;
    }
    cached_surface_ready_.store(false, std::memory_order_release);
    cached_surface_width_.store(0, std::memory_order_release);
    cached_surface_height_.store(0, std::memory_order_release);
}

DirectoryProbeResult CoreRunner::ProbeDirectoryWritable(const std::string& dir_path) const {
    if (dir_path.empty() || dir_path[0] != '/') {
        return {false, EINVAL, "validate", "目录路径必须为绝对路径"};
    }

    const std::string base = StripTrailingSlashes(dir_path);
    struct stat base_st{};
    if (::stat(base.c_str(), &base_st) != 0) {
        const int st_err = errno;
        if (st_err != ENOENT || !FileUtil::CreateFullPath(base + "/")) {
            const int err = (st_err == ENOENT) ? errno : st_err;
            const std::string msg = std::strerror(err) ? std::strerror(err) : "stat failed";
            OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                         "ProbeDirectoryWritable failed at base_stat path=%{public}s errno=%{public}d (%{public}s)",
                         base.c_str(), err, msg.c_str());
            return {false, err, "base_stat", msg};
        }
        if (::stat(base.c_str(), &base_st) != 0) {
            const int err = errno;
            const std::string msg = std::strerror(err) ? std::strerror(err) : "stat failed";
            return {false, err, "base_stat", msg};
        }
    }
    if (!S_ISDIR(base_st.st_mode)) {
        return {false, ENOTDIR, "base_stat", "目标路径不是目录"};
    }

    static std::atomic<uint64_t> probe_seq{0};
    const uint64_t seq = probe_seq.fetch_add(1, std::memory_order_relaxed);
    const std::string probe_dir =
        fmt::format("{}/.surong_probe_{}_{}", base, static_cast<long>(::getpid()), seq);
    const std::string file_a = probe_dir + "/a.tmp";
    const std::string file_b = probe_dir + "/b.tmp";

    bool dir_created = false;
    SCOPE_EXIT({
        if (dir_created) {
            (void)::unlink(file_a.c_str());
            (void)::unlink(file_b.c_str());
            (void)::rmdir(probe_dir.c_str());
        }
    });

    auto fail_with_errno = [&](const char* stage, int err) -> DirectoryProbeResult {
        const std::string msg = std::strerror(err) ? std::strerror(err) : "POSIX error";
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "ProbeDirectoryWritable failed at %{public}s path=%{public}s errno=%{public}d (%{public}s)",
                     stage, base.c_str(), err, msg.c_str());
        return {false, err, stage, msg};
    };

    if (::mkdir(probe_dir.c_str(), 0775) != 0) {
        return fail_with_errno("mkdir", errno);
    }
    dir_created = true;

    constexpr const char kPayload[] = "surong-posix-probe-ok";
    constexpr std::size_t kPayloadLen = sizeof(kPayload) - 1;

    FILE* wfp = std::fopen(file_a.c_str(), "wb");
    if (!wfp) {
        return fail_with_errno("fopen_write", errno);
    }
    const std::size_t written = std::fwrite(kPayload, 1, kPayloadLen, wfp);
    const int flush_rc = std::fflush(wfp);
    const int close_rc = std::fclose(wfp);
    if (written != kPayloadLen || flush_rc != 0 || close_rc != 0) {
        return fail_with_errno("fwrite", errno != 0 ? errno : EIO);
    }

    struct stat file_st{};
    if (::stat(file_a.c_str(), &file_st) != 0) {
        return fail_with_errno("stat", errno);
    }
    if (static_cast<std::size_t>(file_st.st_size) != kPayloadLen) {
        return {false, EIO, "stat", "写入字节数与 stat 大小不一致"};
    }

    if (::rename(file_a.c_str(), file_b.c_str()) != 0) {
        return fail_with_errno("rename", errno);
    }

    FILE* rfp = std::fopen(file_b.c_str(), "rb");
    if (!rfp) {
        return fail_with_errno("fopen_read", errno);
    }
    char read_buf[sizeof(kPayload)] = {};
    const std::size_t read_n = std::fread(read_buf, 1, kPayloadLen, rfp);
    (void)std::fclose(rfp);
    if (read_n != kPayloadLen || std::memcmp(read_buf, kPayload, kPayloadLen) != 0) {
        return {false, EIO, "fread", "回读校验内容不一致"};
    }

    DIR* dirp = ::opendir(probe_dir.c_str());
    if (!dirp) {
        return fail_with_errno("opendir", errno);
    }
    bool saw_file_b = false;
    while (struct dirent* ent = ::readdir(dirp)) {
        if (std::strcmp(ent->d_name, "b.tmp") == 0) {
            saw_file_b = true;
            break;
        }
    }
    (void)::closedir(dirp);
    if (!saw_file_b) {
        return {false, ENOENT, "readdir", "目录遍历未发现探针文件"};
    }

    if (::unlink(file_b.c_str()) != 0) {
        return fail_with_errno("unlink", errno);
    }
    if (::rmdir(probe_dir.c_str()) != 0) {
        return fail_with_errno("rmdir", errno);
    }
    dir_created = false;

    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "ProbeDirectoryWritable passed: %{public}s", base.c_str());
    return {true, 0, "ok", "ok"};
}

bool CoreRunner::SwitchUserDirectory(const std::string& new_user_dir, std::string& out_error) {
    if (!TryBeginExclusiveTask()) {
        out_error = "请先停止当前游戏或等待安装任务完成后再切换数据目录";
        return false;
    }
    SCOPE_EXIT({ EndExclusiveTask(); });

    const DirectoryProbeResult probe = ProbeDirectoryWritable(new_user_dir);
    if (!probe.ok) {
        out_error = fmt::format("{} (errno={}): {}", probe.stage, probe.errno_code, probe.message);
        return false;
    }

    const std::string normalized = NormalizeDirPathWithTrailingSlash(new_user_dir);
    {
        std::scoped_lock lock(state_mutex_);
        if (env_initialized_ && user_dir_ == normalized) {
            EnsureUserSubdirectories();
            return true;
        }
        (void)FileUtil::CreateFullPath(normalized);
        FileUtil::SetUserPath(normalized);
        user_dir_ = normalized;
        EnsureUserSubdirectories();

        if (env_initialized_) {
            Common::Log::ReopenFileBackend(kLogFileName);
        } else {
            Settings::values.log_filter.SetValue("*:Info");
            Common::Log::Initialize(kLogFileName);
            Common::Log::Start();
            Common::Log::Filter filter;
            filter.ParseFilterString(Settings::values.log_filter.GetValue());
            Common::Log::SetGlobalFilter(filter);
            env_initialized_ = true;
        }
    }

    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Switched user directory -> %{public}s (log=%{public}s%{public}s)",
                 normalized.c_str(),
                 FileUtil::GetUserPath(FileUtil::UserPath::LogDir).c_str(),
                 kLogFileName);
    return true;
}

std::string CoreRunner::InitializeEnvironment(const std::string& files_dir,
                                              NativeResourceManager* res_mgr,
                                              const std::string& user_dir_override) {
    std::string normalized_override;
    if (!user_dir_override.empty()) {
        const DirectoryProbeResult probe = ProbeDirectoryWritable(user_dir_override);
        if (probe.ok) {
            normalized_override = NormalizeDirPathWithTrailingSlash(user_dir_override);
        } else {
            OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                         "userDirOverride unavailable (%{public}s errno=%{public}d), falling back to sandbox",
                         probe.stage.c_str(), probe.errno_code);
        }
    }

    std::string user_dir_local;
    std::string roms_dir_local;
    {
        std::scoped_lock lock(state_mutex_);
        files_dir_ = StripTrailingSlashes(files_dir);
        user_dir_ = normalized_override.empty() ? (files_dir_ + "/surong/") : normalized_override;
        roms_dir_ = files_dir_ + "/roms/";
        user_dir_local = user_dir_;
        roms_dir_local = roms_dir_;

        (void)FileUtil::CreateFullPath(user_dir_);
        (void)FileUtil::CreateFullPath(roms_dir_);

        if (!env_initialized_) {
            FileUtil::SetUserPath(user_dir_);
            EnsureUserSubdirectories();
            Settings::values.log_filter.SetValue("*:Info");
            Common::Log::Initialize(kLogFileName);
            Common::Log::Start();
            Common::Log::Filter filter;
            filter.ParseFilterString(Settings::values.log_filter.GetValue());
            Common::Log::SetGlobalFilter(filter);
            env_initialized_ = true;
        } else {
            EnsureUserSubdirectories();
        }
    }

    const std::string default_test_rom = roms_dir_local + "test.3dsx";
    TryExtractBundledRawfile(res_mgr, "test.3dsx", default_test_rom);

    // Initialize physical gamepad monitor (API 21+ dynamic load; safe no-op on API 20)
    (void)OhosGamepad::GetInstance().Initialize();

    const std::string resolved = ResolveDefaultRomPath();
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Environment ready: userDir=%{public}s sdmc=%{public}s nand=%{public}s log=%{public}s",
                 user_dir_local.c_str(),
                 FileUtil::GetUserPath(FileUtil::UserPath::SDMCDir).c_str(),
                 FileUtil::GetUserPath(FileUtil::UserPath::NANDDir).c_str(),
                 FileUtil::GetUserPath(FileUtil::UserPath::LogDir).c_str());
    return resolved;
}

SaveDirectories CoreRunner::GetSaveDirectories() const {
    SaveDirectories dirs{};
    {
        std::scoped_lock lock(state_mutex_);
        dirs.user_dir = user_dir_;
    }
    dirs.sdmc_dir = FileUtil::GetUserPath(FileUtil::UserPath::SDMCDir);
    dirs.nand_dir = FileUtil::GetUserPath(FileUtil::UserPath::NANDDir);
    dirs.states_dir = FileUtil::GetUserPath(FileUtil::UserPath::StatesDir);
    dirs.log_dir = FileUtil::GetUserPath(FileUtil::UserPath::LogDir);
    return dirs;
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
        const std::string fname = entry.path().filename().string();
        if (IsSupportedRomExtension(fname)) {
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

    // Serialize against emulation lifecycle (global lock order: control_mutex_ -> surface_mutex_)
    std::unique_lock<std::mutex> ctrl_lock(control_mutex_);

    // Duplicate callback for the same surfaceId: update dimensions without tearing down the window
    {
        std::scoped_lock surf_lock(surface_mutex_);
        if (native_window_ && active_surface_id_ == surface_id_str) {
            surface_width_ = width;
            surface_height_ = height;
            cached_surface_width_.store(width, std::memory_order_release);
            cached_surface_height_.store(height, std::memory_order_release);
            UpdateCachedLayoutLocked();
            if (window_) {
                const bool booting = boot_in_progress_atomic_.load(std::memory_order_acquire);
                const bool apply_immediately =
                    (!booting && state_.load(std::memory_order_acquire) != RunnerState::Running);
                const bool changed = window_->OnSurfaceChanged(native_window_, width, height,
                                                               layout_config_, apply_immediately);
                if (!booting) {
                    auto& system = Core::System::GetInstance();
                    if (changed && system.IsPoweredOn()) {
                        system.GPU().Renderer().NotifySurfaceChanged(false);
                    }
                }
            }
            OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                         "OnSurfaceCreated (same id=%{public}s): resized to %{public}dx%{public}d",
                         surface_id_str.c_str(), width, height);
            return true;
        }
    }

    OHNativeWindow* created_window = nullptr;
    const int32_t ret = OH_NativeWindow_CreateNativeWindowFromSurfaceId(surface_id, &created_window);
    if (ret != 0 || !created_window) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "OH_NativeWindow_CreateNativeWindowFromSurfaceId failed: ret=%{public}d", ret);
        return false;
    }

    // Never destroy an old OHNativeWindow while a live Vulkan/GLES renderer still references it.
    // Cleanly stop any in-flight boot or active session first (preserving active_rom_source_).
    if (boot_in_progress_) {
        RequestStop();
        WaitForBootEndLocked(ctrl_lock);
    }
    if (emu_thread_.joinable() ||
        state_.load(std::memory_order_acquire) != RunnerState::Idle) {
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "Surface replaced while session active (old=%{public}s new=%{public}s); "
                     "stopping active session cleanly before swapping OHNativeWindow",
                     active_surface_id_.c_str(), surface_id_str.c_str());
        StopLocked(/*release_rom_source=*/false);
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
        cached_surface_ready_.store(true, std::memory_order_release);
        cached_surface_width_.store(width, std::memory_order_release);
        cached_surface_height_.store(height, std::memory_order_release);
        UpdateCachedLayoutLocked();
    }

    const auto current_state = state_.load(std::memory_order_acquire);
    if (current_state == RunnerState::Idle) {
        LaunchErrorCode prev_code;
        std::string prev_err;
        {
            std::scoped_lock slock(state_mutex_);
            prev_code = last_error_code_;
            prev_err = last_error_;
        }
        SetStatus(RunnerState::Idle,
                  std::string("就绪 (") + BackendDisplayName(GetGraphicsBackend()) +
                      ") — Surface 已就绪",
                  prev_code, prev_err);
    }

    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "OnSurfaceCreated: id=%{public}s size=%{public}dx%{public}d backend=%{public}s",
                 surface_id_str.c_str(), width, height, BackendDisplayName(GetGraphicsBackend()));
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
    cached_surface_width_.store(width, std::memory_order_release);
    cached_surface_height_.store(height, std::memory_order_release);
    UpdateCachedLayoutLocked();

    if (window_) {
        const bool booting = boot_in_progress_atomic_.load(std::memory_order_acquire);
        const bool apply_immediately =
            (!booting && state_.load(std::memory_order_acquire) != RunnerState::Running);
        const bool changed = window_->OnSurfaceChanged(native_window_, width, height,
                                                       layout_config_, apply_immediately);
        if (!booting) {
            auto& system = Core::System::GetInstance();
            if (changed && system.IsPoweredOn()) {
                system.GPU().Renderer().NotifySurfaceChanged(false);
            }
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
            OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                         "Ignoring stale OnSurfaceDestroyed for id=%{public}s",
                         surface_id_str.c_str());
            return;
        }
    }

    // If a boot is still running in the background worker, signal non-blocking cancellation so
    // the UI thread never blocks during system.Load(). EmuWindow_OHOS holds its own refcount
    // via OH_NativeWindow_NativeObjectReference and will unref cleanly when EmulationThread exits.
    if (boot_in_progress_atomic_.load(std::memory_order_acquire)) {
        RequestStop();
    } else if (state_.load(std::memory_order_acquire) != RunnerState::Idle ||
               emu_thread_active_.load(std::memory_order_acquire)) {
        // Safely stop emulation and flush saves before destroying the active OHNativeWindow
        Stop();
    }

    {
        std::scoped_lock lock(surface_mutex_);
        if (native_window_ && active_surface_id_ == surface_id_str) {
            OH_NativeWindow_DestroyNativeWindow(native_window_);
            native_window_ = nullptr;
            active_surface_id_.clear();
            surface_width_ = 0;
            surface_height_ = 0;
            cached_surface_ready_.store(false, std::memory_order_release);
            cached_surface_width_.store(0, std::memory_order_release);
            cached_surface_height_.store(0, std::memory_order_release);
            UpdateCachedLayoutLocked();
        }
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, "OnSurfaceDestroyed: id=%{public}s",
                 surface_id_str.c_str());
}

bool CoreRunner::SetGraphicsBackend(GraphicsBackend backend) {
    std::unique_lock<std::mutex> lock(control_mutex_);
    if (boot_in_progress_) {
        RequestStop();
        WaitForBootEndLocked(lock);
    }
    StopLocked(true);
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

void CoreRunner::SetAsyncShaderCompilation(bool enabled) {
    // Only the stored preference changes here; Settings::values is written on the emulation
    // thread by ApplyCoreSettings() at the next Start/Restart (Vulkan latches it at init).
    async_shader_compilation_.store(enabled, std::memory_order_release);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Async shader compilation preference set to %{public}d (applies on next start)",
                 enabled ? 1 : 0);
}

bool CoreRunner::GetAsyncShaderCompilation() const {
    return async_shader_compilation_.load(std::memory_order_acquire);
}

void CoreRunner::SetResolutionFactor(int32_t factor) {
    const int32_t clamped = (factor == 2) ? 2 : 1;
    resolution_factor_.store(clamped, std::memory_order_release);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Internal resolution factor set to %{public}dx (applies on next start)", clamped);
}

int32_t CoreRunner::GetResolutionFactor() const {
    return resolution_factor_.load(std::memory_order_acquire);
}

void CoreRunner::SetFrameLimitEnabled(bool enabled) {
    // Only update atomic flags here; ApplyCoreSettings / EmulationThreadMain applies the value
    // to Settings::values.frame_limit on the emulation thread so there is zero data race.
    frame_limit_enabled_.store(enabled, std::memory_order_seq_cst);
    frame_limit_dirty_.store(true, std::memory_order_seq_cst);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Frame limiter set to %{public}s", enabled ? "ON (100%)" : "OFF (unlimited)");
}

bool CoreRunner::GetFrameLimitEnabled() const {
    return frame_limit_enabled_.load(std::memory_order_acquire);
}

void CoreRunner::SetSpirvShaderGen(bool enabled) {
    spirv_shader_gen_.store(enabled, std::memory_order_release);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "SPIR-V shader generation set to %{public}d (applies on next start)",
                 enabled ? 1 : 0);
}

bool CoreRunner::GetSpirvShaderGen() const {
    return spirv_shader_gen_.load(std::memory_order_acquire);
}

void CoreRunner::SetDisableSpirvOptimizer(bool enabled) {
    disable_spirv_optimizer_.store(enabled, std::memory_order_release);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Disable SPIR-V optimizer set to %{public}d (applies on next start)",
                 enabled ? 1 : 0);
}

bool CoreRunner::GetDisableSpirvOptimizer() const {
    return disable_spirv_optimizer_.load(std::memory_order_acquire);
}

void CoreRunner::SetUseDiskShaderCache(bool enabled) {
    use_disk_shader_cache_.store(enabled, std::memory_order_release);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Disk shader cache set to %{public}d (applies on next start)",
                 enabled ? 1 : 0);
}

bool CoreRunner::GetUseDiskShaderCache() const {
    return use_disk_shader_cache_.load(std::memory_order_acquire);
}

void CoreRunner::SetRegionValue(int32_t region) {
    const int32_t sanitized =
        (region >= 0 && region <= 6) ? region : Settings::REGION_VALUE_AUTO_SELECT;
    region_value_.store(sanitized, std::memory_order_release);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Emulated region value set to %{public}d (applies on next start)", sanitized);
}

int32_t CoreRunner::GetRegionValue() const {
    return region_value_.load(std::memory_order_acquire);
}

void CoreRunner::SetApplyRegionFreePatch(bool enabled) {
    apply_region_free_patch_.store(enabled, std::memory_order_release);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Apply region-free patch set to %{public}d (applies on next start)",
                 enabled ? 1 : 0);
}

bool CoreRunner::GetApplyRegionFreePatch() const {
    return apply_region_free_patch_.load(std::memory_order_acquire);
}

int32_t CoreRunner::GetSystemLanguage() const {
    std::scoped_lock ctrl_lock(control_mutex_);
    bool initialized = false;
    {
        std::scoped_lock slock(state_mutex_);
        initialized = env_initialized_;
    }
    if (!initialized || boot_in_progress_ || emu_thread_active_.load(std::memory_order_acquire)) {
        return kDefaultSystemLanguage;
    }
    try {
        auto cfg = Service::CFG::GetModule(Core::System::GetInstance());
        if (!cfg) {
            return kDefaultSystemLanguage;
        }
        return static_cast<int32_t>(cfg->GetSystemLanguage());
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "GetSystemLanguage exception: %{public}s", ex.what());
        return kDefaultSystemLanguage;
    }
}

bool CoreRunner::SetSystemLanguage(int32_t language) {
    if (language < static_cast<int32_t>(Service::CFG::LANGUAGE_JP) ||
        language > static_cast<int32_t>(Service::CFG::LANGUAGE_TW)) {
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "SetSystemLanguage rejected invalid language=%{public}d", language);
        return false;
    }
    std::scoped_lock ctrl_lock(control_mutex_);
    bool initialized = false;
    {
        std::scoped_lock slock(state_mutex_);
        initialized = env_initialized_;
    }
    if (!initialized || boot_in_progress_ || emu_thread_active_.load(std::memory_order_acquire) ||
        state_.load(std::memory_order_acquire) != RunnerState::Idle) {
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "SetSystemLanguage rejected while uninitialized or session active");
        return false;
    }
    try {
        auto cfg = Service::CFG::GetModule(Core::System::GetInstance());
        if (!cfg) {
            return false;
        }
        cfg->SetSystemLanguage(static_cast<Service::CFG::SystemLanguage>(language));
        const Result res = cfg->UpdateConfigNANDSavegame();
        (void)std::fflush(nullptr);
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "SetSystemLanguage language=%{public}d ok=%{public}d", language,
                     res.IsSuccess() ? 1 : 0);
        return res.IsSuccess();
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "SetSystemLanguage exception: %{public}s", ex.what());
        return false;
    }
}

int32_t CoreRunner::GetSystemCountryCode() const {
    std::scoped_lock ctrl_lock(control_mutex_);
    bool initialized = false;
    {
        std::scoped_lock slock(state_mutex_);
        initialized = env_initialized_;
    }
    if (!initialized || boot_in_progress_ || emu_thread_active_.load(std::memory_order_acquire)) {
        return kDefaultSystemCountryCode;
    }
    try {
        auto cfg = Service::CFG::GetModule(Core::System::GetInstance());
        if (!cfg) {
            return kDefaultSystemCountryCode;
        }
        return static_cast<int32_t>(cfg->GetCountryCode());
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "GetSystemCountryCode exception: %{public}s", ex.what());
        return kDefaultSystemCountryCode;
    }
}

bool CoreRunner::SetSystemCountryCode(int32_t country_code) {
    if (!IsValid3dsCountryCode(country_code)) {
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "SetSystemCountryCode rejected invalid country_code=%{public}d", country_code);
        return false;
    }
    std::scoped_lock ctrl_lock(control_mutex_);
    bool initialized = false;
    {
        std::scoped_lock slock(state_mutex_);
        initialized = env_initialized_;
    }
    if (!initialized || boot_in_progress_ || emu_thread_active_.load(std::memory_order_acquire) ||
        state_.load(std::memory_order_acquire) != RunnerState::Idle) {
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "SetSystemCountryCode rejected while uninitialized or session active");
        return false;
    }
    try {
        auto cfg = Service::CFG::GetModule(Core::System::GetInstance());
        if (!cfg) {
            return false;
        }
        cfg->SetCountryCode(static_cast<u8>(country_code));
        const Result res = cfg->UpdateConfigNANDSavegame();
        (void)std::fflush(nullptr);
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "SetSystemCountryCode country=%{public}d ok=%{public}d", country_code,
                     res.IsSuccess() ? 1 : 0);
        return res.IsSuccess();
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "SetSystemCountryCode exception: %{public}s", ex.what());
        return false;
    }
}

int32_t CoreRunner::GetCountryCompatibility(int32_t region) const {
    std::scoped_lock ctrl_lock(control_mutex_);
    bool initialized = false;
    {
        std::scoped_lock slock(state_mutex_);
        initialized = env_initialized_;
    }
    if (!initialized || boot_in_progress_ || emu_thread_active_.load(std::memory_order_acquire)) {
        return 0;
    }
    try {
        auto cfg = Service::CFG::GetModule(Core::System::GetInstance());
        if (!cfg) {
            return 0;
        }
        int32_t res = 0;
        const u8 country = cfg->GetCountryCode();
        if (region != Settings::REGION_VALUE_AUTO_SELECT && region >= 0 && region <= 6 &&
            !Service::CFG::Module::IsValidRegionCountry(static_cast<u32>(region), country)) {
            res |= 1;
        }
        if (HW::UniqueData::GetSecureInfoA().IsValid()) {
            const u32 console_region = cfg->GetRegionValue(true);
            if (!Service::CFG::Module::IsValidRegionCountry(console_region, country)) {
                res |= 2;
            }
        }
        return res;
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "GetCountryCompatibility exception: %{public}s", ex.what());
        return 0;
    }
}

void CoreRunner::ApplyCoreSettings(GraphicsBackend backend) {
    // 1. Strict Redline: Zero JIT / FastInterp only (preserves W^X memory protection)
    Settings::values.use_cpu_jit.SetValue(false);
    Settings::values.use_fastinterp.SetValue(true);
    Settings::values.use_shader_jit.SetValue(false);

    // 2. Strict Redline: Lock CECD (and all system modules) to HLE
    Settings::values.enable_required_online_lle_modules.SetValue(false);
    Settings::values.lle_applets.SetValue(false);
    Settings::values.lle_modules.clear();
    for (const auto& service_module : Service::service_module_map) {
        Settings::values.lle_modules.emplace(service_module.name, false);
    }

    // 2b. System region & region-free SMDH patch for installed applications
    Settings::values.region_value.SetValue(region_value_.load(std::memory_order_acquire));
    Settings::values.apply_region_free_patch.SetValue(
        apply_region_free_patch_.load(std::memory_order_acquire));

    // 3. Pure offline, OHAudio low-latency default Sink & offline virtual Blow mic input
    Settings::values.output_type.SetValue(AudioCore::SinkType::OHAudio);
    Settings::values.output_device.SetValue("Auto");
    Settings::values.input_type.SetValue(AudioCore::InputType::OHOSBlow);
    Settings::values.input_device.SetValue("OHOS Virtual Blow");
    Settings::values.audio_emulation.SetValue(Settings::AudioEmulation::HLE);
    Settings::values.enable_audio_stretching.SetValue(false);
    Settings::values.enable_gamemode.SetValue(false);
    Settings::values.use_gdbstub.SetValue(false);
    Settings::values.enable_rpc_server.SetValue(false);
    Settings::values.web_api_url.SetValue("");
    Settings::values.network_token.SetValue("");
    Settings::values.use_artic_base_controller.SetValue(false);

    // 4. Blank cameras & lock-free OHOS virtual/gamepad/touch input bindings
    for (std::size_t i = 0; i < Settings::values.camera_name.size(); ++i) {
        Settings::values.camera_name[i] = "blank";
        Settings::values.camera_config[i].clear();
        Settings::values.camera_flip[i] = 0;
    }
    OhosInputHub::ApplyInputProfile();

    // 5. Dual Graphics Backends (Vulkan default / OpenGL ES 3.2 fallback) & 1x resolution
    if (backend == GraphicsBackend::Vulkan) {
        Settings::values.graphics_api.SetValue(Settings::GraphicsAPI::Vulkan);
        Settings::values.use_gles.SetValue(false);
    } else {
        Settings::values.graphics_api.SetValue(Settings::GraphicsAPI::OpenGL);
        Settings::values.use_gles.SetValue(true);
    }
    const int32_t res_factor =
        (resolution_factor_.load(std::memory_order_acquire) == 2) ? 2 : 1;
    Settings::values.resolution_factor.SetValue(static_cast<u32>(res_factor));
    Settings::values.use_hw_shader.SetValue(true);
    Settings::values.shaders_accurate_mul.SetValue(true);
    Settings::values.spirv_shader_gen.SetValue(spirv_shader_gen_.load(std::memory_order_acquire));
    Settings::values.disable_spirv_optimizer.SetValue(
        disable_spirv_optimizer_.load(std::memory_order_acquire));
    // Async shader compilation (v1.0.8). Upstream RasterizerVulkan latches this value once in its
    // constructor (vk_rasterizer.cpp: async_shaders{...GetValue()}), so a change only takes effect
    // on the next Start/Restart. Default is OFF for A/B verification on device. The OpenGL ES
    // renderer does not consume this setting; it is forced OFF on GLES as a safety fallback so no
    // shared-EGL-context compile path can ever be enabled there.
    const bool async_shaders = backend == GraphicsBackend::Vulkan &&
                               async_shader_compilation_.load(std::memory_order_acquire);
    Settings::values.async_shader_compilation.SetValue(async_shaders);
    Settings::values.async_presentation.SetValue(true);
    Settings::values.use_disk_shader_cache.SetValue(
        use_disk_shader_cache_.load(std::memory_order_acquire));
    Settings::values.use_vsync.SetValue(false);
    // Clear dirty before reading frame_limit_enabled_ (paired with seq_cst in SetFrameLimitEnabled)
    // so a concurrent toggle during ApplyCoreSettings can never be lost.
    frame_limit_dirty_.store(false, std::memory_order_seq_cst);
    const bool frame_limit = frame_limit_enabled_.load(std::memory_order_seq_cst);
    Settings::values.frame_limit.SetValue(frame_limit ? 100.0 : 0.0);
    Settings::values.layout_option.SetValue(Settings::LayoutOption::Default);
    Settings::values.portrait_layout_option.SetValue(
        Settings::PortraitLayoutOption::PortraitTopFullWidth);
    Settings::values.render_3d.SetValue(Settings::StereoRenderOption::Off);
}

bool CoreRunner::IsPauseRequested() const noexcept {
    return user_paused_.load(std::memory_order_acquire) ||
           bg_paused_.load(std::memory_order_acquire);
}

void CoreRunner::ReleaseOwnedFdLocked() {
    if (active_owned_fd_ >= 0) {
        ::close(active_owned_fd_);
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "Closed owned ROM dup fd=%{public}d", active_owned_fd_);
        active_owned_fd_ = -1;
    }
    active_rom_source_.clear();
    active_display_name_.clear();
}

bool CoreRunner::Start(const std::string& rom_path) {
    return StartWithPath(rom_path).ok;
}

LaunchResult CoreRunner::StartWithPath(const std::string& rom_path) {
    std::unique_lock<std::mutex> lock(control_mutex_);
    if (rom_path.empty() || !FileUtil::Exists(rom_path) || FileUtil::IsDirectory(rom_path)) {
        const std::string msg = "未找到有效的 ROM 文件: " + rom_path;
        SetStatus(RunnerState::Idle, "启动失败：未找到 ROM 文件", LaunchErrorCode::FileNotFound,
                  msg);
        return {false, LaunchErrorCode::FileNotFound, msg};
    }

    const std::string display_name = SanitizeRomFileName(rom_path);
    return StartInternalLocked(lock, rom_path, display_name, -1);
}

LaunchResult CoreRunner::StartWithFd(int fd, const std::string& file_name) {
    std::unique_lock<std::mutex> lock(control_mutex_);
    if (fd < 0) {
        const std::string msg = "传入的 ROM 文件描述符无效 (fd < 0)";
        SetStatus(RunnerState::Idle, "启动失败：无效 fd", LaunchErrorCode::InvalidFd, msg);
        return {false, LaunchErrorCode::InvalidFd, msg};
    }

    struct stat st{};
    if (::fstat(fd, &st) != 0 || S_ISDIR(st.st_mode)) {
        const std::string msg = "无法访问 ROM 文件描述符（可能已关闭或指向目录）";
        SetStatus(RunnerState::Idle, "启动失败：无效 fd", LaunchErrorCode::InvalidFd, msg);
        return {false, LaunchErrorCode::InvalidFd, msg};
    }
    if (st.st_size <= 0) {
        const std::string msg = "ROM 文件为空 (0 字节)";
        SetStatus(RunnerState::Idle, "启动失败：空文件", LaunchErrorCode::CorruptedOrInvalidFormat,
                  msg);
        return {false, LaunchErrorCode::CorruptedOrInvalidFormat, msg};
    }

    const int owned_fd = ::dup(fd);
    if (owned_fd < 0) {
        const std::string msg = "复制 ROM 文件句柄 (dup) 失败";
        SetStatus(RunnerState::Idle, "启动失败：dup(fd) 失败", LaunchErrorCode::InvalidFd, msg);
        return {false, LaunchErrorCode::InvalidFd, msg};
    }

    const std::string safe_name = SanitizeRomFileName(file_name);
    const std::string virtual_uri = BuildFdRomUri(owned_fd, safe_name);
    return StartInternalLocked(lock, virtual_uri, safe_name, owned_fd);
}

bool CoreRunner::TryBeginExclusiveTask() {
    std::scoped_lock lock(control_mutex_);
    if (boot_in_progress_ || state_.load(std::memory_order_acquire) != RunnerState::Idle ||
        emu_thread_active_.load(std::memory_order_acquire)) {
        return false;
    }
    if (emu_thread_.joinable()) {
        emu_thread_.join();
    }
    ReleaseOwnedFdLocked();
    bool expected = false;
    return exclusive_task_active_.compare_exchange_strong(expected, true,
                                                          std::memory_order_acq_rel);
}

void CoreRunner::EndExclusiveTask() {
    std::scoped_lock lock(control_mutex_);
    exclusive_task_active_.store(false, std::memory_order_release);
}

bool CoreRunner::IsExclusiveTaskActive() const {
    return exclusive_task_active_.load(std::memory_order_acquire);
}

void CoreRunner::WaitForBootEndLocked(std::unique_lock<std::mutex>& ctrl_lock) {
    control_cv_.wait(ctrl_lock, [this] { return !boot_in_progress_; });
}

LaunchResult CoreRunner::StartInternalLocked(std::unique_lock<std::mutex>& ctrl_lock,
                                             const std::string& rom_source,
                                             const std::string& display_name, int owned_fd) {
    // If a previous boot is already cancelling (user exited mid-load and quickly opened another
    // game), wait cleanly on the worker thread for that teardown to complete before proceeding.
    if (boot_in_progress_) {
        if (stop_requested_.load(std::memory_order_acquire)) {
            WaitForBootEndLocked(ctrl_lock);
        } else {
            if (owned_fd >= 0 && owned_fd != active_owned_fd_) {
                ::close(owned_fd);
            }
            const std::string err = "核心正在启动中，请稍候";
            return {false, LaunchErrorCode::BusyOrInvalidState, err};
        }
    }

    if (exclusive_task_active_.load(std::memory_order_acquire)) {
        if (owned_fd >= 0 && owned_fd != active_owned_fd_) {
            ::close(owned_fd);
        }
        const std::string err = "正在安装 CIA，请安装完成后再启动游戏";
        return {false, LaunchErrorCode::BusyOrInvalidState, err};
    }
    // Ensure any previous session is cleanly stopped first; release old fd only if different.
    const bool reusing_same_fd = (owned_fd >= 0 && owned_fd == active_owned_fd_);
    StopLocked(!reusing_same_fd);

    {
        std::scoped_lock surf_lock(surface_mutex_);
        if (!native_window_) {
            if (reusing_same_fd) {
                ReleaseOwnedFdLocked();
            } else if (owned_fd >= 0) {
                ::close(owned_fd);
            }
            const std::string err = "XComponent Surface 尚未就绪，请稍候重试";
            SetStatus(RunnerState::Idle, err, LaunchErrorCode::SurfaceNotReady, err);
            return {false, LaunchErrorCode::SurfaceNotReady, err};
        }
    }

    // Fast synchronous header & encryption validation (zero full-ROM copy)
    const LaunchResult precheck = ValidateRomSource(rom_source, display_name);
    if (!precheck.ok) {
        if (reusing_same_fd) {
            ReleaseOwnedFdLocked();
        } else if (owned_fd >= 0) {
            ::close(owned_fd);
        }
        SetStatus(RunnerState::Idle, "加载失败", precheck.code, precheck.message);
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "ROM precheck failed (code=%{public}d, name=%{public}s): %{public}s",
                     static_cast<int>(precheck.code), display_name.c_str(),
                     precheck.message.c_str());
        return precheck;
    }

    active_rom_source_ = rom_source;
    active_display_name_ = display_name;
    active_owned_fd_ = owned_fd;

    {
        std::scoped_lock plock(pause_mutex_);
        user_paused_.store(false, std::memory_order_release);
        bg_paused_.store(false, std::memory_order_release);
    }
    stop_requested_.store(false, std::memory_order_release);
    AudioCore::OHAudioSink::SetGlobalPaused(false);

    system_fps_.store(0.0, std::memory_order_relaxed);
    game_fps_.store(0.0, std::memory_order_relaxed);
    emulation_speed_.store(0.0, std::memory_order_relaxed);
    total_frames_.store(0, std::memory_order_relaxed);

    {
        std::scoped_lock block(boot_mutex_);
        boot_done_ = false;
        boot_result_ = {false, LaunchErrorCode::InternalError, "核心初始化未完成"};
    }

    const GraphicsBackend backend = GetGraphicsBackend();
    boot_in_progress_ = true;
    boot_in_progress_atomic_.store(true, std::memory_order_release);
    emu_thread_active_.store(true, std::memory_order_release);
    emu_thread_ = std::thread(&CoreRunner::EmulationThreadMain, this, rom_source, display_name,
                              backend);

    // Release control_mutex_ while waiting for system.Load() so UI callbacks (OnAppBackground,
    // RequestStop, OnSurfaceChanged) never block on slow storage/GPU initialization.
    ctrl_lock.unlock();

    LaunchResult final_boot_res{};
    {
        std::unique_lock<std::mutex> block(boot_mutex_);
        boot_cv_.wait(block, [this] { return boot_done_; });
        final_boot_res = boot_result_;
    }

    ctrl_lock.lock();
    boot_in_progress_ = false;
    boot_in_progress_atomic_.store(false, std::memory_order_release);

    if (!final_boot_res.ok || stop_requested_.load(std::memory_order_acquire)) {
        if (final_boot_res.ok) {
            // Cancelled right as boot finished; cleanly tear down the emulation thread.
            StopLocked(/*release_rom_source=*/true);
            final_boot_res = {false, LaunchErrorCode::InternalError, "启动已取消"};
        } else {
            if (emu_thread_.joinable()) {
                emu_thread_.join();
            }
            ReleaseOwnedFdLocked();
            SetStatus(RunnerState::Idle, "启动失败", final_boot_res.code, final_boot_res.message);
        }
        control_cv_.notify_all();
        return final_boot_res;
    }

    control_cv_.notify_all();
    return final_boot_res;
}

bool CoreRunner::Pause() {
    std::scoped_lock lock(control_mutex_);
    const auto cur = state_.load(std::memory_order_acquire);
    if (cur != RunnerState::Running && cur != RunnerState::Paused) {
        return false;
    }

    {
        std::scoped_lock plock(pause_mutex_);
        user_paused_.store(true, std::memory_order_release);
    }
    OhosInputHub::GetInstance().ResetAllInputs();
    AudioCore::OHAudioSink::SetGlobalPaused(true);
    system_fps_.store(0.0, std::memory_order_relaxed);
    game_fps_.store(0.0, std::memory_order_relaxed);
    emulation_speed_.store(0.0, std::memory_order_relaxed);
    SetStatus(RunnerState::Paused,
              std::string("已暂停 (") + BackendDisplayName(GetGraphicsBackend()) + ")");
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, "Emulation paused by user");
    return true;
}

bool CoreRunner::Resume() {
    std::scoped_lock lock(control_mutex_);
    const auto cur = state_.load(std::memory_order_acquire);
    if (cur == RunnerState::Running) {
        return true;
    }
    if (cur != RunnerState::Paused) {
        return false;
    }

    {
        std::scoped_lock plock(pause_mutex_);
        user_paused_.store(false, std::memory_order_release);
        bg_paused_.store(false, std::memory_order_release);
    }
    AudioCore::OHAudioSink::SetGlobalPaused(false);
    SetStatus(RunnerState::Running,
              std::string("运行中 (") + BackendDisplayName(GetGraphicsBackend()) +
                  " | FastInterp | CECD HLE)");
    pause_cv_.notify_all();
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, "Emulation resumed");
    return true;
}

LaunchResult CoreRunner::Restart() {
    std::unique_lock<std::mutex> lock(control_mutex_);
    if (boot_in_progress_) {
        const std::string msg = "核心正在启动中，请稍候重试";
        return {false, LaunchErrorCode::BusyOrInvalidState, msg};
    }
    if (active_rom_source_.empty()) {
        const std::string msg = "当前没有已加载的 ROM 会话，无法执行重启";
        return {false, LaunchErrorCode::BusyOrInvalidState, msg};
    }

    const std::string rom_source_copy = active_rom_source_;
    const std::string display_name_copy = active_display_name_;
    const int preserved_fd = active_owned_fd_;

    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Restarting emulation session for '%{public}s' (fd=%{public}d)",
                 display_name_copy.c_str(), preserved_fd);

    StopLocked(/*release_rom_source=*/false);
    return StartInternalLocked(lock, rom_source_copy, display_name_copy, preserved_fd);
}

void CoreRunner::RequestStop() {
    AudioCore::OHAudioSink::SetGlobalPaused(true);
    OhosInputHub::GetInstance().ResetAllInputs();
    {
        std::scoped_lock plock(pause_mutex_);
        stop_requested_.store(true, std::memory_order_release);
        user_paused_.store(false, std::memory_order_release);
        bg_paused_.store(false, std::memory_order_release);
        CancelPendingSaveStateLocked("模拟会话已停止，操作已取消", /*force_in_progress=*/false);
    }
    pause_cv_.notify_all();
    auto& system = Core::System::GetInstance();
    if (session_loaded_.load(std::memory_order_acquire) && system.IsPoweredOn()) {
        system.SendSignal(Core::System::Signal::Shutdown);
        system.NotifyPendingWork();
    }
}

void CoreRunner::Stop() {
    std::unique_lock<std::mutex> lock(control_mutex_);
    if (boot_in_progress_) {
        RequestStop();
        WaitForBootEndLocked(lock);
    }
    StopLocked(/*release_rom_source=*/true);
}

void CoreRunner::StopLocked(bool release_rom_source) {
    const auto cur = state_.load(std::memory_order_acquire);
    const bool active =
        (cur == RunnerState::Running || cur == RunnerState::Paused || cur == RunnerState::Stopping);

    if (active || emu_thread_.joinable()) {
        if (cur == RunnerState::Running || cur == RunnerState::Paused) {
            SetStatus(RunnerState::Stopping, "正在安全停止模拟线程并保存数据...");
        }
        AudioCore::OHAudioSink::SetGlobalPaused(true);
        OhosInputHub::GetInstance().ResetAllInputs();

        {
            std::scoped_lock plock(pause_mutex_);
            stop_requested_.store(true, std::memory_order_release);
            user_paused_.store(false, std::memory_order_release);
            bg_paused_.store(false, std::memory_order_release);
            CancelPendingSaveStateLocked("模拟会话已停止，操作已取消", /*force_in_progress=*/false);
        }
        pause_cv_.notify_all();

        auto& system = Core::System::GetInstance();
        if (active || system.IsPoweredOn()) {
            system.SendSignal(Core::System::Signal::Shutdown);
            system.NotifyPendingWork();
        }

        if (emu_thread_.joinable() && emu_thread_.get_id() != std::this_thread::get_id()) {
            emu_thread_.join();
        }

        system_fps_.store(0.0, std::memory_order_relaxed);
        game_fps_.store(0.0, std::memory_order_relaxed);
        emulation_speed_.store(0.0, std::memory_order_relaxed);

        // Retain any runtime error recorded by EmulationThreadMain when transitioning back to Idle
        LaunchErrorCode prev_code;
        std::string prev_err;
        {
            std::scoped_lock slock(state_mutex_);
            prev_code = last_error_code_;
            prev_err = last_error_;
        }
        SetStatus(RunnerState::Idle,
                  std::string("空闲 (") + BackendDisplayName(GetGraphicsBackend()) + ")",
                  prev_code, prev_err);
    }

    if (release_rom_source) {
        ReleaseOwnedFdLocked();
    }
}

void CoreRunner::OnAppBackground() {
    std::scoped_lock lock(control_mutex_);
    AudioCore::OHAudioSink::SetGlobalPaused(true);
    OhosGamepad::GetInstance().SetBackgrounded(true);
    OhosInputHub::GetInstance().ResetAllInputs();
    const auto cur = state_.load(std::memory_order_acquire);
    if (cur == RunnerState::Running) {
        {
            std::scoped_lock plock(pause_mutex_);
            bg_paused_.store(true, std::memory_order_release);
        }
        system_fps_.store(0.0, std::memory_order_relaxed);
        game_fps_.store(0.0, std::memory_order_relaxed);
        emulation_speed_.store(0.0, std::memory_order_relaxed);
        SetStatus(RunnerState::Paused, "已暂停（应用切至后台）");
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "App entered background: paused emulation & OHAudio");
    }
    // Flush any pending stdio file streams (saves/logs/config) on background transition
    (void)std::fflush(nullptr);
}

void CoreRunner::OnAppForeground() {
    std::scoped_lock lock(control_mutex_);
    OhosGamepad::GetInstance().SetBackgrounded(false);
    const bool was_bg_paused = bg_paused_.exchange(false, std::memory_order_acq_rel);
    const auto cur = state_.load(std::memory_order_acquire);
    if (cur == RunnerState::Paused && was_bg_paused &&
        !user_paused_.load(std::memory_order_acquire)) {
        AudioCore::OHAudioSink::SetGlobalPaused(false);
        SetStatus(RunnerState::Running,
                  std::string("运行中 (") + BackendDisplayName(GetGraphicsBackend()) +
                      " | FastInterp | CECD HLE)");
        pause_cv_.notify_all();
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "App returned to foreground: resumed emulation & OHAudio");
    }
}

void CoreRunner::UpdateCachedLayoutLocked() {
    cached_layout_ = ComputeOhosFramebufferLayout(surface_width_, surface_height_, layout_config_,
                                                  &cached_effective_mode_);
}

void CoreRunner::SetVirtualButton(Button3DS button, bool pressed) {
    OhosInputHub::GetInstance().SetVirtualButton(button, pressed);
}

void CoreRunner::SetVirtualAnalog(Analog3DS analog, float x, float y) {
    OhosInputHub::GetInstance().SetVirtualAnalog(analog, x, y);
}

void CoreRunner::SetMicBlowing(bool active) {
    OhosInputHub::GetInstance().SetMicBlowing(active);
}

void CoreRunner::ResetAllInputs() {
    OhosInputHub::GetInstance().ResetAllInputs();
}

bool CoreRunner::TouchDown(float x, float y) {
    if (!std::isfinite(x) || !std::isfinite(y)) {
        return false;
    }
    Layout::FramebufferLayout layout{};
    {
        std::scoped_lock lock(surface_mutex_);
        layout = cached_layout_;
    }
    if (!layout.bottom_screen_enabled) {
        return false;
    }
    const float left = static_cast<float>(layout.bottom_screen.left);
    const float right = static_cast<float>(layout.bottom_screen.right);
    const float top = static_cast<float>(layout.bottom_screen.top);
    const float bottom = static_cast<float>(layout.bottom_screen.bottom);
    const float width = right - left;
    const float height = bottom - top;
    if (width <= 0.0f || height <= 0.0f) {
        return false;
    }
    if (x < left || x >= right || y < top || y >= bottom) {
        return false;
    }

    const float nx = (x - left) / width;
    const float ny = (y - top) / height;
    OhosInputHub::GetInstance().SetTouchNormalized(nx, ny, /*is_new_press=*/true);
    return true;
}

bool CoreRunner::TouchMove(float x, float y) {
    auto& hub = OhosInputHub::GetInstance();
    if (!hub.IsTouchActive() || !std::isfinite(x) || !std::isfinite(y)) {
        return false;
    }
    Layout::FramebufferLayout layout{};
    {
        std::scoped_lock lock(surface_mutex_);
        layout = cached_layout_;
    }
    if (!layout.bottom_screen_enabled) {
        hub.ReleaseTouch();
        return false;
    }
    const float left = static_cast<float>(layout.bottom_screen.left);
    const float right = static_cast<float>(layout.bottom_screen.right);
    const float top = static_cast<float>(layout.bottom_screen.top);
    const float bottom = static_cast<float>(layout.bottom_screen.bottom);
    const float width = right - left;
    const float height = bottom - top;
    if (width <= 0.0f || height <= 0.0f) {
        hub.ReleaseTouch();
        return false;
    }

    // Clamp active drag to the bottom screen bounds for smooth stylus tracking near edges
    const float clamped_x = std::clamp(x, left, right - 1.0f);
    const float clamped_y = std::clamp(y, top, bottom - 1.0f);
    const float nx = (clamped_x - left) / width;
    const float ny = (clamped_y - top) / height;
    hub.SetTouchNormalized(nx, ny, /*is_new_press=*/false);
    return true;
}

void CoreRunner::TouchUp() {
    OhosInputHub::GetInstance().ReleaseTouch();
}

ScreenLayoutMetrics CoreRunner::SetScreenLayout(ScreenLayoutMode mode, bool swap_screen,
                                                const SafeAreaInsets& safe_area) {
    std::scoped_lock lock(surface_mutex_);
    layout_config_.mode = mode;
    layout_config_.swap_screen = swap_screen;
    layout_config_.safe_area.top = std::max(0, safe_area.top);
    layout_config_.safe_area.bottom = std::max(0, safe_area.bottom);
    layout_config_.safe_area.left = std::max(0, safe_area.left);
    layout_config_.safe_area.right = std::max(0, safe_area.right);
    UpdateCachedLayoutLocked();

    if (window_) {
        const bool apply_immediately =
            (state_.load(std::memory_order_acquire) != RunnerState::Running);
        window_->SetLayoutConfig(layout_config_, apply_immediately);
    }

    // Cancel any active touch if the bottom screen moved or became hidden
    if (!cached_layout_.bottom_screen_enabled) {
        OhosInputHub::GetInstance().ReleaseTouch();
    }

    return BuildScreenLayoutMetrics(cached_layout_, layout_config_, cached_effective_mode_);
}

ScreenLayoutMetrics CoreRunner::SetSafeAreaInsets(const SafeAreaInsets& safe_area) {
    std::scoped_lock lock(surface_mutex_);
    return SetScreenLayout(layout_config_.mode, layout_config_.swap_screen, safe_area);
}

ScreenLayoutMetrics CoreRunner::GetScreenLayoutMetrics() const {
    std::scoped_lock lock(surface_mutex_);
    return BuildScreenLayoutMetrics(cached_layout_, layout_config_, cached_effective_mode_);
}

GamepadStatus CoreRunner::GetGamepadStatus() const {
    return OhosGamepad::GetInstance().GetStatus();
}

GamepadLastKeyEvent CoreRunner::GetLastPressedGamepadKey() const {
    return OhosGamepad::GetInstance().GetLastPressedKey();
}

void CoreRunner::DispatchGamepadKeyEvent(int32_t key_code, bool pressed) {
    OhosGamepad::GetInstance().HandleHostKeyEvent(key_code, pressed);
}

bool CoreRunner::SetGamepadButtonMapping(int32_t physical_key_code, int32_t button_3ds) {
    return OhosGamepad::GetInstance().SetButtonMapping(physical_key_code, button_3ds);
}

std::vector<GamepadButtonBinding> CoreRunner::GetGamepadButtonMapping() const {
    return OhosGamepad::GetInstance().GetButtonMapping();
}

void CoreRunner::ResetGamepadMapping() {
    OhosGamepad::GetInstance().ResetMapping();
}

void CoreRunner::SetSwitchProFixEnabled(bool enabled) {
    OhosGamepad::GetInstance().SetSwitchProFixEnabled(enabled);
}

bool CoreRunner::IsSwitchProFixEnabled() const {
    return OhosGamepad::GetInstance().IsSwitchProFixEnabled();
}

std::string CoreRunner::BuildSaveStatePath(uint64_t title_id, uint32_t slot) {
    return fmt::format("{}{:016X}.{:02d}.cst",
                       FileUtil::GetUserPath(FileUtil::UserPath::StatesDir), title_id, slot);
}

void CoreRunner::CancelPendingSaveStateLocked(const std::string& reason, bool force_in_progress) {
    if (!pending_savestate_.completed && (force_in_progress || !pending_savestate_.in_progress)) {
        pending_savestate_.op = SaveStateOp::None;
        pending_savestate_.in_progress = false;
        pending_savestate_.completed = true;
        pending_savestate_.result = {false, SaveStateErrorCode::NotRunning, reason};
        savestate_cv_.notify_all();
    }
}

SaveStateResult CoreRunner::SaveState(int32_t slot) {
    return ExecuteSaveStateRequest(SaveStateOp::Save, slot);
}

SaveStateResult CoreRunner::LoadState(int32_t slot) {
    return ExecuteSaveStateRequest(SaveStateOp::Load, slot);
}

SaveStateResult CoreRunner::ExecuteSaveStateRequest(SaveStateOp op, int32_t slot) {
    const auto req_start = std::chrono::steady_clock::now();
    const char* op_name = (op == SaveStateOp::Save) ? "SaveState" : "LoadState";

    if (slot < kMinSaveStateSlot || slot > kMaxSaveStateSlot) {
        return {false, SaveStateErrorCode::InvalidSlot,
                "即时存档槽位无效（仅支持 1 ~ 2 号槽位）"};
    }

    // Hold control_mutex_ only briefly to validate lifecycle state and snapshot title_id.
    // Never hold control_mutex_ across the condition wait so OnAppBackground/Stop cannot deadlock.
    uint64_t tid = 0;
    {
        std::scoped_lock lock(control_mutex_);
        const auto cur = state_.load(std::memory_order_acquire);
        if ((cur != RunnerState::Running && cur != RunnerState::Paused) ||
            !session_loaded_.load(std::memory_order_acquire) || !emu_thread_.joinable()) {
            return {false, SaveStateErrorCode::NotRunning,
                    "当前没有运行或暂停中的游戏会话，无法执行即时存档操作"};
        }
        tid = active_title_id_.load(std::memory_order_acquire);
    }

    const uint32_t u_slot = static_cast<uint32_t>(slot);
    int64_t precheck_ms = 0;

    if (op == SaveStateOp::Load) {
        const auto precheck_start = std::chrono::steady_clock::now();
        const std::string path = BuildSaveStatePath(tid, u_slot);
        if (!FileUtil::Exists(path)) {
            return {false, SaveStateErrorCode::SlotNotFound,
                    "槽位 " + std::to_string(slot) + " 暂无即时存档"};
        }
        const Core::SaveStateInfo info = Core::GetSaveStateInfo(tid, 0, u_slot);
        precheck_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                          std::chrono::steady_clock::now() - precheck_start)
                          .count();
        if (info.slot != u_slot) {
            return {false, SaveStateErrorCode::IoError,
                    "槽位 " + std::to_string(slot) + " 的即时存档文件损坏或与当前游戏不匹配"};
        }
        if (info.status == Core::SaveStateInfo::ValidationStatus::BuildMismatch) {
            return {false, SaveStateErrorCode::BuildMismatch,
                    "该即时存档来自不兼容的核心构建版本，无法读取"};
        }
    }

    uint64_t my_request_id = 0;
    std::unique_lock<std::mutex> plock(pause_mutex_);
    if (stop_requested_.load(std::memory_order_acquire) ||
        !session_loaded_.load(std::memory_order_acquire)) {
        return {false, SaveStateErrorCode::NotRunning,
                "当前没有运行或暂停中的游戏会话，无法执行即时存档操作"};
    }
    if (!pending_savestate_.completed || pending_savestate_.in_progress) {
        return {false, SaveStateErrorCode::Busy, "已有即时存档任务正在执行，请稍候"};
    }

    my_request_id = next_savestate_request_id_++;
    pending_savestate_.op = op;
    pending_savestate_.slot = u_slot;
    pending_savestate_.request_id = my_request_id;
    pending_savestate_.in_progress = false;
    pending_savestate_.completed = false;
    pending_savestate_.enqueued_at = std::chrono::steady_clock::now();
    pending_savestate_.result = {false, SaveStateErrorCode::InternalError, "操作未完成"};

    // Wake EmulationThreadMain whether it is sleeping in Paused state or in Running frame_limiter
    pause_cv_.notify_all();
    Core::System::GetInstance().NotifyPendingWork();

    const bool finished = savestate_cv_.wait_for(plock, std::chrono::seconds(20), [&] {
        return pending_savestate_.completed || pending_savestate_.request_id != my_request_id;
    });

    const int64_t total_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                                 std::chrono::steady_clock::now() - req_start)
                                 .count();

    if (!finished) {
        if (pending_savestate_.request_id == my_request_id && !pending_savestate_.in_progress) {
            // Still queued and never started on EmulationThread; cancel cleanly.
            pending_savestate_.op = SaveStateOp::None;
            pending_savestate_.completed = true;
        }
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "[SaveStatePerf] op=%{public}s slot=%{public}u TIMEOUT precheck=%{public}lldms "
                     "total=%{public}lldms in_progress=%{public}d",
                     op_name, u_slot, static_cast<long long>(precheck_ms),
                     static_cast<long long>(total_ms), pending_savestate_.in_progress ? 1 : 0);
        return {false, SaveStateErrorCode::AsyncPendingTimeout, "即时存档任务等待超时"};
    }

    if (pending_savestate_.request_id != my_request_id) {
        return {false, SaveStateErrorCode::NotRunning, "模拟会话已停止，操作已取消"};
    }

    SaveStateResult res = pending_savestate_.result;
    plock.unlock();

    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "[SaveStatePerf] op=%{public}s slot=%{public}u ok=%{public}d code=%{public}d "
                 "precheck=%{public}lldms total=%{public}lldms",
                 op_name, u_slot, res.ok ? 1 : 0, static_cast<int>(res.code),
                 static_cast<long long>(precheck_ms), static_cast<long long>(total_ms));
    return res;
}

void CoreRunner::ProcessPendingSaveStateOnEmuThread() {
    SaveStateOp op = SaveStateOp::None;
    uint32_t slot = 0;
    std::chrono::steady_clock::time_point enqueued_at{};
    {
        std::scoped_lock plock(pause_mutex_);
        if (pending_savestate_.completed || pending_savestate_.in_progress ||
            pending_savestate_.op == SaveStateOp::None) {
            return;
        }
        op = pending_savestate_.op;
        slot = pending_savestate_.slot;
        enqueued_at = pending_savestate_.enqueued_at;
        pending_savestate_.in_progress = true;
    }

    const auto emu_start = std::chrono::steady_clock::now();
    const int64_t queue_wait_ms =
        std::chrono::duration_cast<std::chrono::milliseconds>(emu_start - enqueued_at).count();

    auto complete_task = [this](SaveStateResult res) {
        {
            std::scoped_lock plock(pause_mutex_);
            pending_savestate_.op = SaveStateOp::None;
            pending_savestate_.in_progress = false;
            pending_savestate_.result = std::move(res);
            pending_savestate_.completed = true;
        }
        savestate_cv_.notify_all();
    };

    auto& system = Core::System::GetInstance();
    if (!system.IsPoweredOn()) {
        complete_task({false, SaveStateErrorCode::NotRunning, "核心尚未上电，无法存取即时存档"});
        return;
    }

    // Drain any in-flight kernel async operations before snapshotting/restoring core state
    const auto wait_start = std::chrono::steady_clock::now();
    while (system.KernelRunning() && system.Kernel().AreAsyncOperationsPending()) {
        if (stop_requested_.load(std::memory_order_acquire)) {
            complete_task({false, SaveStateErrorCode::NotRunning, "模拟正在停止，操作已取消"});
            return;
        }
        if (std::chrono::steady_clock::now() - wait_start > std::chrono::seconds(5)) {
            complete_task({false, SaveStateErrorCode::AsyncPendingTimeout,
                           "核心存在未完成的异步操作，暂时无法存取即时存档"});
            return;
        }
        const auto step_res = system.RunLoop();
        if (step_res == Core::System::ResultStatus::ShutdownRequested) {
            complete_task({false, SaveStateErrorCode::NotRunning, "模拟已请求关闭"});
            return;
        }
    }
    const int64_t async_drain_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                                       std::chrono::steady_clock::now() - wait_start)
                                       .count();

    const bool is_save = (op == SaveStateOp::Save);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Executing %{public}s on EmulationThread (slot=%{public}u, paused=%{public}d, "
                 "queue_wait=%{public}lldms, async_drain=%{public}lldms)",
                 is_save ? "SaveState" : "LoadState", slot, IsPauseRequested() ? 1 : 0,
                 static_cast<long long>(queue_wait_ms), static_cast<long long>(async_drain_ms));

    try {
        if (window_) {
            window_->MakeCurrent();
        }
        if (is_save) {
            const auto core_start = std::chrono::steady_clock::now();
            system.SaveState(slot);
            const auto flush_start = std::chrono::steady_clock::now();
            (void)std::fflush(nullptr);
            const auto done_time = std::chrono::steady_clock::now();

            const int64_t core_exec_ms =
                std::chrono::duration_cast<std::chrono::milliseconds>(flush_start - core_start)
                    .count();
            const int64_t flush_ms =
                std::chrono::duration_cast<std::chrono::milliseconds>(done_time - flush_start)
                    .count();
            const int64_t total_emu_ms =
                std::chrono::duration_cast<std::chrono::milliseconds>(done_time - emu_start)
                    .count();

            OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                         "[SaveStatePerf] EmulationThread SaveState slot=%{public}u "
                         "queue_wait=%{public}lldms async_drain=%{public}lldms "
                         "core_save=%{public}lldms fflush=%{public}lldms emu_total=%{public}lldms",
                         slot, static_cast<long long>(queue_wait_ms),
                         static_cast<long long>(async_drain_ms),
                         static_cast<long long>(core_exec_ms), static_cast<long long>(flush_ms),
                         static_cast<long long>(total_emu_ms));
            complete_task({true, SaveStateErrorCode::Success,
                           "已保存至槽位 " + std::to_string(slot)});
        } else {
            const bool prev_audio_paused = AudioCore::OHAudioSink::IsGlobalPaused();
            AudioCore::OHAudioSink::SetGlobalPaused(true);
            SCOPE_EXIT({
                if (!prev_audio_paused && !IsPauseRequested()) {
                    AudioCore::OHAudioSink::SetGlobalPaused(false);
                }
            });

            const auto core_start = std::chrono::steady_clock::now();
            // Hold surface_mutex_ across LoadState so GLPresent thread cannot touch GPU
            // while System::serialize tears down and reinitializes GPU/renderer.
            {
                std::scoped_lock surf_lock(surface_mutex_);
                system.LoadState(slot);
            }
            const auto post_load_time = std::chrono::steady_clock::now();
            if (window_) {
                window_->MakeCurrent();
            }
            OhosInputHub::GetInstance().ReleaseTouch();
            const auto done_time = std::chrono::steady_clock::now();

            const int64_t core_exec_ms =
                std::chrono::duration_cast<std::chrono::milliseconds>(post_load_time - core_start)
                    .count();
            const int64_t total_emu_ms =
                std::chrono::duration_cast<std::chrono::milliseconds>(done_time - emu_start)
                    .count();

            OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                         "[SaveStatePerf] EmulationThread LoadState slot=%{public}u "
                         "queue_wait=%{public}lldms async_drain=%{public}lldms "
                         "core_load=%{public}lldms emu_total=%{public}lldms",
                         slot, static_cast<long long>(queue_wait_ms),
                         static_cast<long long>(async_drain_ms),
                         static_cast<long long>(core_exec_ms),
                         static_cast<long long>(total_emu_ms));
            complete_task({true, SaveStateErrorCode::Success,
                           "已读取槽位 " + std::to_string(slot)});
        }
    } catch (const std::exception& ex) {
        const std::string err = std::string(is_save ? "保存即时存档失败: " : "读取即时存档失败: ") +
                                ex.what();
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "%{public}s", err.c_str());
        complete_task({false, SaveStateErrorCode::IoError, err});
    } catch (...) {
        const std::string err = is_save ? "保存即时存档时发生未知错误" : "读取即时存档时发生未知错误";
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "%{public}s", err.c_str());
        complete_task({false, SaveStateErrorCode::InternalError, err});
    }
}

bool CoreRunner::DeleteSaveState(int32_t slot) {
    if (slot < kMinSaveStateSlot || slot > kMaxSaveStateSlot) {
        return false;
    }
    std::scoped_lock lock(control_mutex_);
    if (!session_loaded_.load(std::memory_order_acquire)) {
        return false;
    }
    {
        std::scoped_lock plock(pause_mutex_);
        if (!pending_savestate_.completed || pending_savestate_.in_progress) {
            return false;
        }
    }
    const uint64_t tid = active_title_id_.load(std::memory_order_acquire);
    const std::string path = BuildSaveStatePath(tid, static_cast<uint32_t>(slot));
    if (!FileUtil::Exists(path)) {
        return false;
    }
    const bool ok = FileUtil::Delete(path);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "DeleteSaveState slot=%{public}d ok=%{public}d", slot, ok ? 1 : 0);
    return ok;
}

std::vector<SaveStateSlotInfo> CoreRunner::ListSaveStates() const {
    if (!session_loaded_.load(std::memory_order_acquire)) {
        return {};
    }
    const uint64_t tid = active_title_id_.load(std::memory_order_acquire);

    std::vector<SaveStateSlotInfo> slots;
    slots.reserve(kMaxSaveStateSlot - kMinSaveStateSlot + 1);
    for (int32_t slot = kMinSaveStateSlot; slot <= kMaxSaveStateSlot; ++slot) {
        SaveStateSlotInfo entry{};
        entry.slot = slot;

        const uint32_t u_slot = static_cast<uint32_t>(slot);
        const std::string path = BuildSaveStatePath(tid, u_slot);
        if (!FileUtil::Exists(path)) {
            entry.exists = false;
            entry.timestamp_ms = 0;
            entry.status = "empty";
            slots.push_back(std::move(entry));
            continue;
        }

        const Core::SaveStateInfo info = Core::GetSaveStateInfo(tid, 0, u_slot);
        entry.exists = true;
        if (info.slot == u_slot) {
            entry.timestamp_ms = static_cast<int64_t>(info.time) * 1000LL;
            // Core::System::LoadState() only rejects BuildMismatch; RevisionMismatch means a
            // different git commit within the same compatible build_version and remains loadable.
            entry.status =
                (info.status != Core::SaveStateInfo::ValidationStatus::BuildMismatch) ? "ok"
                                                                                      : "outdated";
        } else {
            entry.timestamp_ms = 0;
            entry.status = "outdated";
        }
        slots.push_back(std::move(entry));
    }
    return slots;
}

std::string CoreRunner::GetActiveTitleId() const {
    if (!session_loaded_.load(std::memory_order_acquire)) {
        return {};
    }
    const uint64_t tid = active_title_id_.load(std::memory_order_acquire);
    if (tid == 0) {
        return {};
    }
    return fmt::format("{:016X}", tid);
}

std::vector<CheatEntryInfo> CoreRunner::GetCheats() const {
    std::scoped_lock lock(cheats_api_mutex_);
    if (!session_loaded_.load(std::memory_order_acquire)) {
        return {};
    }
    const auto cheats = Core::System::GetInstance().CheatEngine().GetCheats();
    std::vector<CheatEntryInfo> out;
    out.reserve(cheats.size());
    for (size_t i = 0; i < cheats.size(); ++i) {
        if (!cheats[i]) {
            continue;
        }
        CheatEntryInfo entry{};
        entry.index = static_cast<int32_t>(i);
        entry.name = cheats[i]->GetName();
        entry.code = cheats[i]->GetCode();
        while (!entry.code.empty() && entry.code.back() == '\n') {
            entry.code.pop_back();
        }
        entry.comments = cheats[i]->GetComments();
        while (!entry.comments.empty() && entry.comments.back() == '\n') {
            entry.comments.pop_back();
        }
        entry.enabled = cheats[i]->IsEnabled();
        out.push_back(std::move(entry));
    }
    return out;
}

bool CoreRunner::SetCheatEnabled(int32_t index, bool enabled) {
    std::scoped_lock lock(cheats_api_mutex_);
    if (!session_loaded_.load(std::memory_order_acquire) || index < 0) {
        return false;
    }
    auto& engine = Core::System::GetInstance().CheatEngine();
    const auto cheats = engine.GetCheats();
    const size_t idx = static_cast<size_t>(index);
    if (idx >= cheats.size() || !cheats[idx]) {
        return false;
    }
    cheats[idx]->SetEnabled(enabled);
    const uint64_t tid = active_title_id_.load(std::memory_order_acquire);
    engine.SaveCheatFile(tid);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "SetCheatEnabled tid=%{public}016llX idx=%{public}d enabled=%{public}d",
                 static_cast<unsigned long long>(tid), index, enabled ? 1 : 0);
    return true;
}

bool CoreRunner::SetAllCheatsEnabled(bool enabled) {
    std::scoped_lock lock(cheats_api_mutex_);
    if (!session_loaded_.load(std::memory_order_acquire)) {
        return false;
    }
    auto& engine = Core::System::GetInstance().CheatEngine();
    const auto cheats = engine.GetCheats();
    for (const auto& cheat : cheats) {
        if (cheat) {
            cheat->SetEnabled(enabled);
        }
    }
    if (!cheats.empty()) {
        const uint64_t tid = active_title_id_.load(std::memory_order_acquire);
        engine.SaveCheatFile(tid);
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "SetAllCheatsEnabled tid=%{public}016llX enabled=%{public}d count=%{public}zu",
                     static_cast<unsigned long long>(tid), enabled ? 1 : 0, cheats.size());
    }
    return true;
}

int32_t CoreRunner::AddCheat(const std::string& name, const std::string& code,
                             const std::string& comments, bool enabled) {
    const std::string clean_name = SanitizeCheatName(name);
    std::string normalized_code;
    if (clean_name.empty() || !NormalizeGatewayCheatCode(code, normalized_code)) {
        return -1;
    }
    const std::string clean_comments = SanitizeCheatComments(comments);

    std::scoped_lock lock(cheats_api_mutex_);
    if (!session_loaded_.load(std::memory_order_acquire)) {
        return -1;
    }
    auto& engine = Core::System::GetInstance().CheatEngine();
    auto cheat =
        std::make_shared<Cheats::GatewayCheat>(clean_name, normalized_code, clean_comments);
    cheat->SetEnabled(enabled);
    engine.AddCheat(std::move(cheat));
    const uint64_t tid = active_title_id_.load(std::memory_order_acquire);
    engine.SaveCheatFile(tid);
    const int32_t new_index = static_cast<int32_t>(engine.GetCheats().size()) - 1;
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "AddCheat tid=%{public}016llX idx=%{public}d enabled=%{public}d name=%{public}s",
                 static_cast<unsigned long long>(tid), new_index, enabled ? 1 : 0,
                 clean_name.c_str());
    return new_index;
}

bool CoreRunner::UpdateCheat(int32_t index, const std::string& name, const std::string& code,
                             const std::string& comments, bool enabled) {
    const std::string clean_name = SanitizeCheatName(name);
    std::string normalized_code;
    if (index < 0 || clean_name.empty() || !NormalizeGatewayCheatCode(code, normalized_code)) {
        return false;
    }
    const std::string clean_comments = SanitizeCheatComments(comments);

    std::scoped_lock lock(cheats_api_mutex_);
    if (!session_loaded_.load(std::memory_order_acquire)) {
        return false;
    }
    auto& engine = Core::System::GetInstance().CheatEngine();
    const size_t idx = static_cast<size_t>(index);
    if (idx >= engine.GetCheats().size()) {
        return false;
    }
    auto cheat =
        std::make_shared<Cheats::GatewayCheat>(clean_name, normalized_code, clean_comments);
    cheat->SetEnabled(enabled);
    engine.UpdateCheat(idx, std::move(cheat));
    const uint64_t tid = active_title_id_.load(std::memory_order_acquire);
    engine.SaveCheatFile(tid);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "UpdateCheat tid=%{public}016llX idx=%{public}d enabled=%{public}d",
                 static_cast<unsigned long long>(tid), index, enabled ? 1 : 0);
    return true;
}

bool CoreRunner::RemoveCheat(int32_t index) {
    std::scoped_lock lock(cheats_api_mutex_);
    if (!session_loaded_.load(std::memory_order_acquire) || index < 0) {
        return false;
    }
    auto& engine = Core::System::GetInstance().CheatEngine();
    const size_t idx = static_cast<size_t>(index);
    if (idx >= engine.GetCheats().size()) {
        return false;
    }
    engine.RemoveCheat(idx);
    const uint64_t tid = active_title_id_.load(std::memory_order_acquire);
    engine.SaveCheatFile(tid);
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "RemoveCheat tid=%{public}016llX idx=%{public}d",
                 static_cast<unsigned long long>(tid), index);
    return true;
}

void CoreRunner::PresentThreadMain() {
    Common::SetCurrentThreadName("AzaharGLPresent");
    while (!present_stop_.load(std::memory_order_acquire)) {
        if (!window_ || !window_->WaitForFrame(std::chrono::milliseconds(50))) {
            continue;
        }
        // Always consume any pending surface rebind before the pause check so WaitForFrame
        // never spins while paused.
        if (window_->HasPendingSurfaceRebind()) {
            std::scoped_lock lock(surface_mutex_);
            if (present_stop_.load(std::memory_order_acquire) ||
                stop_requested_.load(std::memory_order_acquire) || !window_) {
                break;
            }
            window_->ProcessPendingSurfaceRebind();
        }
        if (IsPauseRequested()) {
            continue;
        }
        std::scoped_lock lock(surface_mutex_);
        if (present_stop_.load(std::memory_order_acquire) ||
            stop_requested_.load(std::memory_order_acquire) || !window_ || !native_window_) {
            break;
        }
        window_->TryPresenting();
    }
    if (window_) {
        window_->DonePresenting();
    }
}

void CoreRunner::EmulationThreadMain(std::string rom_source, std::string display_name,
                                     GraphicsBackend backend) {
    Common::SetCurrentThreadName("AzaharEmuThread");
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "EmulationThread starting: backend=%{public}s cpu=FastInterp(no-JIT) cecd=HLE "
                 "audio=OHAudio rom=%{public}s",
                 BackendDisplayName(backend), display_name.c_str());

    auto& system = Core::System::GetInstance();
    ApplyCoreSettings(backend);
    InputCommon::Init();
    OhosInputHub::RegisterInputFactories();
    OhosInputHub::GetInstance().ResetAllInputs();

    bool system_loaded = false;
    bool boot_signaled = false;
    auto signal_boot = [&](bool ok, LaunchErrorCode code, const std::string& msg) {
        if (boot_signaled) {
            return;
        }
        {
            std::scoped_lock block(boot_mutex_);
            boot_result_ = {ok, code, msg};
            boot_done_ = true;
        }
        boot_signaled = true;
        boot_cv_.notify_all();
    };

    auto cleanup = [&]() {
        session_loaded_.store(false, std::memory_order_release);
        {
            // Drain any in-flight NAPI CheatEngine call before clearing active_title_id_ and
            // shutting down Core::System so in-flight SaveCheatFile() writes to the real Title ID.
            std::scoped_lock clock(cheats_api_mutex_);
            active_title_id_.store(0, std::memory_order_release);
        }
        {
            std::scoped_lock plock(pause_mutex_);
            CancelPendingSaveStateLocked("模拟线程已退出，即时存档任务已取消",
                                         /*force_in_progress=*/true);
        }
        AudioCore::OHAudioSink::SetGlobalPaused(true);
        OhosInputHub::GetInstance().ResetAllInputs();
        present_stop_.store(true, std::memory_order_release);
        if (window_) {
            window_->StopPresenting();
        }
        if (present_thread_.joinable()) {
            present_thread_.join();
        }

        {
            std::scoped_lock lock(surface_mutex_);
            if (window_) {
                window_->DoneCurrent();
            }
            if (system_loaded || system.IsPoweredOn()) {
                system.Shutdown();
            }
            window_.reset();
        }
        OhosInputHub::GetInstance().ResetAllInputs();
        OhosInputHub::UnregisterInputFactories();
        InputCommon::Shutdown();
        // Guarantee all C stdio buffers (sdmc/ & nand/ saves, config, logs) are flushed to sandbox
        (void)std::fflush(nullptr);
    };
    SCOPE_EXIT({
        signal_boot(false, LaunchErrorCode::InternalError, "模拟线程意外提前退出");
        cleanup();
        // Mark emulation thread fully torn down only after system.Shutdown() finishes so
        // TryBeginExclusiveTask() never races with cleanup. active_owned_fd_ stays managed
        // exclusively under control_mutex_ (Stop / Start / TryBeginExclusiveTask) to prevent
        // AB-BA deadlocks with StopLocked() joining emu_thread_.
        emu_thread_active_.store(false, std::memory_order_release);
    });

    u64 program_id = 0;
    try {
        if (stop_requested_.load(std::memory_order_acquire)) {
            signal_boot(false, LaunchErrorCode::InternalError, "启动已取消");
            return;
        }

        // Snapshot native_window_ and create EmuWindow under surface_mutex_, then release
        // surface_mutex_ before heavy system.Load() so UI rotation/exit callbacks never stall.
        // EmuWindow_OHOS takes its own OH_NativeWindow_NativeObjectReference on host_window.
        {
            std::scoped_lock surf_lock(surface_mutex_);
            if (!native_window_) {
                signal_boot(false, LaunchErrorCode::SurfaceNotReady,
                            "Surface 已销毁，终止启动");
                return;
            }

            FileUtil::SetCurrentRomPath(rom_source);
            auto early_loader = Loader::GetLoader(rom_source);
            if (early_loader) {
                early_loader->ReadProgramId(program_id);
                system.RegisterAppLoaderEarly(early_loader);
            }

            system.ApplySettings();
            Settings::LogSettings();

            if (backend == GraphicsBackend::Vulkan) {
                window_ = std::make_unique<EmuWindow_OHOS_Vulkan>(native_window_, surface_width_,
                                                                  surface_height_, layout_config_);
            } else {
                window_ = std::make_unique<EmuWindow_OHOS_GLES>(system, native_window_,
                                                                surface_width_, surface_height_,
                                                                layout_config_);
            }

            if (!window_ || !window_->IsValid()) {
                const std::string err = std::string(BackendDisplayName(backend)) +
                                        " 窗口/上下文创建失败（可切换另一图形后端重试）";
                OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "%{public}s", err.c_str());
                signal_boot(false, LaunchErrorCode::GraphicsInitFailed, err);
                return;
            }
        }

        if (stop_requested_.load(std::memory_order_acquire)) {
            signal_boot(false, LaunchErrorCode::InternalError, "启动已取消");
            return;
        }

        // Clear any stale callback before initial Load (PresentThread has not started yet);
        // we re-register surface_mutex_ protection right after Load for runtime LoadState/reset.
        system.RegisterOnInitCallback(nullptr);
        Frontend::RegisterDefaultApplets(system);
        system.RegisterMicPermissionCheck([] { return false; });

        window_->MakeCurrent();

        const auto load_res = system.Load(*window_, rom_source, nullptr);
        if (load_res != Core::System::ResultStatus::Success) {
            const std::string details = system.GetStatusDetails();
            const std::string err = std::string(CoreResultToMessage(load_res)) +
                                    (details.empty() ? "" : (" [" + details + "]"));
            OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                         "system.Load failed (code=%{public}u): %{public}s",
                         static_cast<unsigned>(load_res), err.c_str());
            signal_boot(false, MapCoreResultToErrorCode(load_res), err);
            return;
        }
        system_loaded = true;
        if (stop_requested_.load(std::memory_order_acquire)) {
            signal_boot(false, LaunchErrorCode::InternalError, "启动已取消");
            return;
        }

        u64 loaded_title_id = program_id;
        (void)system.GetAppLoader().ReadProgramId(loaded_title_id);
        active_title_id_.store(loaded_title_id, std::memory_order_release);
        session_loaded_.store(true, std::memory_order_release);
        system.GPU().ApplyPerProgramSettings(loaded_title_id);

        // Protect any post-boot reinitialization (e.g. LoadState) against PresentThreadMain
        system.RegisterOnInitCallback([this](bool init_start) {
            if (init_start) {
                surface_mutex_.lock();
            } else {
                surface_mutex_.unlock();
            }
        });
    } catch (const std::exception& ex) {
        const std::string hint =
            backend == GraphicsBackend::Vulkan ? "（建议切换至 OpenGL ES 3.2 重试）" : "";
        const std::string err =
            std::string(BackendDisplayName(backend)) + " 初始化异常: " + ex.what() + hint;
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "Exception during core/renderer init: %{public}s", err.c_str());
        signal_boot(false, LaunchErrorCode::GraphicsInitFailed, err);
        return;
    }

    // Transition into Running (or Paused if backgrounded during boot) and unblock Start*()
    if (IsPauseRequested()) {
        SetStatus(RunnerState::Paused,
                  std::string("已暂停 (") + BackendDisplayName(backend) + ")");
    } else {
        SetStatus(RunnerState::Running,
                  std::string("运行中 (") + BackendDisplayName(backend) +
                      " | FastInterp | CECD HLE)");
    }
    signal_boot(true, LaunchErrorCode::Success, "OK");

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
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Emulation loop running (%{public}s, rom=%{public}s)",
                 BackendDisplayName(backend), display_name.c_str());

    auto last_stat_time = std::chrono::steady_clock::now();
    uint64_t loop_slices = 0;

    while (!stop_requested_.load(std::memory_order_relaxed)) {
        ProcessPendingSaveStateOnEmuThread();
        if (frame_limit_dirty_.exchange(false, std::memory_order_acq_rel)) {
            const bool fl = frame_limit_enabled_.load(std::memory_order_acquire);
            Settings::values.frame_limit.SetValue(fl ? 100.0 : 0.0);
        }

        if (IsPauseRequested()) {
            bool has_save_task = false;
            {
                std::unique_lock<std::mutex> plock(pause_mutex_);
                pause_cv_.wait(plock, [this] {
                    return !IsPauseRequested() ||
                           stop_requested_.load(std::memory_order_acquire) ||
                           (!pending_savestate_.completed &&
                            pending_savestate_.op != SaveStateOp::None);
                });
                has_save_task = (!pending_savestate_.completed &&
                                 pending_savestate_.op != SaveStateOp::None);
            }
            if (stop_requested_.load(std::memory_order_acquire)) {
                break;
            }
            if (has_save_task) {
                // Execute single Save/Load task cleanly on EmulationThread, then stay Paused
                ProcessPendingSaveStateOnEmuThread();
                continue;
            }
            if (window_) {
                window_->PollEvents();
            }
            (void)system.GetAndResetPerfStats();
            last_stat_time = std::chrono::steady_clock::now();
            continue;
        }

        const auto run_res = system.RunLoop();
        if (run_res == Core::System::ResultStatus::ShutdownRequested) {
            break;
        }
        if (run_res != Core::System::ResultStatus::Success) {
            const std::string err =
                std::string("运行中断: ") + CoreResultToMessage(run_res) +
                (system.GetStatusDetails().empty() ? "" : (" " + system.GetStatusDetails()));
            SetStatus(RunnerState::Idle, "运行出错", MapCoreResultToErrorCode(run_res), err);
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
            const uint64_t delta_frames =
                static_cast<uint64_t>(std::llround(sys_fps * elapsed_ms / 1000.0));
            const uint64_t approx_frames =
                total_frames_.fetch_add(delta_frames, std::memory_order_relaxed) + delta_frames;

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
    SetStatus(RunnerState::Idle,
              std::string("空闲 (") + BackendDisplayName(backend) + ")");
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "EmulationThread exited cleanly (saves synced)");
}

void CoreRunner::SetStatus(RunnerState state, const std::string& text, LaunchErrorCode err_code,
                           const std::string& error) {
    std::scoped_lock lock(state_mutex_);
    state_.store(state, std::memory_order_release);
    status_text_ = text;
    last_error_code_ = err_code;
    last_error_ = error;
}

RuntimeStats CoreRunner::GetRuntimeStats() const {
    RuntimeStats out{};
    out.state = static_cast<int32_t>(state_.load(std::memory_order_acquire));
    out.backend = static_cast<int32_t>(selected_backend_.load(std::memory_order_acquire));
    out.audio_muted = AudioCore::OHAudioSink::IsGlobalMuted();
    out.system_fps = system_fps_.load(std::memory_order_relaxed);
    out.game_fps = game_fps_.load(std::memory_order_relaxed);
    out.emulation_speed = emulation_speed_.load(std::memory_order_relaxed);
    out.total_frames = total_frames_.load(std::memory_order_relaxed);

    // Read lock-free atomic surface cache so 500ms UI polling never blocks on surface_mutex_
    // while EmulationThread holds it during LoadState.
    out.surface_ready = cached_surface_ready_.load(std::memory_order_acquire);
    out.surface_width = cached_surface_width_.load(std::memory_order_acquire);
    out.surface_height = cached_surface_height_.load(std::memory_order_acquire);
    {
        std::scoped_lock state_lock(state_mutex_);
        out.status_text = status_text_;
        out.last_error_code = static_cast<int32_t>(last_error_code_);
        out.last_error = last_error_;
    }
    const GamepadStatus gp = OhosGamepad::GetInstance().GetStatus();
    out.gamepad_connected_count = gp.connected_count;
    out.active_gamepad_name = gp.active_device_name;
    out.last_gamepad_input_ms = gp.last_input_timestamp_ms;
    return out;
}

} // namespace AzaharOhos
