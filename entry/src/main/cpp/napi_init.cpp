// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include <cstdint>
#include <string>
#include <vector>

#include "napi/native_api.h"
#include <rawfile/raw_file_manager.h>

#include "core_host/core_runner.h"

namespace {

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

// initEnv(filesDir: string, resMgr?: resourceManager.ResourceManager): string
napi_value InitEnv(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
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

    const std::string default_rom =
        AzaharOhos::CoreRunner::GetInstance().InitializeEnvironment(files_dir, native_res_mgr);

    if (native_res_mgr) {
        OH_ResourceManager_ReleaseNativeResourceManager(native_res_mgr);
    }
    return MakeString(env, default_rom);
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

// startEmulation(romPath: string): boolean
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

// stopEmulation(): void
napi_value StopEmulation(napi_env env, napi_callback_info /*info*/) {
    AzaharOhos::CoreRunner::GetInstance().Stop();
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

// getRuntimeStats(): RuntimeStats
napi_value GetRuntimeStats(napi_env env, napi_callback_info /*info*/) {
    const auto stats = AzaharOhos::CoreRunner::GetInstance().GetRuntimeStats();

    napi_value obj = nullptr;
    if (napi_create_object(env, &obj) != napi_ok) {
        return nullptr;
    }

    napi_set_named_property(env, obj, "state", MakeInt32(env, stats.state));
    napi_set_named_property(env, obj, "backend", MakeInt32(env, stats.backend));
    napi_set_named_property(env, obj, "surfaceReady", MakeBool(env, stats.surface_ready));
    napi_set_named_property(env, obj, "surfaceWidth", MakeInt32(env, stats.surface_width));
    napi_set_named_property(env, obj, "surfaceHeight", MakeInt32(env, stats.surface_height));
    napi_set_named_property(env, obj, "systemFps", MakeDouble(env, stats.system_fps));
    napi_set_named_property(env, obj, "gameFps", MakeDouble(env, stats.game_fps));
    napi_set_named_property(env, obj, "emulationSpeed", MakeDouble(env, stats.emulation_speed));
    napi_set_named_property(env, obj, "totalFrames",
                            MakeDouble(env, static_cast<double>(stats.total_frames)));
    napi_set_named_property(env, obj, "statusText", MakeString(env, stats.status_text));
    napi_set_named_property(env, obj, "lastError", MakeString(env, stats.last_error));
    return obj;
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"add", nullptr, Add, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"initEnv", nullptr, InitEnv, nullptr, nullptr, nullptr, napi_default, nullptr},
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
        {"stopEmulation", nullptr, StopEmulation, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setAudioMuted", nullptr, SetAudioMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isAudioMuted", nullptr, IsAudioMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setAudioPaused", nullptr, SetAudioPaused, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"isAudioPaused", nullptr, IsAudioPaused, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getRuntimeStats", nullptr, GetRuntimeStats, nullptr, nullptr, nullptr, napi_default,
         nullptr},
    };
    if (napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc) != napi_ok) {
        return nullptr;
    }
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
