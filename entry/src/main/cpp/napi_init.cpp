// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include <cstdint>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include "napi/native_api.h"
#include <hilog/log.h>
#include <rawfile/raw_file_manager.h>

#include "core_host/cia_installer.h"
#include "core_host/core_runner.h"
#include "core_host/rom_loader_info.h"
#include "input/ohos_gamepad.h"

#include <chrono>
#include <unistd.h>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD001
#define LOG_TAG "AzaharNapi"

namespace {

napi_value MakeRomMetadata(napi_env env, const AzaharOhos::RomMetadata& meta);

bool GetStdStringArg(napi_env env, napi_value value, std::string& out) {
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_string) {
        return false;
    }
    size_t len = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &len) != napi_ok) {
        return false;
    }
    std::vector<char> buf(len + 1, '\0');
    if (napi_get_value_string_utf8(env, value, buf.data(), buf.size(), &len) != napi_ok) {
        return false;
    }
    out.assign(buf.data(), len);
    return true;
}

napi_value MakeBool(napi_env env, bool v) {
    napi_value result = nullptr;
    napi_get_boolean(env, v, &result);
    return result;
}

napi_value MakeInt32(napi_env env, int32_t v) {
    napi_value result = nullptr;
    napi_create_int32(env, v, &result);
    return result;
}

napi_value MakeDouble(napi_env env, double v) {
    napi_value result = nullptr;
    napi_create_double(env, v, &result);
    return result;
}

napi_value MakeString(napi_env env, const std::string& s) {
    napi_value result = nullptr;
    napi_create_string_utf8(env, s.c_str(), s.size(), &result);
    return result;
}

napi_value MakeUndefined(napi_env env) {
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value MakeNull(napi_env env) {
    napi_value result = nullptr;
    napi_get_null(env, &result);
    return result;
}

napi_value MakeLaunchResult(napi_env env, const AzaharOhos::LaunchResult& res) {
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "ok", MakeBool(env, res.ok));
    napi_set_named_property(env, obj, "code", MakeInt32(env, static_cast<int32_t>(res.code)));
    napi_set_named_property(env, obj, "message", MakeString(env, res.message));
    return obj;
}

napi_value MakeSaveStateResult(napi_env env, const AzaharOhos::SaveStateResult& res) {
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "ok", MakeBool(env, res.ok));
    napi_set_named_property(env, obj, "code", MakeInt32(env, static_cast<int32_t>(res.code)));
    napi_set_named_property(env, obj, "message", MakeString(env, res.message));
    return obj;
}

napi_value MakeScreenRect(napi_env env, const AzaharOhos::ScreenRectMetrics& rect) {
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "left", MakeInt32(env, rect.left));
    napi_set_named_property(env, obj, "top", MakeInt32(env, rect.top));
    napi_set_named_property(env, obj, "width", MakeInt32(env, rect.width));
    napi_set_named_property(env, obj, "height", MakeInt32(env, rect.height));
    napi_set_named_property(env, obj, "visible", MakeBool(env, rect.visible));
    return obj;
}

napi_value MakeSafeArea(napi_env env, const AzaharOhos::SafeAreaInsets& insets) {
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "top", MakeInt32(env, insets.top));
    napi_set_named_property(env, obj, "bottom", MakeInt32(env, insets.bottom));
    napi_set_named_property(env, obj, "left", MakeInt32(env, insets.left));
    napi_set_named_property(env, obj, "right", MakeInt32(env, insets.right));
    return obj;
}

napi_value MakeScreenLayoutMetrics(napi_env env, const AzaharOhos::ScreenLayoutMetrics& m) {
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "surfaceWidth", MakeInt32(env, m.surface_width));
    napi_set_named_property(env, obj, "surfaceHeight", MakeInt32(env, m.surface_height));
    napi_set_named_property(env, obj, "layoutMode", MakeInt32(env, m.layout_mode));
    napi_set_named_property(env, obj, "effectiveMode", MakeInt32(env, m.effective_mode));
    napi_set_named_property(env, obj, "swapScreen", MakeBool(env, m.swap_screen));
    napi_set_named_property(env, obj, "safeArea", MakeSafeArea(env, m.safe_area));
    napi_set_named_property(env, obj, "topScreen", MakeScreenRect(env, m.top_screen));
    napi_set_named_property(env, obj, "bottomScreen", MakeScreenRect(env, m.bottom_screen));
    return obj;
}

// Legacy template smoke helper kept for backward compatibility with default unit tests
napi_value Add(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr, "add expects two numbers");
        return nullptr;
    }
    double value0 = 0.0;
    double value1 = 0.0;
    if (napi_get_value_double(env, args[0], &value0) != napi_ok ||
        napi_get_value_double(env, args[1], &value1) != napi_ok) {
        napi_throw_type_error(env, nullptr, "add arguments must be numbers");
        return nullptr;
    }
    return MakeDouble(env, value0 + value1);
}

// initEnv(filesDir: string, resMgr?: resourceManager.ResourceManager, userDirOverride?: string): string
napi_value InitEnv(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3] = {nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "initEnv requires filesDir string");
        return nullptr;
    }

    std::string files_dir;
    if (!GetStdStringArg(env, argv[0], files_dir)) {
        napi_throw_type_error(env, nullptr, "filesDir must be a string");
        return nullptr;
    }

    NativeResourceManager* native_res_mgr = nullptr;
    if (argc >= 2 && argv[1] != nullptr) {
        napi_valuetype res_type = napi_undefined;
        if (napi_typeof(env, argv[1], &res_type) == napi_ok && res_type == napi_object) {
            native_res_mgr = OH_ResourceManager_InitNativeResourceManager(env, argv[1]);
        }
    }

    std::string user_dir_override;
    if (argc >= 3 && argv[2] != nullptr) {
        napi_valuetype dir_type = napi_undefined;
        if (napi_typeof(env, argv[2], &dir_type) == napi_ok && dir_type == napi_string) {
            (void)GetStdStringArg(env, argv[2], user_dir_override);
        }
    }

    const std::string default_rom = AzaharOhos::CoreRunner::GetInstance().InitializeEnvironment(
        files_dir, native_res_mgr, user_dir_override);

    if (native_res_mgr) {
        OH_ResourceManager_ReleaseNativeResourceManager(native_res_mgr);
    }
    return MakeString(env, default_rom);
}

// probeDirectoryWritable(dirPath: string): DirectoryProbeResult
napi_value ProbeDirectoryWritable(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "probeDirectoryWritable requires dirPath string");
        return nullptr;
    }
    std::string dir_path;
    if (!GetStdStringArg(env, argv[0], dir_path)) {
        napi_throw_type_error(env, nullptr, "dirPath must be a string");
        return nullptr;
    }
    const auto res = AzaharOhos::CoreRunner::GetInstance().ProbeDirectoryWritable(dir_path);
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "ok", MakeBool(env, res.ok));
    napi_set_named_property(env, obj, "errnoCode", MakeInt32(env, res.errno_code));
    napi_set_named_property(env, obj, "stage", MakeString(env, res.stage));
    napi_set_named_property(env, obj, "message", MakeString(env, res.message));
    return obj;
}

// switchUserDirectory(newUserDir: string): SwitchUserDirResult
napi_value SwitchUserDirectory(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "switchUserDirectory requires newUserDir string");
        return nullptr;
    }
    std::string new_user_dir;
    if (!GetStdStringArg(env, argv[0], new_user_dir)) {
        napi_throw_type_error(env, nullptr, "newUserDir must be a string");
        return nullptr;
    }
    std::string err_msg;
    const bool ok = AzaharOhos::CoreRunner::GetInstance().SwitchUserDirectory(new_user_dir, err_msg);
    const auto dirs = AzaharOhos::CoreRunner::GetInstance().GetSaveDirectories();
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "ok", MakeBool(env, ok));
    napi_set_named_property(env, obj, "userDir", MakeString(env, dirs.user_dir));
    napi_set_named_property(env, obj, "message", MakeString(env, err_msg));
    return obj;
}

// getSaveDirectories(): SaveDirectories
napi_value GetSaveDirectories(napi_env env, napi_callback_info /*info*/) {
    const auto dirs = AzaharOhos::CoreRunner::GetInstance().GetSaveDirectories();
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "userDir", MakeString(env, dirs.user_dir));
    napi_set_named_property(env, obj, "sdmcDir", MakeString(env, dirs.sdmc_dir));
    napi_set_named_property(env, obj, "nandDir", MakeString(env, dirs.nand_dir));
    napi_set_named_property(env, obj, "statesDir", MakeString(env, dirs.states_dir));
    napi_set_named_property(env, obj, "logDir", MakeString(env, dirs.log_dir));
    return obj;
}

// resolveTestRomPath(): string
napi_value ResolveTestRomPath(napi_env env, napi_callback_info /*info*/) {
    return MakeString(env, AzaharOhos::CoreRunner::GetInstance().ResolveDefaultRomPath());
}

// listTestRoms(): string[]
napi_value ListTestRoms(napi_env env, napi_callback_info /*info*/) {
    const auto roms = AzaharOhos::CoreRunner::GetInstance().ListRomFiles();
    napi_value arr = nullptr;
    if (napi_create_array_with_length(env, roms.size(), &arr) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < roms.size(); ++i) {
        napi_set_element(env, arr, static_cast<uint32_t>(i), MakeString(env, roms[i]));
    }
    return arr;
}

// onSurfaceCreated(surfaceId: string, width: number, height: number): boolean
napi_value OnSurfaceCreated(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3] = {nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 3) {
        napi_throw_type_error(env, nullptr, "onSurfaceCreated requires (surfaceId, width, height)");
        return nullptr;
    }
    std::string surface_id;
    int32_t width = 0;
    int32_t height = 0;
    if (!GetStdStringArg(env, argv[0], surface_id) ||
        napi_get_value_int32(env, argv[1], &width) != napi_ok ||
        napi_get_value_int32(env, argv[2], &height) != napi_ok) {
        napi_throw_type_error(env, nullptr, "invalid onSurfaceCreated argument types");
        return nullptr;
    }
    const bool ok =
        AzaharOhos::CoreRunner::GetInstance().OnSurfaceCreated(surface_id, width, height);
    return MakeBool(env, ok);
}

// onSurfaceChanged(surfaceId: string, width: number, height: number): void
napi_value OnSurfaceChanged(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3] = {nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 3) {
        napi_throw_type_error(env, nullptr, "onSurfaceChanged requires (surfaceId, width, height)");
        return nullptr;
    }
    std::string surface_id;
    int32_t width = 0;
    int32_t height = 0;
    if (!GetStdStringArg(env, argv[0], surface_id) ||
        napi_get_value_int32(env, argv[1], &width) != napi_ok ||
        napi_get_value_int32(env, argv[2], &height) != napi_ok) {
        napi_throw_type_error(env, nullptr, "invalid onSurfaceChanged argument types");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().OnSurfaceChanged(surface_id, width, height);
    return MakeUndefined(env);
}

// onSurfaceDestroyed(surfaceId: string): void
napi_value OnSurfaceDestroyed(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "onSurfaceDestroyed requires surfaceId");
        return nullptr;
    }
    std::string surface_id;
    if (!GetStdStringArg(env, argv[0], surface_id)) {
        napi_throw_type_error(env, nullptr, "surfaceId must be a string");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().OnSurfaceDestroyed(surface_id);
    return MakeUndefined(env);
}

// setGraphicsBackend(backend: number): boolean  (1 = OpenGL ES 3.2, 2 = Vulkan)
napi_value SetGraphicsBackend(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setGraphicsBackend requires backend id (1 or 2)");
        return nullptr;
    }
    int32_t backend_raw = 2;
    if (napi_get_value_int32(env, argv[0], &backend_raw) != napi_ok) {
        napi_throw_type_error(env, nullptr, "backend id must be a number");
        return nullptr;
    }
    const auto backend = (backend_raw == 1) ? AzaharOhos::GraphicsBackend::OpenGLES
                                            : AzaharOhos::GraphicsBackend::Vulkan;
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().SetGraphicsBackend(backend));
}

// startEmulation(romPath: string): boolean  (sandbox path compatibility entry)
napi_value StartEmulation(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "startEmulation requires romPath");
        return nullptr;
    }
    std::string rom_path;
    if (!GetStdStringArg(env, argv[0], rom_path)) {
        napi_throw_type_error(env, nullptr, "romPath must be a string");
        return nullptr;
    }
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().Start(rom_path));
}

// ============================================================================
// Async Emulation Start / Restart (Promise<LaunchResult> via napi_create_async_work)
// ============================================================================

enum class EmulationLaunchOp : int32_t {
    StartPath = 0,
    StartFd = 1,
    Restart = 2,
};

struct EmulationLaunchAsyncWorkData {
    napi_async_work work{nullptr};
    napi_deferred deferred{nullptr};
    EmulationLaunchOp op{EmulationLaunchOp::StartPath};
    std::string rom_path;
    std::string file_name;
    int dup_fd{-1};
    AzaharOhos::LaunchResult result{};
};

void EmulationLaunchAsyncExecute(napi_env /*env*/, void* raw_data) {
    auto* data = static_cast<EmulationLaunchAsyncWorkData*>(raw_data);
    if (!data) {
        return;
    }
    switch (data->op) {
    case EmulationLaunchOp::StartPath:
        data->result = AzaharOhos::CoreRunner::GetInstance().StartWithPath(data->rom_path);
        break;
    case EmulationLaunchOp::StartFd:
        data->result =
            AzaharOhos::CoreRunner::GetInstance().StartWithFd(data->dup_fd, data->file_name);
        if (data->dup_fd >= 0) {
            ::close(data->dup_fd);
            data->dup_fd = -1;
        }
        break;
    case EmulationLaunchOp::Restart:
        data->result = AzaharOhos::CoreRunner::GetInstance().Restart();
        break;
    }
}

void EmulationLaunchAsyncComplete(napi_env env, napi_status status, void* raw_data) {
    std::unique_ptr<EmulationLaunchAsyncWorkData> data(
        static_cast<EmulationLaunchAsyncWorkData*>(raw_data));
    if (!data) {
        return;
    }
    if (data->dup_fd >= 0) {
        ::close(data->dup_fd);
        data->dup_fd = -1;
    }
    if (data->work != nullptr) {
        napi_delete_async_work(env, data->work);
        data->work = nullptr;
    }
    if (data->deferred == nullptr) {
        return;
    }
    if (status == napi_cancelled) {
        AzaharOhos::LaunchResult cancelled{
            false, AzaharOhos::LaunchErrorCode::InternalError, "启动任务已取消"};
        napi_value js_cancelled = MakeLaunchResult(env, cancelled);
        if (js_cancelled != nullptr) {
            napi_resolve_deferred(env, data->deferred, js_cancelled);
        } else {
            napi_reject_deferred(env, data->deferred, MakeString(env, "Launch cancelled"));
        }
        return;
    }
    napi_value js_result = MakeLaunchResult(env, data->result);
    if (js_result != nullptr) {
        napi_resolve_deferred(env, data->deferred, js_result);
    } else {
        napi_reject_deferred(env, data->deferred,
                             MakeString(env, "Failed to create LaunchResult object"));
    }
}

napi_value QueueEmulationLaunchAsyncWork(napi_env env, EmulationLaunchOp op,
                                         const std::string& rom_path,
                                         const std::string& file_name, int dup_fd) {
    napi_value promise = nullptr;
    napi_deferred deferred = nullptr;
    if (napi_create_promise(env, &deferred, &promise) != napi_ok || promise == nullptr ||
        deferred == nullptr) {
        if (dup_fd >= 0) {
            ::close(dup_fd);
        }
        napi_throw_error(env, nullptr, "Failed to create emulation launch promise");
        return nullptr;
    }

    auto data = std::make_unique<EmulationLaunchAsyncWorkData>();
    data->deferred = deferred;
    data->op = op;
    data->rom_path = rom_path;
    data->file_name = file_name;
    data->dup_fd = dup_fd;

    const char* label = "AzaharStartPath";
    if (op == EmulationLaunchOp::StartFd) {
        label = "AzaharStartFd";
    } else if (op == EmulationLaunchOp::Restart) {
        label = "AzaharRestart";
    }

    auto fail_immediate = [&](AzaharOhos::LaunchErrorCode code, const char* msg) {
        if (data->dup_fd >= 0) {
            ::close(data->dup_fd);
            data->dup_fd = -1;
        }
        AzaharOhos::LaunchResult err{false, code, msg};
        napi_value js_err = MakeLaunchResult(env, err);
        if (js_err != nullptr) {
            napi_resolve_deferred(env, deferred, js_err);
        } else {
            napi_reject_deferred(env, deferred, MakeString(env, msg));
        }
        return promise;
    };

    napi_value resource_name = nullptr;
    if (napi_create_string_utf8(env, label, NAPI_AUTO_LENGTH, &resource_name) != napi_ok ||
        napi_create_async_work(env, nullptr, resource_name, EmulationLaunchAsyncExecute,
                               EmulationLaunchAsyncComplete, data.get(), &data->work) != napi_ok) {
        return fail_immediate(AzaharOhos::LaunchErrorCode::InternalError, "创建启动异步任务失败");
    }

    if (napi_queue_async_work(env, data->work) != napi_ok) {
        napi_delete_async_work(env, data->work);
        data->work = nullptr;
        return fail_immediate(AzaharOhos::LaunchErrorCode::InternalError, "提交启动异步任务失败");
    }

    // Ownership transferred to NAPI async work lifecycle (freed in EmulationLaunchAsyncComplete).
    (void)data.release();
    return promise;
}

// startEmulationPath(romPath: string): Promise<LaunchResult>
napi_value StartEmulationPath(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "startEmulationPath requires romPath");
        return nullptr;
    }
    std::string rom_path;
    if (!GetStdStringArg(env, argv[0], rom_path)) {
        napi_throw_type_error(env, nullptr, "romPath must be a string");
        return nullptr;
    }
    return QueueEmulationLaunchAsyncWork(env, EmulationLaunchOp::StartPath, rom_path, "", -1);
}

// startEmulationFd(fd: number, fileName: string): Promise<LaunchResult>
napi_value StartEmulationFd(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr, "startEmulationFd requires (fd, fileName)");
        return nullptr;
    }
    int32_t fd = -1;
    std::string file_name;
    if (napi_get_value_int32(env, argv[0], &fd) != napi_ok ||
        !GetStdStringArg(env, argv[1], file_name)) {
        napi_throw_type_error(env, nullptr, "startEmulationFd expects (number, string)");
        return nullptr;
    }

    // Dup synchronously on the JS thread before queuing async work so caller can safely close fd
    int dup_fd = -1;
    if (fd >= 0) {
        dup_fd = ::dup(fd);
    }
    return QueueEmulationLaunchAsyncWork(env, EmulationLaunchOp::StartFd, "", file_name, dup_fd);
}

// pauseEmulation(): boolean
napi_value PauseEmulation(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().Pause());
}

// resumeEmulation(): boolean
napi_value ResumeEmulation(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().Resume());
}

// restartEmulation(): Promise<LaunchResult>
napi_value RestartEmulation(napi_env env, napi_callback_info /*info*/) {
    return QueueEmulationLaunchAsyncWork(env, EmulationLaunchOp::Restart, "", "", -1);
}

// requestStopEmulation(): void  (non-blocking cancel/stop signal safe on UI thread)
napi_value RequestStopEmulation(napi_env env, napi_callback_info /*info*/) {
    AzaharOhos::CoreRunner::GetInstance().RequestStop();
    return MakeUndefined(env);
}

struct StopAsyncWorkData {
    napi_async_work work{nullptr};
    napi_deferred deferred{nullptr};
};

void StopAsyncExecute(napi_env /*env*/, void* /*raw_data*/) {
    AzaharOhos::CoreRunner::GetInstance().Stop();
}

void StopAsyncComplete(napi_env env, napi_status /*status*/, void* raw_data) {
    std::unique_ptr<StopAsyncWorkData> data(static_cast<StopAsyncWorkData*>(raw_data));
    if (!data) {
        return;
    }
    if (data->work != nullptr) {
        napi_delete_async_work(env, data->work);
        data->work = nullptr;
    }
    if (data->deferred != nullptr) {
        napi_resolve_deferred(env, data->deferred, MakeUndefined(env));
    }
}

// stopEmulationAsync(): Promise<void>
napi_value StopEmulationAsync(napi_env env, napi_callback_info /*info*/) {
    napi_value promise = nullptr;
    napi_deferred deferred = nullptr;
    if (napi_create_promise(env, &deferred, &promise) != napi_ok || promise == nullptr ||
        deferred == nullptr) {
        napi_throw_error(env, nullptr, "Failed to create stopEmulationAsync promise");
        return nullptr;
    }
    auto data = std::make_unique<StopAsyncWorkData>();
    data->deferred = deferred;
    napi_value resource_name = nullptr;
    if (napi_create_string_utf8(env, "AzaharStopAsync", NAPI_AUTO_LENGTH, &resource_name) !=
            napi_ok ||
        napi_create_async_work(env, nullptr, resource_name, StopAsyncExecute, StopAsyncComplete,
                               data.get(), &data->work) != napi_ok) {
        AzaharOhos::CoreRunner::GetInstance().RequestStop();
        napi_resolve_deferred(env, deferred, MakeUndefined(env));
        return promise;
    }
    if (napi_queue_async_work(env, data->work) != napi_ok) {
        napi_delete_async_work(env, data->work);
        AzaharOhos::CoreRunner::GetInstance().RequestStop();
        napi_resolve_deferred(env, deferred, MakeUndefined(env));
        return promise;
    }
    (void)data.release();
    return promise;
}

// stopEmulation(): void
napi_value StopEmulation(napi_env env, napi_callback_info /*info*/) {
    AzaharOhos::CoreRunner::GetInstance().Stop();
    return MakeUndefined(env);
}

// onAppBackground(): void
napi_value OnAppBackground(napi_env env, napi_callback_info /*info*/) {
    AzaharOhos::CoreRunner::GetInstance().OnAppBackground();
    return MakeUndefined(env);
}

// onAppForeground(): void
napi_value OnAppForeground(napi_env env, napi_callback_info /*info*/) {
    AzaharOhos::CoreRunner::GetInstance().OnAppForeground();
    return MakeUndefined(env);
}

// setAudioMuted(muted: boolean): void
napi_value SetAudioMuted(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setAudioMuted requires boolean argument");
        return nullptr;
    }
    bool muted = false;
    if (napi_get_value_bool(env, argv[0], &muted) != napi_ok) {
        napi_throw_type_error(env, nullptr, "muted must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetAudioMuted(muted);
    return MakeUndefined(env);
}

// isAudioMuted(): boolean
napi_value IsAudioMuted(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().IsAudioMuted());
}

// setAsyncShaderCompilation(enabled: boolean): void
napi_value SetAsyncShaderCompilation(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setAsyncShaderCompilation requires boolean argument");
        return nullptr;
    }
    bool enabled = false;
    if (napi_get_value_bool(env, argv[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "enabled must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetAsyncShaderCompilation(enabled);
    return MakeUndefined(env);
}

// getAsyncShaderCompilation(): boolean
napi_value GetAsyncShaderCompilation(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().GetAsyncShaderCompilation());
}

// setResolutionFactor(factor: number): void  (1 or 2, default 1)
napi_value SetResolutionFactor(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setResolutionFactor requires factor (1 or 2)");
        return nullptr;
    }
    int32_t factor = 1;
    if (napi_get_value_int32(env, argv[0], &factor) != napi_ok) {
        napi_throw_type_error(env, nullptr, "factor must be a number");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetResolutionFactor(factor);
    return MakeUndefined(env);
}

// getResolutionFactor(): number
napi_value GetResolutionFactor(napi_env env, napi_callback_info /*info*/) {
    return MakeInt32(env, AzaharOhos::CoreRunner::GetInstance().GetResolutionFactor());
}

// setFrameLimitEnabled(enabled: boolean): void
napi_value SetFrameLimitEnabled(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setFrameLimitEnabled requires boolean argument");
        return nullptr;
    }
    bool enabled = true;
    if (napi_get_value_bool(env, argv[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "enabled must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetFrameLimitEnabled(enabled);
    return MakeUndefined(env);
}

// getFrameLimitEnabled(): boolean
napi_value GetFrameLimitEnabled(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().GetFrameLimitEnabled());
}

// setSpirvShaderGen(enabled: boolean): void
napi_value SetSpirvShaderGen(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setSpirvShaderGen requires boolean argument");
        return nullptr;
    }
    bool enabled = true;
    if (napi_get_value_bool(env, argv[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "enabled must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetSpirvShaderGen(enabled);
    return MakeUndefined(env);
}

// getSpirvShaderGen(): boolean
napi_value GetSpirvShaderGen(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().GetSpirvShaderGen());
}

// setDisableSpirvOptimizer(enabled: boolean): void
napi_value SetDisableSpirvOptimizer(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setDisableSpirvOptimizer requires boolean argument");
        return nullptr;
    }
    bool enabled = true;
    if (napi_get_value_bool(env, argv[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "enabled must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetDisableSpirvOptimizer(enabled);
    return MakeUndefined(env);
}

// getDisableSpirvOptimizer(): boolean
napi_value GetDisableSpirvOptimizer(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().GetDisableSpirvOptimizer());
}

// setUseDiskShaderCache(enabled: boolean): void
napi_value SetUseDiskShaderCache(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setUseDiskShaderCache requires boolean argument");
        return nullptr;
    }
    bool enabled = true;
    if (napi_get_value_bool(env, argv[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "enabled must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetUseDiskShaderCache(enabled);
    return MakeUndefined(env);
}

// getUseDiskShaderCache(): boolean
napi_value GetUseDiskShaderCache(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().GetUseDiskShaderCache());
}

// setRegionValue(region: number): void  (-1 = Auto, 0..6 = JPN/USA/EUR/AUS/CHN/KOR/TWN)
napi_value SetRegionValue(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setRegionValue requires region number (-1..6)");
        return nullptr;
    }
    int32_t region = -1;
    if (napi_get_value_int32(env, argv[0], &region) != napi_ok) {
        napi_throw_type_error(env, nullptr, "region must be a number");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetRegionValue(region);
    return MakeUndefined(env);
}

// getRegionValue(): number
napi_value GetRegionValue(napi_env env, napi_callback_info /*info*/) {
    return MakeInt32(env, AzaharOhos::CoreRunner::GetInstance().GetRegionValue());
}

// setApplyRegionFreePatch(enabled: boolean): void
napi_value SetApplyRegionFreePatch(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setApplyRegionFreePatch requires boolean argument");
        return nullptr;
    }
    bool enabled = true;
    if (napi_get_value_bool(env, argv[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "enabled must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetApplyRegionFreePatch(enabled);
    return MakeUndefined(env);
}

// getApplyRegionFreePatch(): boolean
napi_value GetApplyRegionFreePatch(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().GetApplyRegionFreePatch());
}

// getSystemLanguage(): number  (Service::CFG::SystemLanguage 0..11)
napi_value GetSystemLanguage(napi_env env, napi_callback_info /*info*/) {
    return MakeInt32(env, AzaharOhos::CoreRunner::GetInstance().GetSystemLanguage());
}

// setSystemLanguage(language: number): boolean
napi_value SetSystemLanguage(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setSystemLanguage requires language number (0..11)");
        return nullptr;
    }
    int32_t language = 1;
    if (napi_get_value_int32(env, argv[0], &language) != napi_ok) {
        napi_throw_type_error(env, nullptr, "language must be a number");
        return nullptr;
    }
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().SetSystemLanguage(language));
}

// getSystemCountryCode(): number  (3DS country code 1..186)
napi_value GetSystemCountryCode(napi_env env, napi_callback_info /*info*/) {
    return MakeInt32(env, AzaharOhos::CoreRunner::GetInstance().GetSystemCountryCode());
}

// setSystemCountryCode(countryCode: number): boolean
napi_value SetSystemCountryCode(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setSystemCountryCode requires countryCode number");
        return nullptr;
    }
    int32_t country_code = 49;
    if (napi_get_value_int32(env, argv[0], &country_code) != napi_ok) {
        napi_throw_type_error(env, nullptr, "countryCode must be a number");
        return nullptr;
    }
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().SetSystemCountryCode(country_code));
}

// getCountryCompatibility(region: number): number
napi_value GetCountryCompatibility(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "getCountryCompatibility requires region number");
        return nullptr;
    }
    int32_t region = -1;
    if (napi_get_value_int32(env, argv[0], &region) != napi_ok) {
        napi_throw_type_error(env, nullptr, "region must be a number");
        return nullptr;
    }
    return MakeInt32(env, AzaharOhos::CoreRunner::GetInstance().GetCountryCompatibility(region));
}

// setAudioPaused(paused: boolean): void
napi_value SetAudioPaused(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setAudioPaused requires boolean argument");
        return nullptr;
    }
    bool paused = false;
    if (napi_get_value_bool(env, argv[0], &paused) != napi_ok) {
        napi_throw_type_error(env, nullptr, "paused must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetAudioPaused(paused);
    return MakeUndefined(env);
}

// isAudioPaused(): boolean
napi_value IsAudioPaused(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().IsAudioPaused());
}

// ============================================================================
// Phase 3A: Virtual Input, Blow Mic, Bottom-Screen Touch & Dual-Screen Layout
// ============================================================================

// setButtonState(button: number, pressed: boolean): void
napi_value SetButtonState(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr, "setButtonState requires (button, pressed)");
        return nullptr;
    }
    int32_t btn = -1;
    bool pressed = false;
    if (napi_get_value_int32(env, argv[0], &btn) != napi_ok ||
        napi_get_value_bool(env, argv[1], &pressed) != napi_ok) {
        napi_throw_type_error(env, nullptr, "setButtonState expects (number, boolean)");
        return nullptr;
    }
    if (AzaharOhos::IsValidButton3DS(btn)) {
        AzaharOhos::CoreRunner::GetInstance().SetVirtualButton(
            static_cast<AzaharOhos::Button3DS>(btn), pressed);
    }
    return MakeUndefined(env);
}

// setAnalogState(analog: number, x: number, y: number): void
napi_value SetAnalogState(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3] = {nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 3) {
        napi_throw_type_error(env, nullptr, "setAnalogState requires (analog, x, y)");
        return nullptr;
    }
    int32_t analog = -1;
    double x = 0.0;
    double y = 0.0;
    if (napi_get_value_int32(env, argv[0], &analog) != napi_ok ||
        napi_get_value_double(env, argv[1], &x) != napi_ok ||
        napi_get_value_double(env, argv[2], &y) != napi_ok) {
        napi_throw_type_error(env, nullptr, "setAnalogState expects (number, number, number)");
        return nullptr;
    }
    if (AzaharOhos::IsValidAnalog3DS(analog)) {
        AzaharOhos::CoreRunner::GetInstance().SetVirtualAnalog(
            static_cast<AzaharOhos::Analog3DS>(analog), static_cast<float>(x),
            static_cast<float>(y));
    }
    return MakeUndefined(env);
}

// setMicBlowing(active: boolean): void
napi_value SetMicBlowing(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setMicBlowing requires boolean active");
        return nullptr;
    }
    bool active = false;
    if (napi_get_value_bool(env, argv[0], &active) != napi_ok) {
        napi_throw_type_error(env, nullptr, "active must be a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetMicBlowing(active);
    return MakeUndefined(env);
}

// resetAllInputs(): void
napi_value ResetAllInputs(napi_env env, napi_callback_info /*info*/) {
    AzaharOhos::CoreRunner::GetInstance().ResetAllInputs();
    return MakeUndefined(env);
}

// touchDown(x: number, y: number): boolean
napi_value TouchDown(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr, "touchDown requires (x, y)");
        return nullptr;
    }
    double x = 0.0;
    double y = 0.0;
    if (napi_get_value_double(env, argv[0], &x) != napi_ok ||
        napi_get_value_double(env, argv[1], &y) != napi_ok) {
        napi_throw_type_error(env, nullptr, "touchDown expects (number, number)");
        return nullptr;
    }
    const bool hit = AzaharOhos::CoreRunner::GetInstance().TouchDown(static_cast<float>(x),
                                                                     static_cast<float>(y));
    return MakeBool(env, hit);
}

// touchMove(x: number, y: number): boolean
napi_value TouchMove(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr, "touchMove requires (x, y)");
        return nullptr;
    }
    double x = 0.0;
    double y = 0.0;
    if (napi_get_value_double(env, argv[0], &x) != napi_ok ||
        napi_get_value_double(env, argv[1], &y) != napi_ok) {
        napi_throw_type_error(env, nullptr, "touchMove expects (number, number)");
        return nullptr;
    }
    const bool moved = AzaharOhos::CoreRunner::GetInstance().TouchMove(static_cast<float>(x),
                                                                       static_cast<float>(y));
    return MakeBool(env, moved);
}

// touchUp(): void
napi_value TouchUp(napi_env env, napi_callback_info /*info*/) {
    AzaharOhos::CoreRunner::GetInstance().TouchUp();
    return MakeUndefined(env);
}

// setScreenLayout(mode: number, swapScreen: boolean,
//                 safeTop?: number, safeBottom?: number, safeLeft?: number, safeRight?: number):
//                 ScreenLayoutMetrics
napi_value SetScreenLayout(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value argv[6] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr, "setScreenLayout requires (mode, swapScreen, ...)");
        return nullptr;
    }
    int32_t mode_raw = 0;
    bool swap_screen = false;
    if (napi_get_value_int32(env, argv[0], &mode_raw) != napi_ok ||
        napi_get_value_bool(env, argv[1], &swap_screen) != napi_ok) {
        napi_throw_type_error(env, nullptr, "setScreenLayout expects (number, boolean, ...)");
        return nullptr;
    }

    auto current = AzaharOhos::CoreRunner::GetInstance().GetScreenLayoutMetrics();
    AzaharOhos::SafeAreaInsets safe = current.safe_area;

    auto try_read_int = [&](size_t idx, int32_t& dst) {
        if (idx < argc && argv[idx] != nullptr) {
            napi_valuetype t = napi_undefined;
            if (napi_typeof(env, argv[idx], &t) == napi_ok && t == napi_number) {
                int32_t val = 0;
                if (napi_get_value_int32(env, argv[idx], &val) == napi_ok) {
                    dst = val;
                }
            }
        }
    };
    try_read_int(2, safe.top);
    try_read_int(3, safe.bottom);
    try_read_int(4, safe.left);
    try_read_int(5, safe.right);

    AzaharOhos::ScreenLayoutMode mode = AzaharOhos::ScreenLayoutMode::Auto;
    if (mode_raw >= static_cast<int32_t>(AzaharOhos::ScreenLayoutMode::Auto) &&
        mode_raw <= static_cast<int32_t>(AzaharOhos::ScreenLayoutMode::LandscapeSingleScreen)) {
        mode = static_cast<AzaharOhos::ScreenLayoutMode>(mode_raw);
    }

    const auto metrics =
        AzaharOhos::CoreRunner::GetInstance().SetScreenLayout(mode, swap_screen, safe);
    return MakeScreenLayoutMetrics(env, metrics);
}

// setSafeAreaInsets(top: number, bottom: number, left: number, right: number): ScreenLayoutMetrics
napi_value SetSafeAreaInsets(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value argv[4] = {nullptr, nullptr, nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 4) {
        napi_throw_type_error(env, nullptr,
                              "setSafeAreaInsets requires (top, bottom, left, right)");
        return nullptr;
    }
    AzaharOhos::SafeAreaInsets safe{};
    if (napi_get_value_int32(env, argv[0], &safe.top) != napi_ok ||
        napi_get_value_int32(env, argv[1], &safe.bottom) != napi_ok ||
        napi_get_value_int32(env, argv[2], &safe.left) != napi_ok ||
        napi_get_value_int32(env, argv[3], &safe.right) != napi_ok) {
        napi_throw_type_error(env, nullptr, "setSafeAreaInsets expects 4 numbers");
        return nullptr;
    }
    const auto metrics = AzaharOhos::CoreRunner::GetInstance().SetSafeAreaInsets(safe);
    return MakeScreenLayoutMetrics(env, metrics);
}

// getScreenLayoutMetrics(): ScreenLayoutMetrics
napi_value GetScreenLayoutMetrics(napi_env env, napi_callback_info /*info*/) {
    const auto metrics = AzaharOhos::CoreRunner::GetInstance().GetScreenLayoutMetrics();
    return MakeScreenLayoutMetrics(env, metrics);
}

// ============================================================================
// Phase 3A: Physical Gamepad (Game Controller Kit) & Key Mapping
// ============================================================================

// getGamepadStatus(): GamepadStatus
napi_value GetGamepadStatus(napi_env env, napi_callback_info /*info*/) {
    const auto status = AzaharOhos::CoreRunner::GetInstance().GetGamepadStatus();
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "available", MakeBool(env, status.available));
    napi_set_named_property(env, obj, "connectedCount", MakeInt32(env, status.connected_count));
    napi_set_named_property(env, obj, "activeDeviceName",
                            MakeString(env, status.active_device_name));
    napi_set_named_property(env, obj, "lastInputTimestampMs",
                            MakeDouble(env, static_cast<double>(status.last_input_timestamp_ms)));
    return obj;
}

// setGamepadButtonMapping(physicalKeyCode: number, button: number): boolean
napi_value SetGamepadButtonMapping(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr,
                              "setGamepadButtonMapping requires (physicalKeyCode, button)");
        return nullptr;
    }
    int32_t key_code = 0;
    int32_t button = -1;
    if (napi_get_value_int32(env, argv[0], &key_code) != napi_ok ||
        napi_get_value_int32(env, argv[1], &button) != napi_ok) {
        napi_throw_type_error(env, nullptr,
                              "setGamepadButtonMapping expects (number, number)");
        return nullptr;
    }
    const bool ok =
        AzaharOhos::CoreRunner::GetInstance().SetGamepadButtonMapping(key_code, button);
    return MakeBool(env, ok);
}

// getGamepadButtonMapping(): GamepadButtonBinding[]
napi_value GetGamepadButtonMapping(napi_env env, napi_callback_info /*info*/) {
    const auto bindings = AzaharOhos::CoreRunner::GetInstance().GetGamepadButtonMapping();
    napi_value arr = nullptr;
    if (napi_create_array_with_length(env, bindings.size(), &arr) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < bindings.size(); ++i) {
        napi_value item = nullptr;
        if (napi_create_object(env, &item) == napi_ok) {
            napi_set_named_property(env, item, "keyCode", MakeInt32(env, bindings[i].key_code));
            napi_set_named_property(env, item, "button", MakeInt32(env, bindings[i].button));
            napi_set_element(env, arr, static_cast<uint32_t>(i), item);
        }
    }
    return arr;
}

// resetGamepadMapping(): void
napi_value ResetGamepadMapping(napi_env env, napi_callback_info /*info*/) {
    AzaharOhos::CoreRunner::GetInstance().ResetGamepadMapping();
    return MakeUndefined(env);
}

// dispatchGamepadKeyEvent(keyCode: number, pressed: boolean): void
napi_value DispatchGamepadKeyEvent(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr,
                              "dispatchGamepadKeyEvent requires (keyCode, pressed)");
        return nullptr;
    }
    int32_t key_code = 0;
    bool pressed = false;
    if (napi_get_value_int32(env, argv[0], &key_code) != napi_ok ||
        napi_get_value_bool(env, argv[1], &pressed) != napi_ok) {
        napi_throw_type_error(env, nullptr,
                              "dispatchGamepadKeyEvent expects (number, boolean)");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().DispatchGamepadKeyEvent(key_code, pressed);
    return MakeUndefined(env);
}

// getLastPressedGamepadKey(): GamepadLastKeyEvent
napi_value GetLastPressedGamepadKey(napi_env env, napi_callback_info /*info*/) {
    const auto last = AzaharOhos::CoreRunner::GetInstance().GetLastPressedGamepadKey();
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "keyCode", MakeInt32(env, last.key_code));
    napi_set_named_property(env, obj, "seq", MakeDouble(env, static_cast<double>(last.seq)));
    return obj;
}

// setSwitchProFixEnabled(enabled: boolean): void
napi_value SetSwitchProFixEnabled(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "setSwitchProFixEnabled requires (enabled: boolean)");
        return nullptr;
    }
    bool enabled = true;
    if (napi_get_value_bool(env, argv[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "setSwitchProFixEnabled expects a boolean");
        return nullptr;
    }
    AzaharOhos::CoreRunner::GetInstance().SetSwitchProFixEnabled(enabled);
    return MakeUndefined(env);
}

// isSwitchProFixEnabled(): boolean
napi_value IsSwitchProFixEnabled(napi_env env, napi_callback_info /*info*/) {
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().IsSwitchProFixEnabled());
}

// ============================================================================
// Phase 3A: Save States (Slots 1 ~ 2, async Promise via napi_create_async_work)
// ============================================================================

struct SaveStateAsyncWorkData {
    napi_async_work work{nullptr};
    napi_deferred deferred{nullptr};
    bool is_save{false};
    int32_t slot{0};
    AzaharOhos::SaveStateResult result{};
};

void SaveStateAsyncExecute(napi_env /*env*/, void* raw_data) {
    auto* data = static_cast<SaveStateAsyncWorkData*>(raw_data);
    if (!data) {
        return;
    }
    if (data->is_save) {
        data->result = AzaharOhos::CoreRunner::GetInstance().SaveState(data->slot);
    } else {
        data->result = AzaharOhos::CoreRunner::GetInstance().LoadState(data->slot);
    }
}

void SaveStateAsyncComplete(napi_env env, napi_status status, void* raw_data) {
    std::unique_ptr<SaveStateAsyncWorkData> data(static_cast<SaveStateAsyncWorkData*>(raw_data));
    if (!data) {
        return;
    }
    if (data->work != nullptr) {
        napi_delete_async_work(env, data->work);
        data->work = nullptr;
    }
    if (data->deferred == nullptr) {
        return;
    }
    if (status == napi_cancelled) {
        AzaharOhos::SaveStateResult cancelled{
            false, AzaharOhos::SaveStateErrorCode::InternalError, "即时存档任务已取消"};
        napi_value js_cancelled = MakeSaveStateResult(env, cancelled);
        if (js_cancelled != nullptr) {
            napi_resolve_deferred(env, data->deferred, js_cancelled);
        } else {
            napi_reject_deferred(env, data->deferred, MakeString(env, "SaveState cancelled"));
        }
        return;
    }
    napi_value js_result = MakeSaveStateResult(env, data->result);
    if (js_result != nullptr) {
        napi_resolve_deferred(env, data->deferred, js_result);
    } else {
        napi_reject_deferred(env, data->deferred,
                             MakeString(env, "Failed to create SaveStateResult object"));
    }
}

napi_value QueueSaveStateAsyncWork(napi_env env, bool is_save, int32_t slot) {
    napi_value promise = nullptr;
    napi_deferred deferred = nullptr;
    if (napi_create_promise(env, &deferred, &promise) != napi_ok || promise == nullptr ||
        deferred == nullptr) {
        napi_throw_error(env, nullptr, "Failed to create SaveState promise");
        return nullptr;
    }

    auto data = std::make_unique<SaveStateAsyncWorkData>();
    data->deferred = deferred;
    data->is_save = is_save;
    data->slot = slot;

    napi_value resource_name = nullptr;
    const char* work_label = is_save ? "AzaharSaveState" : "AzaharLoadState";
    if (napi_create_string_utf8(env, work_label, NAPI_AUTO_LENGTH, &resource_name) != napi_ok ||
        napi_create_async_work(env, nullptr, resource_name, SaveStateAsyncExecute,
                               SaveStateAsyncComplete, data.get(), &data->work) != napi_ok) {
        AzaharOhos::SaveStateResult err{
            false, AzaharOhos::SaveStateErrorCode::InternalError, "创建即时存档异步任务失败"};
        napi_value js_err = MakeSaveStateResult(env, err);
        if (js_err != nullptr) {
            napi_resolve_deferred(env, deferred, js_err);
        } else {
            napi_reject_deferred(env, deferred, MakeString(env, "Failed to create async work"));
        }
        return promise;
    }

    if (napi_queue_async_work(env, data->work) != napi_ok) {
        napi_delete_async_work(env, data->work);
        AzaharOhos::SaveStateResult err{
            false, AzaharOhos::SaveStateErrorCode::InternalError, "提交即时存档异步任务失败"};
        napi_value js_err = MakeSaveStateResult(env, err);
        if (js_err != nullptr) {
            napi_resolve_deferred(env, deferred, js_err);
        } else {
            napi_reject_deferred(env, deferred, MakeString(env, "Failed to queue async work"));
        }
        return promise;
    }

    // Ownership transferred to NAPI async work lifecycle (deleted in SaveStateAsyncComplete).
    (void)data.release();
    return promise;
}

// saveState(slot: number): Promise<SaveStateResult>
napi_value SaveState(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "saveState requires slot number (1~2)");
        return nullptr;
    }
    int32_t slot = 0;
    if (napi_get_value_int32(env, argv[0], &slot) != napi_ok) {
        napi_throw_type_error(env, nullptr, "slot must be a number");
        return nullptr;
    }
    return QueueSaveStateAsyncWork(env, /*is_save=*/true, slot);
}

// loadState(slot: number): Promise<SaveStateResult>
napi_value LoadState(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "loadState requires slot number (1~2)");
        return nullptr;
    }
    int32_t slot = 0;
    if (napi_get_value_int32(env, argv[0], &slot) != napi_ok) {
        napi_throw_type_error(env, nullptr, "slot must be a number");
        return nullptr;
    }
    return QueueSaveStateAsyncWork(env, /*is_save=*/false, slot);
}

// deleteSaveState(slot: number): boolean
napi_value DeleteSaveState(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        napi_throw_type_error(env, nullptr, "deleteSaveState requires slot number (1~2)");
        return nullptr;
    }
    int32_t slot = 0;
    if (napi_get_value_int32(env, argv[0], &slot) != napi_ok) {
        napi_throw_type_error(env, nullptr, "slot must be a number");
        return nullptr;
    }
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().DeleteSaveState(slot));
}

// listSaveStates(): SaveStateSlotInfo[]
napi_value ListSaveStates(napi_env env, napi_callback_info /*info*/) {
    const auto slots = AzaharOhos::CoreRunner::GetInstance().ListSaveStates();
    napi_value arr = nullptr;
    if (napi_create_array_with_length(env, slots.size(), &arr) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < slots.size(); ++i) {
        napi_value item = nullptr;
        if (napi_create_object(env, &item) == napi_ok) {
            napi_set_named_property(env, item, "slot", MakeInt32(env, slots[i].slot));
            napi_set_named_property(env, item, "exists", MakeBool(env, slots[i].exists));
            napi_set_named_property(env, item, "timestampMs",
                                    MakeDouble(env, static_cast<double>(slots[i].timestamp_ms)));
            napi_set_named_property(env, item, "status", MakeString(env, slots[i].status));
            napi_set_element(env, arr, static_cast<uint32_t>(i), item);
        }
    }
    return arr;
}

// parseRomMetadata(fd: number, fileName: string): RomMetadata
napi_value ParseRomMetadata(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2) {
        napi_throw_type_error(env, nullptr, "parseRomMetadata requires (fd, fileName)");
        return nullptr;
    }
    int32_t fd = -1;
    std::string file_name;
    if (napi_get_value_int32(env, argv[0], &fd) != napi_ok ||
        !GetStdStringArg(env, argv[1], file_name)) {
        napi_throw_type_error(env, nullptr, "parseRomMetadata expects (number, string)");
        return nullptr;
    }

    const AzaharOhos::RomMetadata meta = AzaharOhos::ParseRomMetadataFromFd(fd, file_name);
    return MakeRomMetadata(env, meta);
}

// parseRomMetadataPath(path: string): RomMetadata
napi_value ParseRomMetadataPath(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    std::string path;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1 ||
        !GetStdStringArg(env, argv[0], path)) {
        napi_throw_type_error(env, nullptr, "parseRomMetadataPath requires (path: string)");
        return nullptr;
    }
    return MakeRomMetadata(env, AzaharOhos::ParseRomMetadataFromPath(path));
}

napi_value MakeRomMetadata(napi_env env, const AzaharOhos::RomMetadata& meta) {
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }

    napi_set_named_property(env, obj, "ok", MakeBool(env, meta.ok));
    napi_set_named_property(env, obj, "errorCode",
                            MakeInt32(env, static_cast<int32_t>(meta.error_code)));
    napi_set_named_property(env, obj, "errorMessage", MakeString(env, meta.error_message));
    napi_set_named_property(env, obj, "title", MakeString(env, meta.title));
    napi_set_named_property(env, obj, "publisher", MakeString(env, meta.publisher));
    napi_set_named_property(env, obj, "productCode", MakeString(env, meta.product_code));
    napi_set_named_property(env, obj, "programId", MakeString(env, meta.program_id));
    napi_set_named_property(env, obj, "format", MakeString(env, meta.format));
    napi_set_named_property(env, obj, "regions", MakeString(env, meta.regions));
    napi_set_named_property(env, obj, "fileSize",
                            MakeDouble(env, static_cast<double>(meta.file_size)));
    napi_set_named_property(env, obj, "iconWidth", MakeInt32(env, meta.icon_width));
    napi_set_named_property(env, obj, "iconHeight", MakeInt32(env, meta.icon_height));

    if (!meta.icon_rgba.empty()) {
        void* raw_buf = nullptr;
        napi_value array_buf = nullptr;
        if (napi_create_arraybuffer(env, meta.icon_rgba.size(), &raw_buf, &array_buf) == napi_ok &&
            raw_buf != nullptr) {
            std::memcpy(raw_buf, meta.icon_rgba.data(), meta.icon_rgba.size());
            napi_set_named_property(env, obj, "iconRgba", array_buf);
        } else {
            napi_set_named_property(env, obj, "iconRgba", MakeNull(env));
        }
    } else {
        napi_set_named_property(env, obj, "iconRgba", MakeNull(env));
    }

    return obj;
}

// ============================================================================
// CIA install (async Promise + threadsafe progress callback)
// ============================================================================

napi_value MakeIconBuffer(napi_env env, const std::vector<uint8_t>& rgba) {
    if (rgba.empty()) {
        return MakeNull(env);
    }
    void* raw_buf = nullptr;
    napi_value array_buf = nullptr;
    if (napi_create_arraybuffer(env, rgba.size(), &raw_buf, &array_buf) != napi_ok ||
        raw_buf == nullptr) {
        return MakeNull(env);
    }
    std::memcpy(raw_buf, rgba.data(), rgba.size());
    return array_buf;
}

napi_value MakeCiaTitles(napi_env env, const std::vector<AzaharOhos::CiaTitleInfo>& titles) {
    napi_value arr = nullptr;
    if (napi_create_array_with_length(env, titles.size(), &arr) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < titles.size(); ++i) {
        const auto& t = titles[i];
        napi_value item = nullptr;
        if (napi_create_object(env, &item) != napi_ok) {
            continue;
        }
        napi_set_named_property(env, item, "titleId",
                                MakeString(env, AzaharOhos::FormatTitleId(t.title_id)));
        napi_set_named_property(env, item, "titleType",
                                MakeInt32(env, static_cast<int32_t>(t.type)));
        napi_set_named_property(env, item, "version", MakeInt32(env, t.version));
        napi_set_named_property(env, item, "contentSize",
                                MakeDouble(env, static_cast<double>(t.content_size)));
        napi_set_named_property(env, item, "title", MakeString(env, t.title));
        napi_set_named_property(env, item, "publisher", MakeString(env, t.publisher));
        napi_set_named_property(env, item, "regions", MakeString(env, t.regions));
        napi_set_named_property(env, item, "iconWidth", MakeInt32(env, t.icon_rgba.empty() ? 0 : 48));
        napi_set_named_property(env, item, "iconHeight", MakeInt32(env, t.icon_rgba.empty() ? 0 : 48));
        napi_set_named_property(env, item, "iconRgba", MakeIconBuffer(env, t.icon_rgba));
        napi_set_element(env, arr, static_cast<uint32_t>(i), item);
    }
    return arr;
}

// inspectCia(fd: number, fileName: string): CiaInspectResult
napi_value InspectCia(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    int32_t fd = -1;
    std::string file_name;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2 ||
        napi_get_value_int32(env, argv[0], &fd) != napi_ok ||
        !GetStdStringArg(env, argv[1], file_name)) {
        napi_throw_type_error(env, nullptr, "inspectCia requires (fd: number, fileName: string)");
        return nullptr;
    }
    const auto res = AzaharOhos::InspectCiaFd(fd, file_name);
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "ok", MakeBool(env, res.ok));
    napi_set_named_property(env, obj, "code", MakeInt32(env, static_cast<int32_t>(res.code)));
    napi_set_named_property(env, obj, "message", MakeString(env, res.message));
    napi_set_named_property(env, obj, "isCompressed", MakeBool(env, res.is_compressed));
    napi_set_named_property(env, obj, "isBundle", MakeBool(env, res.is_bundle));
    napi_set_named_property(env, obj, "totalContentSize",
                            MakeDouble(env, static_cast<double>(res.total_content_size)));
    napi_set_named_property(env, obj, "titles", MakeCiaTitles(env, res.titles));
    return obj;
}

struct CiaProgressPayload {
    double done{0};
    double total{0};
    uint32_t sub_index{0};
};

struct CiaInstallWorkData {
    napi_async_work work{nullptr};
    napi_deferred deferred{nullptr};
    napi_threadsafe_function progress_tsfn{nullptr};
    int fd{-1};
    std::string file_name;
    AzaharOhos::CiaInstallResult result{};
};

void CiaProgressCallJs(napi_env env, napi_value js_cb, void* /*context*/, void* raw) {
    std::unique_ptr<CiaProgressPayload> payload(static_cast<CiaProgressPayload*>(raw));
    if (env == nullptr || js_cb == nullptr || !payload) {
        return;
    }
    napi_value args[3] = {MakeDouble(env, payload->done), MakeDouble(env, payload->total),
                          MakeInt32(env, static_cast<int32_t>(payload->sub_index))};
    napi_value undefined = MakeUndefined(env);
    const napi_status call_status = napi_call_function(env, undefined, js_cb, 3, args, nullptr);
    bool pending = false;
    if (call_status != napi_ok ||
        (napi_is_exception_pending(env, &pending) == napi_ok && pending)) {
        napi_value ex = nullptr;
        (void)napi_get_and_clear_last_exception(env, &ex);
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "Cleared JS exception in installCia onProgress callback (status=%{public}d)",
                     static_cast<int>(call_status));
    }
}

void CiaInstallExecute(napi_env /*env*/, void* raw_data) {
    auto* data = static_cast<CiaInstallWorkData*>(raw_data);
    if (!data) {
        return;
    }
    auto last_emit = std::chrono::steady_clock::now() - std::chrono::seconds(1);
    int last_permille = -1;
    uint32_t last_sub = 0;
    data->result = AzaharOhos::InstallCiaFd(
        data->fd, data->file_name, [&](uint64_t done, uint64_t total, uint32_t sub_index) {
            if (data->progress_tsfn == nullptr) {
                return;
            }
            const auto now = std::chrono::steady_clock::now();
            const int permille = total > 0 ? static_cast<int>(done * 1000 / total) : 0;
            if (sub_index == last_sub && permille == last_permille) {
                return;
            }
            if (sub_index == last_sub && now - last_emit < std::chrono::milliseconds(100)) {
                return;
            }
            last_emit = now;
            last_permille = permille;
            last_sub = sub_index;
            auto* payload = new CiaProgressPayload{static_cast<double>(done),
                                                   static_cast<double>(total), sub_index};
            if (napi_call_threadsafe_function(data->progress_tsfn, payload,
                                              napi_tsfn_nonblocking) != napi_ok) {
                delete payload;
            }
        });
}

napi_value MakeCiaInstallResult(napi_env env, const AzaharOhos::CiaInstallResult& res) {
    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }
    napi_set_named_property(env, obj, "ok", MakeBool(env, res.ok));
    napi_set_named_property(env, obj, "code", MakeInt32(env, static_cast<int32_t>(res.code)));
    napi_set_named_property(env, obj, "message", MakeString(env, res.message));
    napi_set_named_property(env, obj, "titles", MakeCiaTitles(env, res.titles));
    napi_value apps = nullptr;
    if (napi_create_array_with_length(env, res.installed_apps.size(), &apps) == napi_ok) {
        for (size_t i = 0; i < res.installed_apps.size(); ++i) {
            napi_value item = nullptr;
            if (napi_create_object(env, &item) != napi_ok) {
                continue;
            }
            napi_set_named_property(
                env, item, "titleId",
                MakeString(env, AzaharOhos::FormatTitleId(res.installed_apps[i].title_id)));
            napi_set_named_property(env, item, "contentPath",
                                    MakeString(env, res.installed_apps[i].content_path));
            napi_set_element(env, apps, static_cast<uint32_t>(i), item);
        }
        napi_set_named_property(env, obj, "installedApps", apps);
    }
    return obj;
}

void CiaInstallComplete(napi_env env, napi_status status, void* raw_data) {
    std::unique_ptr<CiaInstallWorkData> data(static_cast<CiaInstallWorkData*>(raw_data));
    if (!data) {
        return;
    }
    if (data->fd >= 0) {
        ::close(data->fd);
        data->fd = -1;
    }
    if (data->progress_tsfn != nullptr) {
        napi_release_threadsafe_function(data->progress_tsfn, napi_tsfn_release);
        data->progress_tsfn = nullptr;
    }
    if (data->work != nullptr) {
        napi_delete_async_work(env, data->work);
        data->work = nullptr;
    }
    if (status == napi_cancelled) {
        data->result = {};
        data->result.code = AzaharOhos::CiaInstallCode::ErrorAborted;
        data->result.message = "安装任务已取消";
    }
    bool pending = false;
    if (napi_is_exception_pending(env, &pending) == napi_ok && pending) {
        napi_value ex = nullptr;
        (void)napi_get_and_clear_last_exception(env, &ex);
    }
    napi_value js_result = MakeCiaInstallResult(env, data->result);
    if (js_result != nullptr) {
        napi_resolve_deferred(env, data->deferred, js_result);
    } else {
        napi_reject_deferred(env, data->deferred, MakeString(env, "Failed to build result"));
    }
}

// installCia(fd: number, fileName: string, onProgress?: (done, total, subIndex) => void)
//   : Promise<CiaInstallResult>
napi_value InstallCia(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3] = {nullptr, nullptr, nullptr};
    int32_t fd = -1;
    std::string file_name;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2 ||
        napi_get_value_int32(env, argv[0], &fd) != napi_ok ||
        !GetStdStringArg(env, argv[1], file_name)) {
        napi_throw_type_error(env, nullptr, "installCia requires (fd: number, fileName: string)");
        return nullptr;
    }

    napi_value promise = nullptr;
    napi_deferred deferred = nullptr;
    if (napi_create_promise(env, &deferred, &promise) != napi_ok) {
        napi_throw_error(env, nullptr, "Failed to create installCia promise");
        return nullptr;
    }

    auto data = std::make_unique<CiaInstallWorkData>();
    data->deferred = deferred;
    data->file_name = file_name;
    data->fd = fd >= 0 ? ::dup(fd) : -1;

    napi_value resource_name = nullptr;
    napi_create_string_utf8(env, "AzaharInstallCia", NAPI_AUTO_LENGTH, &resource_name);

    if (argc >= 3) {
        napi_valuetype cb_type = napi_undefined;
        if (napi_typeof(env, argv[2], &cb_type) == napi_ok && cb_type == napi_function) {
            if (napi_create_threadsafe_function(env, argv[2], nullptr, resource_name, 0, 1, nullptr,
                                                nullptr, nullptr, CiaProgressCallJs,
                                                &data->progress_tsfn) != napi_ok) {
                data->progress_tsfn = nullptr;
            }
        }
    }

    auto fail = [&](const char* msg) {
        if (data->progress_tsfn != nullptr) {
            napi_release_threadsafe_function(data->progress_tsfn, napi_tsfn_release);
        }
        if (data->fd >= 0) {
            ::close(data->fd);
        }
        AzaharOhos::CiaInstallResult err{};
        err.code = AzaharOhos::CiaInstallCode::ErrorInternal;
        err.message = msg;
        napi_resolve_deferred(env, deferred, MakeCiaInstallResult(env, err));
        return promise;
    };

    if (napi_create_async_work(env, nullptr, resource_name, CiaInstallExecute, CiaInstallComplete,
                               data.get(), &data->work) != napi_ok) {
        return fail("创建安装任务失败");
    }
    if (napi_queue_async_work(env, data->work) != napi_ok) {
        napi_delete_async_work(env, data->work);
        return fail("提交安装任务失败");
    }
    (void)data.release();
    return promise;
}

// getInstalledAppContentPath(titleId: string): string
napi_value GetInstalledAppContentPath(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    std::string tid_text;
    uint64_t tid = 0;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1 ||
        !GetStdStringArg(env, argv[0], tid_text) || !AzaharOhos::ParseTitleId(tid_text, tid)) {
        return MakeString(env, "");
    }
    return MakeString(env, AzaharOhos::GetInstalledAppContentPath(tid));
}

// uninstallTitle(titleId: string): boolean
napi_value UninstallTitle(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    std::string tid_text;
    uint64_t tid = 0;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1 ||
        !GetStdStringArg(env, argv[0], tid_text) || !AzaharOhos::ParseTitleId(tid_text, tid)) {
        return MakeBool(env, false);
    }
    return MakeBool(env, AzaharOhos::UninstallTitle(tid));
}

// getActiveTitleId(): string
napi_value GetActiveTitleId(napi_env env, napi_callback_info /*info*/) {
    return MakeString(env, AzaharOhos::CoreRunner::GetInstance().GetActiveTitleId());
}

// getCheats(): CheatEntryInfo[]
napi_value GetCheats(napi_env env, napi_callback_info /*info*/) {
    const auto cheats = AzaharOhos::CoreRunner::GetInstance().GetCheats();
    napi_value arr = nullptr;
    if (napi_create_array_with_length(env, cheats.size(), &arr) != napi_ok) {
        return nullptr;
    }
    for (size_t i = 0; i < cheats.size(); ++i) {
        napi_value obj = nullptr;
        if (napi_create_object(env, &obj) != napi_ok) {
            return nullptr;
        }
        napi_set_named_property(env, obj, "index", MakeInt32(env, cheats[i].index));
        napi_set_named_property(env, obj, "name", MakeString(env, cheats[i].name));
        napi_set_named_property(env, obj, "code", MakeString(env, cheats[i].code));
        napi_set_named_property(env, obj, "comments", MakeString(env, cheats[i].comments));
        napi_set_named_property(env, obj, "enabled", MakeBool(env, cheats[i].enabled));
        napi_set_element(env, arr, static_cast<uint32_t>(i), obj);
    }
    return arr;
}

// setCheatEnabled(index: number, enabled: boolean): boolean
napi_value SetCheatEnabled(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    int32_t index = -1;
    bool enabled = false;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 2 ||
        napi_get_value_int32(env, argv[0], &index) != napi_ok ||
        napi_get_value_bool(env, argv[1], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "setCheatEnabled expects (number, boolean)");
        return nullptr;
    }
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().SetCheatEnabled(index, enabled));
}

// setAllCheatsEnabled(enabled: boolean): boolean
napi_value SetAllCheatsEnabled(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    bool enabled = false;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1 ||
        napi_get_value_bool(env, argv[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "setAllCheatsEnabled expects (boolean)");
        return nullptr;
    }
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().SetAllCheatsEnabled(enabled));
}

// addCheat(name: string, code: string, comments: string, enabled: boolean): number
napi_value AddCheat(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value argv[4] = {nullptr, nullptr, nullptr, nullptr};
    std::string name;
    std::string code;
    std::string comments;
    bool enabled = false;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 4 ||
        !GetStdStringArg(env, argv[0], name) || !GetStdStringArg(env, argv[1], code) ||
        !GetStdStringArg(env, argv[2], comments) ||
        napi_get_value_bool(env, argv[3], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "addCheat expects (string, string, string, boolean)");
        return nullptr;
    }
    return MakeInt32(env,
                     AzaharOhos::CoreRunner::GetInstance().AddCheat(name, code, comments, enabled));
}

// updateCheat(index: number, name: string, code: string, comments: string, enabled: boolean): boolean
napi_value UpdateCheat(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value argv[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
    int32_t index = -1;
    std::string name;
    std::string code;
    std::string comments;
    bool enabled = false;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 5 ||
        napi_get_value_int32(env, argv[0], &index) != napi_ok ||
        !GetStdStringArg(env, argv[1], name) || !GetStdStringArg(env, argv[2], code) ||
        !GetStdStringArg(env, argv[3], comments) ||
        napi_get_value_bool(env, argv[4], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr,
                              "updateCheat expects (number, string, string, string, boolean)");
        return nullptr;
    }
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().UpdateCheat(index, name, code,
                                                                           comments, enabled));
}

// removeCheat(index: number): boolean
napi_value RemoveCheat(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    int32_t index = -1;
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1 ||
        napi_get_value_int32(env, argv[0], &index) != napi_ok) {
        napi_throw_type_error(env, nullptr, "removeCheat expects (number)");
        return nullptr;
    }
    return MakeBool(env, AzaharOhos::CoreRunner::GetInstance().RemoveCheat(index));
}

// getRuntimeStats(): RuntimeStats
napi_value GetRuntimeStats(napi_env env, napi_callback_info /*info*/) {
    const auto stats = AzaharOhos::CoreRunner::GetInstance().GetRuntimeStats();

    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }

    napi_set_named_property(env, obj, "state", MakeInt32(env, stats.state));
    napi_set_named_property(env, obj, "backend", MakeInt32(env, stats.backend));
    napi_set_named_property(env, obj, "audioMuted", MakeBool(env, stats.audio_muted));
    napi_set_named_property(env, obj, "surfaceReady", MakeBool(env, stats.surface_ready));
    napi_set_named_property(env, obj, "surfaceWidth", MakeInt32(env, stats.surface_width));
    napi_set_named_property(env, obj, "surfaceHeight", MakeInt32(env, stats.surface_height));
    napi_set_named_property(env, obj, "systemFps", MakeDouble(env, stats.system_fps));
    napi_set_named_property(env, obj, "gameFps", MakeDouble(env, stats.game_fps));
    napi_set_named_property(env, obj, "emulationSpeed", MakeDouble(env, stats.emulation_speed));
    napi_set_named_property(env, obj, "totalFrames",
                            MakeDouble(env, static_cast<double>(stats.total_frames)));
    napi_set_named_property(env, obj, "statusText", MakeString(env, stats.status_text));
    napi_set_named_property(env, obj, "lastErrorCode", MakeInt32(env, stats.last_error_code));
    napi_set_named_property(env, obj, "lastError", MakeString(env, stats.last_error));
    napi_set_named_property(env, obj, "gamepadConnectedCount",
                            MakeInt32(env, stats.gamepad_connected_count));
    napi_set_named_property(env, obj, "activeGamepadName",
                            MakeString(env, stats.active_gamepad_name));
    napi_set_named_property(env, obj, "lastGamepadInputMs",
                            MakeDouble(env, static_cast<double>(stats.last_gamepad_input_ms)));
    return obj;
}

void EnvCleanupHook(void* /*arg*/) {
    AzaharOhos::CoreRunner::GetInstance().Stop();
    AzaharOhos::OhosGamepad::GetInstance().Shutdown();
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"add", nullptr, Add, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"initEnv", nullptr, InitEnv, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"probeDirectoryWritable", nullptr, ProbeDirectoryWritable, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"switchUserDirectory", nullptr, SwitchUserDirectory, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getSaveDirectories", nullptr, GetSaveDirectories, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"resolveTestRomPath", nullptr, ResolveTestRomPath, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"listTestRoms", nullptr, ListTestRoms, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"onSurfaceCreated", nullptr, OnSurfaceCreated, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"onSurfaceChanged", nullptr, OnSurfaceChanged, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"onSurfaceDestroyed", nullptr, OnSurfaceDestroyed, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setGraphicsBackend", nullptr, SetGraphicsBackend, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"startEmulation", nullptr, StartEmulation, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"startEmulationPath", nullptr, StartEmulationPath, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"startEmulationFd", nullptr, StartEmulationFd, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"pauseEmulation", nullptr, PauseEmulation, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"resumeEmulation", nullptr, ResumeEmulation, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"restartEmulation", nullptr, RestartEmulation, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"requestStopEmulation", nullptr, RequestStopEmulation, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"stopEmulationAsync", nullptr, StopEmulationAsync, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"stopEmulation", nullptr, StopEmulation, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"onAppBackground", nullptr, OnAppBackground, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"onAppForeground", nullptr, OnAppForeground, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setAudioMuted", nullptr, SetAudioMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isAudioMuted", nullptr, IsAudioMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setAsyncShaderCompilation", nullptr, SetAsyncShaderCompilation, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getAsyncShaderCompilation", nullptr, GetAsyncShaderCompilation, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setResolutionFactor", nullptr, SetResolutionFactor, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getResolutionFactor", nullptr, GetResolutionFactor, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setFrameLimitEnabled", nullptr, SetFrameLimitEnabled, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getFrameLimitEnabled", nullptr, GetFrameLimitEnabled, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setSpirvShaderGen", nullptr, SetSpirvShaderGen, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getSpirvShaderGen", nullptr, GetSpirvShaderGen, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setDisableSpirvOptimizer", nullptr, SetDisableSpirvOptimizer, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getDisableSpirvOptimizer", nullptr, GetDisableSpirvOptimizer, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setUseDiskShaderCache", nullptr, SetUseDiskShaderCache, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getUseDiskShaderCache", nullptr, GetUseDiskShaderCache, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setRegionValue", nullptr, SetRegionValue, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"getRegionValue", nullptr, GetRegionValue, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setApplyRegionFreePatch", nullptr, SetApplyRegionFreePatch, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getApplyRegionFreePatch", nullptr, GetApplyRegionFreePatch, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getSystemLanguage", nullptr, GetSystemLanguage, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setSystemLanguage", nullptr, SetSystemLanguage, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"getSystemCountryCode", nullptr, GetSystemCountryCode, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setSystemCountryCode", nullptr, SetSystemCountryCode, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getCountryCompatibility", nullptr, GetCountryCompatibility, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setAudioPaused", nullptr, SetAudioPaused, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"isAudioPaused", nullptr, IsAudioPaused, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setButtonState", nullptr, SetButtonState, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setAnalogState", nullptr, SetAnalogState, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setMicBlowing", nullptr, SetMicBlowing, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resetAllInputs", nullptr, ResetAllInputs, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"touchDown", nullptr, TouchDown, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"touchMove", nullptr, TouchMove, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"touchUp", nullptr, TouchUp, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setScreenLayout", nullptr, SetScreenLayout, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setSafeAreaInsets", nullptr, SetSafeAreaInsets, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"getScreenLayoutMetrics", nullptr, GetScreenLayoutMetrics, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getGamepadStatus", nullptr, GetGamepadStatus, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setGamepadButtonMapping", nullptr, SetGamepadButtonMapping, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getGamepadButtonMapping", nullptr, GetGamepadButtonMapping, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"resetGamepadMapping", nullptr, ResetGamepadMapping, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"dispatchGamepadKeyEvent", nullptr, DispatchGamepadKeyEvent, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"getLastPressedGamepadKey", nullptr, GetLastPressedGamepadKey, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"setSwitchProFixEnabled", nullptr, SetSwitchProFixEnabled, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"isSwitchProFixEnabled", nullptr, IsSwitchProFixEnabled, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"saveState", nullptr, SaveState, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"loadState", nullptr, LoadState, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"deleteSaveState", nullptr, DeleteSaveState, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"listSaveStates", nullptr, ListSaveStates, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"parseRomMetadataPath", nullptr, ParseRomMetadataPath, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"inspectCia", nullptr, InspectCia, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"installCia", nullptr, InstallCia, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getInstalledAppContentPath", nullptr, GetInstalledAppContentPath, nullptr, nullptr,
         nullptr, napi_default, nullptr},
        {"uninstallTitle", nullptr, UninstallTitle, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"parseRomMetadata", nullptr, ParseRomMetadata, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"getActiveTitleId", nullptr, GetActiveTitleId, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"getCheats", nullptr, GetCheats, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setCheatEnabled", nullptr, SetCheatEnabled, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setAllCheatsEnabled", nullptr, SetAllCheatsEnabled, nullptr, nullptr, nullptr,
         napi_default, nullptr},
        {"addCheat", nullptr, AddCheat, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"updateCheat", nullptr, UpdateCheat, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"removeCheat", nullptr, RemoveCheat, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getRuntimeStats", nullptr, GetRuntimeStats, nullptr, nullptr, nullptr, napi_default,
         nullptr},
    };
    if (napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc) != napi_ok) {
        return nullptr;
    }
    (void)napi_add_env_cleanup_hook(env, EnvCleanupHook, nullptr);
    return exports;
}
EXTERN_C_END

static napi_module demoModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "entry",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterEntryModule(void) {
    napi_module_register(&demoModule);
}
