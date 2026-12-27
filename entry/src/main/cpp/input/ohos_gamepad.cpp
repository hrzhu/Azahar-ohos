// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "input/ohos_gamepad.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <dlfcn.h>

#include <GameControllerKit/game_controller_type.h>
#include <GameControllerKit/game_device_event.h>
#include <GameControllerKit/game_pad_event.h>
#include <hilog/log.h>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD001
#define LOG_TAG "AzaharGamepad"

namespace AzaharOhos {

namespace {

constexpr const char* kGameControllerLibrary = "libohgame_controller.z.so";
constexpr float kStickDeadzone = 0.12f;
constexpr double kDpadAxisThreshold = 0.5;
constexpr double kTriggerAxisThreshold = 0.35;

// Forward declaration for opaque struct from <GameControllerKit/game_device.h>
struct GameDevice_AllDeviceInfos;

using FnGetAllDeviceInfos = GameController_ErrorCode (*)(GameDevice_AllDeviceInfos**);
using FnDestroyAllDeviceInfos = GameController_ErrorCode (*)(GameDevice_AllDeviceInfos**);
using FnAllDeviceInfosGetCount =
    GameController_ErrorCode (*)(const GameDevice_AllDeviceInfos*, int32_t*);
using FnAllDeviceInfosGetDeviceInfo =
    GameController_ErrorCode (*)(const GameDevice_AllDeviceInfos*, int32_t, GameDevice_DeviceInfo**);
using FnDestroyDeviceInfo = GameController_ErrorCode (*)(GameDevice_DeviceInfo**);
using FnRegisterDeviceMonitor = GameController_ErrorCode (*)(GameDevice_DeviceMonitorCallback);
using FnUnregisterDeviceMonitor = GameController_ErrorCode (*)(void);

using FnDeviceEventGetChangedType =
    GameController_ErrorCode (*)(const GameDevice_DeviceEvent*, GameDevice_StatusChangedType*);
using FnDeviceEventGetDeviceInfo =
    GameController_ErrorCode (*)(const GameDevice_DeviceEvent*, GameDevice_DeviceInfo**);
using FnDeviceInfoGetString =
    GameController_ErrorCode (*)(const GameDevice_DeviceInfo*, char**);
using FnDeviceInfoGetDeviceType =
    GameController_ErrorCode (*)(const GameDevice_DeviceInfo*, GameDevice_DeviceType*);

using FnRegisterButtonMonitor =
    GameController_ErrorCode (*)(GamePad_ButtonInputMonitorCallback);
using FnUnregisterMonitor = GameController_ErrorCode (*)(void);
using FnRegisterAxisMonitor = GameController_ErrorCode (*)(GamePad_AxisInputMonitorCallback);

using FnButtonEventGetDeviceId =
    GameController_ErrorCode (*)(const GamePad_ButtonEvent*, char**);
using FnButtonEventGetAction =
    GameController_ErrorCode (*)(const GamePad_ButtonEvent*, GamePad_Button_ActionType*);
using FnButtonEventGetCode =
    GameController_ErrorCode (*)(const GamePad_ButtonEvent*, int32_t*);

using FnAxisEventGetDeviceId = GameController_ErrorCode (*)(const GamePad_AxisEvent*, char**);
using FnAxisEventGetSourceType =
    GameController_ErrorCode (*)(const GamePad_AxisEvent*, GamePad_AxisSourceType*);
using FnAxisEventGetValue = GameController_ErrorCode (*)(const GamePad_AxisEvent*, double*);

template <typename T>
void ResolveSym(void* handle, const char* name, T& out) {
    out = reinterpret_cast<T>(::dlsym(handle, name));
}

std::string TakeKitString(char* raw) {
    if (!raw) {
        return "";
    }
    std::string out(raw);
    std::free(raw);
    return out;
}

// Static C callbacks forwarding to OhosGamepad singleton
void OnDeviceMonitorCallback(const GameDevice_DeviceEvent* event) {
    OhosGamepad::GetInstance().HandleDeviceEvent(event);
}

template <int32_t FallbackKeyCode>
void OnButtonMonitorCallback(const GamePad_ButtonEvent* event) {
    OhosGamepad::GetInstance().HandleButtonEvent(event, FallbackKeyCode);
}

void OnAxisMonitorCallback(const GamePad_AxisEvent* event) {
    OhosGamepad::GetInstance().HandleAxisEvent(event);
}

} // namespace

struct OhosGamepad::KitApi {
    FnGetAllDeviceInfos get_all_device_infos{nullptr};
    FnDestroyAllDeviceInfos destroy_all_device_infos{nullptr};
    FnAllDeviceInfosGetCount all_device_infos_get_count{nullptr};
    FnAllDeviceInfosGetDeviceInfo all_device_infos_get_device_info{nullptr};
    FnDestroyDeviceInfo destroy_device_info{nullptr};
    FnRegisterDeviceMonitor register_device_monitor{nullptr};
    FnUnregisterDeviceMonitor unregister_device_monitor{nullptr};
    FnDeviceEventGetChangedType device_event_get_changed_type{nullptr};
    FnDeviceEventGetDeviceInfo device_event_get_device_info{nullptr};
    FnDeviceInfoGetString device_info_get_device_id{nullptr};
    FnDeviceInfoGetString device_info_get_name{nullptr};
    FnDeviceInfoGetDeviceType device_info_get_device_type{nullptr};

    FnButtonEventGetDeviceId button_event_get_device_id{nullptr};
    FnButtonEventGetAction button_event_get_action{nullptr};
    FnButtonEventGetCode button_event_get_code{nullptr};

    FnAxisEventGetDeviceId axis_event_get_device_id{nullptr};
    FnAxisEventGetSourceType axis_event_get_source_type{nullptr};
    FnAxisEventGetValue axis_event_get_x{nullptr};
    FnAxisEventGetValue axis_event_get_y{nullptr};
    FnAxisEventGetValue axis_event_get_z{nullptr};
    FnAxisEventGetValue axis_event_get_rz{nullptr};
    FnAxisEventGetValue axis_event_get_hat_x{nullptr};
    FnAxisEventGetValue axis_event_get_hat_y{nullptr};
    FnAxisEventGetValue axis_event_get_brake{nullptr};
    FnAxisEventGetValue axis_event_get_gas{nullptr};

    struct ButtonMonitorPair {
        FnRegisterButtonMonitor reg{nullptr};
        FnUnregisterMonitor unreg{nullptr};
        GamePad_ButtonInputMonitorCallback cb{nullptr};
        bool registered{false};
    };

    struct AxisMonitorPair {
        FnRegisterAxisMonitor reg{nullptr};
        FnUnregisterMonitor unreg{nullptr};
        bool registered{false};
    };

    bool device_monitor_registered{false};
    std::vector<ButtonMonitorPair> button_monitors;
    std::vector<AxisMonitorPair> axis_monitors;
};

class OhosGamepad::CallbackGuard {
public:
    explicit CallbackGuard(OhosGamepad& owner) noexcept : owner_(owner) {
        owner_.active_callbacks_.fetch_add(1, std::memory_order_seq_cst);
        if (owner_.initialized_.load(std::memory_order_seq_cst)) {
            api_ = owner_.api_.load(std::memory_order_acquire);
        }
    }

    ~CallbackGuard() {
        if (owner_.active_callbacks_.fetch_sub(1, std::memory_order_acq_rel) == 1) {
            std::scoped_lock lock(owner_.drain_mutex_);
            owner_.drain_cv_.notify_all();
        }
    }

    CallbackGuard(const CallbackGuard&) = delete;
    CallbackGuard& operator=(const CallbackGuard&) = delete;

    KitApi* Api() const noexcept {
        return api_;
    }

private:
    OhosGamepad& owner_;
    KitApi* api_{nullptr};
};

OhosGamepad& OhosGamepad::GetInstance() {
    static OhosGamepad instance;
    return instance;
}

OhosGamepad::OhosGamepad() {
    std::scoped_lock lock(state_mutex_);
    LoadDefaultMappingLocked();
}

OhosGamepad::~OhosGamepad() {
    Shutdown();
}

int64_t OhosGamepad::CurrentEpochMs() noexcept {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
               std::chrono::system_clock::now().time_since_epoch())
        .count();
}

void OhosGamepad::ApplyRadialDeadzone(float& x, float& y, float deadzone) noexcept {
    if (!std::isfinite(x)) {
        x = 0.0f;
    }
    if (!std::isfinite(y)) {
        y = 0.0f;
    }
    x = std::clamp(x, -1.0f, 1.0f);
    y = std::clamp(y, -1.0f, 1.0f);

    const float mag = std::sqrt(x * x + y * y);
    if (mag <= deadzone) {
        x = 0.0f;
        y = 0.0f;
        return;
    }
    const float rescaled = std::min(1.0f, (mag - deadzone) / (1.0f - deadzone));
    x = (x / mag) * rescaled;
    y = (y / mag) * rescaled;
}

void OhosGamepad::LoadDefaultMappingLocked() {
    button_mapping_.clear();
    button_mapping_[GamepadKeyCode::BUTTON_A] = Button3DS::A;
    button_mapping_[GamepadKeyCode::BUTTON_B] = Button3DS::B;
    button_mapping_[GamepadKeyCode::BUTTON_X] = Button3DS::X;
    button_mapping_[GamepadKeyCode::BUTTON_Y] = Button3DS::Y;
    button_mapping_[GamepadKeyCode::DPAD_UP] = Button3DS::Up;
    button_mapping_[GamepadKeyCode::DPAD_DOWN] = Button3DS::Down;
    button_mapping_[GamepadKeyCode::DPAD_LEFT] = Button3DS::Left;
    button_mapping_[GamepadKeyCode::DPAD_RIGHT] = Button3DS::Right;
    button_mapping_[GamepadKeyCode::BUTTON_L1] = Button3DS::L;
    button_mapping_[GamepadKeyCode::BUTTON_R1] = Button3DS::R;
    button_mapping_[GamepadKeyCode::BUTTON_L2] = Button3DS::ZL;
    button_mapping_[GamepadKeyCode::BUTTON_R2] = Button3DS::ZR;
    button_mapping_[GamepadKeyCode::BUTTON_START] = Button3DS::Start;
    button_mapping_[GamepadKeyCode::BUTTON_SELECT] = Button3DS::Select;
    button_mapping_[GamepadKeyCode::BUTTON_C] = Button3DS::Select;
    button_mapping_[GamepadKeyCode::BUTTON_MODE] = Button3DS::Home;
}

bool OhosGamepad::Initialize() {
    std::scoped_lock lock(lifecycle_mutex_);
    if (initialized_.load(std::memory_order_acquire)) {
        return kit_available_.load(std::memory_order_acquire);
    }

    void* handle = ::dlopen(kGameControllerLibrary, RTLD_LAZY);
    if (!handle) {
        const char* dl_err = ::dlerror();
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "GameControllerKit (%{public}s) unavailable on this OS/API level: %{public}s",
                     kGameControllerLibrary, dl_err ? dl_err : "unknown");
        kit_available_.store(false, std::memory_order_release);
        initialized_.store(true, std::memory_order_release);
        return false;
    }

    auto* loaded = new KitApi();

    // Resolve strictly @since 21 symbols (skipping @since 26.0.1 additions)
    ResolveSym(handle, "OH_GameDevice_GetAllDeviceInfos", loaded->get_all_device_infos);
    ResolveSym(handle, "OH_GameDevice_DestroyAllDeviceInfos", loaded->destroy_all_device_infos);
    ResolveSym(handle, "OH_GameDevice_AllDeviceInfos_GetCount", loaded->all_device_infos_get_count);
    ResolveSym(handle, "OH_GameDevice_AllDeviceInfos_GetDeviceInfo",
               loaded->all_device_infos_get_device_info);
    ResolveSym(handle, "OH_GameDevice_DestroyDeviceInfo", loaded->destroy_device_info);
    ResolveSym(handle, "OH_GameDevice_RegisterDeviceMonitor", loaded->register_device_monitor);
    ResolveSym(handle, "OH_GameDevice_UnregisterDeviceMonitor", loaded->unregister_device_monitor);
    ResolveSym(handle, "OH_GameDevice_DeviceEvent_GetChangedType",
               loaded->device_event_get_changed_type);
    ResolveSym(handle, "OH_GameDevice_DeviceEvent_GetDeviceInfo",
               loaded->device_event_get_device_info);
    ResolveSym(handle, "OH_GameDevice_DeviceInfo_GetDeviceId", loaded->device_info_get_device_id);
    ResolveSym(handle, "OH_GameDevice_DeviceInfo_GetName", loaded->device_info_get_name);
    ResolveSym(handle, "OH_GameDevice_DeviceInfo_GetDeviceType",
               loaded->device_info_get_device_type);

    ResolveSym(handle, "OH_GamePad_ButtonEvent_GetDeviceId", loaded->button_event_get_device_id);
    ResolveSym(handle, "OH_GamePad_ButtonEvent_GetButtonAction", loaded->button_event_get_action);
    ResolveSym(handle, "OH_GamePad_ButtonEvent_GetButtonCode", loaded->button_event_get_code);

    ResolveSym(handle, "OH_GamePad_AxisEvent_GetDeviceId", loaded->axis_event_get_device_id);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetAxisSourceType",
               loaded->axis_event_get_source_type);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetXAxisValue", loaded->axis_event_get_x);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetYAxisValue", loaded->axis_event_get_y);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetZAxisValue", loaded->axis_event_get_z);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetRZAxisValue", loaded->axis_event_get_rz);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetHatXAxisValue", loaded->axis_event_get_hat_x);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetHatYAxisValue", loaded->axis_event_get_hat_y);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetBrakeAxisValue", loaded->axis_event_get_brake);
    ResolveSym(handle, "OH_GamePad_AxisEvent_GetGasAxisValue", loaded->axis_event_get_gas);

    auto add_btn_monitor = [&](const char* reg_name, const char* unreg_name,
                               GamePad_ButtonInputMonitorCallback cb) {
        KitApi::ButtonMonitorPair pair{};
        ResolveSym(handle, reg_name, pair.reg);
        ResolveSym(handle, unreg_name, pair.unreg);
        pair.cb = cb;
        if (pair.reg) {
            loaded->button_monitors.push_back(pair);
        }
    };

    add_btn_monitor("OH_GamePad_ButtonA_RegisterButtonInputMonitor",
                    "OH_GamePad_ButtonA_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_A>);
    add_btn_monitor("OH_GamePad_ButtonB_RegisterButtonInputMonitor",
                    "OH_GamePad_ButtonB_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_B>);
    add_btn_monitor("OH_GamePad_ButtonX_RegisterButtonInputMonitor",
                    "OH_GamePad_ButtonX_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_X>);
    add_btn_monitor("OH_GamePad_ButtonY_RegisterButtonInputMonitor",
                    "OH_GamePad_ButtonY_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_Y>);
    add_btn_monitor("OH_GamePad_ButtonC_RegisterButtonInputMonitor",
                    "OH_GamePad_ButtonC_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_C>);
    add_btn_monitor("OH_GamePad_ButtonMenu_RegisterButtonInputMonitor",
                    "OH_GamePad_ButtonMenu_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_START>);
    add_btn_monitor("OH_GamePad_ButtonHome_RegisterButtonInputMonitor",
                    "OH_GamePad_ButtonHome_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_MODE>);
    add_btn_monitor("OH_GamePad_LeftShoulder_RegisterButtonInputMonitor",
                    "OH_GamePad_LeftShoulder_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_L1>);
    add_btn_monitor("OH_GamePad_RightShoulder_RegisterButtonInputMonitor",
                    "OH_GamePad_RightShoulder_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_R1>);
    add_btn_monitor("OH_GamePad_LeftTrigger_RegisterButtonInputMonitor",
                    "OH_GamePad_LeftTrigger_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_L2>);
    add_btn_monitor("OH_GamePad_RightTrigger_RegisterButtonInputMonitor",
                    "OH_GamePad_RightTrigger_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_R2>);
    add_btn_monitor("OH_GamePad_Dpad_UpButton_RegisterButtonInputMonitor",
                    "OH_GamePad_Dpad_UpButton_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::DPAD_UP>);
    add_btn_monitor("OH_GamePad_Dpad_DownButton_RegisterButtonInputMonitor",
                    "OH_GamePad_Dpad_DownButton_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::DPAD_DOWN>);
    add_btn_monitor("OH_GamePad_Dpad_LeftButton_RegisterButtonInputMonitor",
                    "OH_GamePad_Dpad_LeftButton_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::DPAD_LEFT>);
    add_btn_monitor("OH_GamePad_Dpad_RightButton_RegisterButtonInputMonitor",
                    "OH_GamePad_Dpad_RightButton_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::DPAD_RIGHT>);
    add_btn_monitor("OH_GamePad_LeftThumbstick_RegisterButtonInputMonitor",
                    "OH_GamePad_LeftThumbstick_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_THUMBL>);
    add_btn_monitor("OH_GamePad_RightThumbstick_RegisterButtonInputMonitor",
                    "OH_GamePad_RightThumbstick_UnregisterButtonInputMonitor",
                    &OnButtonMonitorCallback<GamepadKeyCode::BUTTON_THUMBR>);

    auto add_axis_monitor = [&](const char* reg_name, const char* unreg_name) {
        KitApi::AxisMonitorPair pair{};
        ResolveSym(handle, reg_name, pair.reg);
        ResolveSym(handle, unreg_name, pair.unreg);
        if (pair.reg) {
            loaded->axis_monitors.push_back(pair);
        }
    };

    add_axis_monitor("OH_GamePad_Dpad_RegisterAxisInputMonitor",
                     "OH_GamePad_Dpad_UnregisterAxisInputMonitor");
    add_axis_monitor("OH_GamePad_LeftThumbstick_RegisterAxisInputMonitor",
                     "OH_GamePad_LeftThumbstick_UnregisterAxisInputMonitor");
    add_axis_monitor("OH_GamePad_RightThumbstick_RegisterAxisInputMonitor",
                     "OH_GamePad_RightThumbstick_UnregisterAxisInputMonitor");
    add_axis_monitor("OH_GamePad_LeftTrigger_RegisterAxisInputMonitor",
                     "OH_GamePad_LeftTrigger_UnregisterAxisInputMonitor");
    add_axis_monitor("OH_GamePad_RightTrigger_RegisterAxisInputMonitor",
                     "OH_GamePad_RightTrigger_UnregisterAxisInputMonitor");

    lib_handle_ = handle;
    api_.store(loaded, std::memory_order_release);
    kit_available_.store(true, std::memory_order_release);
    initialized_.store(true, std::memory_order_seq_cst);

    // Query currently attached controllers before registering hotplug & input callbacks
    RefreshConnectedDevicesLocked(loaded);

    if (loaded->register_device_monitor) {
        const auto rc = loaded->register_device_monitor(&OnDeviceMonitorCallback);
        loaded->device_monitor_registered = (rc == GAME_CONTROLLER_SUCCESS);
    }

    int32_t btn_ok = 0;
    for (auto& m : loaded->button_monitors) {
        if (m.reg && m.reg(m.cb) == GAME_CONTROLLER_SUCCESS) {
            m.registered = true;
            ++btn_ok;
        }
    }

    int32_t axis_ok = 0;
    for (auto& m : loaded->axis_monitors) {
        if (m.reg && m.reg(&OnAxisMonitorCallback) == GAME_CONTROLLER_SUCCESS) {
            m.registered = true;
            ++axis_ok;
        }
    }

    int32_t connected = 0;
    {
        std::scoped_lock slock(state_mutex_);
        connected = static_cast<int32_t>(connected_devices_.size());
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "GameControllerKit initialized: devices=%{public}d btnMonitors=%{public}d "
                 "axisMonitors=%{public}d",
                 connected, btn_ok, axis_ok);
    return true;
}

void OhosGamepad::Shutdown() {
    std::scoped_lock lock(lifecycle_mutex_);
    if (!initialized_.exchange(false, std::memory_order_seq_cst)) {
        return;
    }

    KitApi* const api = api_.load(std::memory_order_acquire);
    if (api) {
        for (auto& m : api->axis_monitors) {
            if (m.registered && m.unreg) {
                (void)m.unreg();
                m.registered = false;
            }
        }
        for (auto& m : api->button_monitors) {
            if (m.registered && m.unreg) {
                (void)m.unreg();
                m.registered = false;
            }
        }
        if (api->device_monitor_registered && api->unregister_device_monitor) {
            (void)api->unregister_device_monitor();
            api->device_monitor_registered = false;
        }
    }

    // Wait for all in-flight Kit callbacks to finish before deleting KitApi or dlclose().
    {
        std::unique_lock<std::mutex> dlock(drain_mutex_);
        drain_cv_.wait(dlock, [this] {
            return active_callbacks_.load(std::memory_order_acquire) == 0;
        });
    }

    api_.store(nullptr, std::memory_order_release);
    delete api;

    if (lib_handle_) {
        ::dlclose(lib_handle_);
        lib_handle_ = nullptr;
    }

    kit_available_.store(false, std::memory_order_release);
    {
        std::scoped_lock slock(state_mutex_);
        connected_devices_.clear();
        active_device_id_.clear();
        active_device_name_.clear();
        ClearPressedStateLocked();
    }
    OhosInputHub::GetInstance().ResetGamepadInputs();
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, "GameControllerKit shut down cleanly");
}

void OhosGamepad::SetBackgrounded(bool backgrounded) {
    std::scoped_lock slock(state_mutex_);
    backgrounded_.store(backgrounded, std::memory_order_release);
    if (backgrounded) {
        ClearPressedStateLocked();
        OhosInputHub::GetInstance().ResetGamepadInputs();
    }
}

void OhosGamepad::RefreshConnectedDevicesLocked(KitApi* api) {
    if (!api || !api->get_all_device_infos || !api->all_device_infos_get_count ||
        !api->all_device_infos_get_device_info || !api->destroy_all_device_infos) {
        return;
    }

    GameDevice_AllDeviceInfos* all_infos = nullptr;
    const auto rc = api->get_all_device_infos(&all_infos);
    if (rc != GAME_CONTROLLER_SUCCESS || !all_infos) {
        return;
    }

    int32_t count = 0;
    if (api->all_device_infos_get_count(all_infos, &count) == GAME_CONTROLLER_SUCCESS &&
        count > 0) {
        std::scoped_lock slock(state_mutex_);
        for (int32_t i = 0; i < count; ++i) {
            GameDevice_DeviceInfo* info = nullptr;
            if (api->all_device_infos_get_device_info(all_infos, i, &info) !=
                    GAME_CONTROLLER_SUCCESS ||
                !info) {
                continue;
            }

            GameDevice_DeviceType dev_type = UNKNOWN;
            if (api->device_info_get_device_type) {
                (void)api->device_info_get_device_type(info, &dev_type);
            }

            char* raw_id = nullptr;
            char* raw_name = nullptr;
            if (api->device_info_get_device_id) {
                (void)api->device_info_get_device_id(info, &raw_id);
            }
            if (api->device_info_get_name) {
                (void)api->device_info_get_name(info, &raw_name);
            }
            const std::string dev_id = TakeKitString(raw_id);
            const std::string dev_name = TakeKitString(raw_name);

            if (api->destroy_device_info) {
                (void)api->destroy_device_info(&info);
            }

            if (dev_type == GAME_PAD && !dev_id.empty()) {
                const std::string display = dev_name.empty() ? "Gamepad" : dev_name;
                connected_devices_[dev_id] = display;
                if (active_device_id_.empty()) {
                    active_device_id_ = dev_id;
                    active_device_name_ = display;
                }
            }
        }
    }

    (void)api->destroy_all_device_infos(&all_infos);
}

void OhosGamepad::ClearPressedStateLocked() {
    pressed_digital_keys_.clear();
    pressed_hat_keys_.clear();
    pressed_trigger_keys_.clear();
}

void OhosGamepad::RecomputeButtonMaskLocked() {
    uint32_t mask = 0;
    auto accumulate = [&](const std::set<int32_t>& keys) {
        for (int32_t key : keys) {
            auto it = button_mapping_.find(key);
            if (it != button_mapping_.end()) {
                const int32_t idx = static_cast<int32_t>(it->second);
                if (IsValidButton3DS(idx)) {
                    mask |= (1u << static_cast<uint32_t>(idx));
                }
            }
        }
    };
    accumulate(pressed_digital_keys_);
    accumulate(pressed_hat_keys_);
    accumulate(pressed_trigger_keys_);
    OhosInputHub::GetInstance().SetGamepadButtonMask(mask);
}

void OhosGamepad::RecordActivityLocked(const std::string& device_id) {
    last_input_timestamp_ms_.store(CurrentEpochMs(), std::memory_order_release);
    if (device_id.empty()) {
        return;
    }
    auto it = connected_devices_.find(device_id);
    if (it == connected_devices_.end()) {
        connected_devices_[device_id] = "Gamepad";
        active_device_id_ = device_id;
        active_device_name_ = "Gamepad";
    } else {
        active_device_id_ = device_id;
        active_device_name_ = it->second;
    }
}

void OhosGamepad::HandleDeviceEvent(const void* raw_event) {
    CallbackGuard guard(*this);
    KitApi* const api = guard.Api();
    if (!api || !raw_event) {
        return;
    }
    const auto* event = static_cast<const GameDevice_DeviceEvent*>(raw_event);

    GameDevice_StatusChangedType status = OFFLINE;
    if (!api->device_event_get_changed_type ||
        api->device_event_get_changed_type(event, &status) != GAME_CONTROLLER_SUCCESS) {
        return;
    }

    GameDevice_DeviceInfo* info = nullptr;
    if (!api->device_event_get_device_info ||
        api->device_event_get_device_info(event, &info) != GAME_CONTROLLER_SUCCESS || !info) {
        return;
    }

    GameDevice_DeviceType dev_type = UNKNOWN;
    if (api->device_info_get_device_type) {
        (void)api->device_info_get_device_type(info, &dev_type);
    }

    char* raw_id = nullptr;
    char* raw_name = nullptr;
    if (api->device_info_get_device_id) {
        (void)api->device_info_get_device_id(info, &raw_id);
    }
    if (api->device_info_get_name) {
        (void)api->device_info_get_name(info, &raw_name);
    }
    const std::string dev_id = TakeKitString(raw_id);
    const std::string dev_name = TakeKitString(raw_name);

    if (api->destroy_device_info) {
        (void)api->destroy_device_info(&info);
    }

    if (dev_id.empty()) {
        return;
    }

    std::scoped_lock slock(state_mutex_);
    if (status == ONLINE) {
        if (dev_type == GAME_PAD || dev_type == UNKNOWN) {
            const std::string display = dev_name.empty() ? "Gamepad" : dev_name;
            connected_devices_[dev_id] = display;
            active_device_id_ = dev_id;
            active_device_name_ = display;
            OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                         "Gamepad connected: id=%{public}s name=%{public}s total=%{public}zu",
                         dev_id.c_str(), display.c_str(), connected_devices_.size());
        }
    } else {
        connected_devices_.erase(dev_id);
        const bool was_active = (active_device_id_ == dev_id);
        if (was_active || connected_devices_.empty()) {
            ClearPressedStateLocked();
            OhosInputHub::GetInstance().ResetGamepadInputs();
            if (!connected_devices_.empty()) {
                active_device_id_ = connected_devices_.begin()->first;
                active_device_name_ = connected_devices_.begin()->second;
            } else {
                active_device_id_.clear();
                active_device_name_.clear();
            }
        }
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "Gamepad disconnected: id=%{public}s remaining=%{public}zu", dev_id.c_str(),
                     connected_devices_.size());
    }
}

void OhosGamepad::HandleButtonEvent(const void* raw_event, int32_t fallback_key_code) {
    CallbackGuard guard(*this);
    KitApi* const api = guard.Api();
    if (!api || !raw_event || backgrounded_.load(std::memory_order_acquire)) {
        return;
    }
    const auto* event = static_cast<const GamePad_ButtonEvent*>(raw_event);

    GamePad_Button_ActionType action = UP;
    if (!api->button_event_get_action ||
        api->button_event_get_action(event, &action) != GAME_CONTROLLER_SUCCESS) {
        return;
    }

    int32_t code = 0;
    if (api->button_event_get_code) {
        (void)api->button_event_get_code(event, &code);
    }

    char* raw_id = nullptr;
    if (api->button_event_get_device_id) {
        (void)api->button_event_get_device_id(event, &raw_id);
    }
    const std::string dev_id = TakeKitString(raw_id);

    std::scoped_lock slock(state_mutex_);
    if (backgrounded_.load(std::memory_order_acquire)) {
        return;
    }
    // Prefer the physical code reported by the kit when it has an explicit binding;
    // otherwise fall back to the monitor's canonical key code.
    int32_t effective_code = fallback_key_code;
    if (code > 0 && (button_mapping_.find(code) != button_mapping_.end() ||
                     button_mapping_.find(fallback_key_code) == button_mapping_.end())) {
        effective_code = code;
    }

    if (action == DOWN) {
        pressed_digital_keys_.insert(effective_code);
    } else {
        pressed_digital_keys_.erase(effective_code);
        if (code > 0) {
            pressed_digital_keys_.erase(code);
        }
        pressed_digital_keys_.erase(fallback_key_code);
    }

    RecomputeButtonMaskLocked();
    RecordActivityLocked(dev_id);
}

void OhosGamepad::HandleAxisEvent(const void* raw_event) {
    CallbackGuard guard(*this);
    KitApi* const api = guard.Api();
    if (!api || !raw_event || backgrounded_.load(std::memory_order_acquire)) {
        return;
    }
    const auto* event = static_cast<const GamePad_AxisEvent*>(raw_event);

    GamePad_AxisSourceType source = DPAD;
    if (!api->axis_event_get_source_type ||
        api->axis_event_get_source_type(event, &source) != GAME_CONTROLLER_SUCCESS) {
        return;
    }

    char* raw_id = nullptr;
    if (api->axis_event_get_device_id) {
        (void)api->axis_event_get_device_id(event, &raw_id);
    }
    const std::string dev_id = TakeKitString(raw_id);

    switch (source) {
    case LEFT_THUMBSTICK: {
        double raw_x = 0.0;
        double raw_y = 0.0;
        if (api->axis_event_get_x) {
            (void)api->axis_event_get_x(event, &raw_x);
        }
        if (api->axis_event_get_y) {
            (void)api->axis_event_get_y(event, &raw_y);
        }
        // Invert Y: HID joystick up is -1.0 while Azahar AnalogDevice up is +1.0
        float x = static_cast<float>(raw_x);
        float y = static_cast<float>(-raw_y);
        ApplyRadialDeadzone(x, y, kStickDeadzone);
        std::scoped_lock slock(state_mutex_);
        if (backgrounded_.load(std::memory_order_acquire)) {
            break;
        }
        OhosInputHub::GetInstance().SetGamepadAnalog(Analog3DS::CirclePad, x, y);
        if (x != 0.0f || y != 0.0f) {
            RecordActivityLocked(dev_id);
        }
        break;
    }

    case RIGHT_THUMBSTICK: {
        double raw_z = 0.0;
        double raw_rz = 0.0;
        bool got_z = false;
        bool got_rz = false;
        if (api->axis_event_get_z) {
            got_z = (api->axis_event_get_z(event, &raw_z) == GAME_CONTROLLER_SUCCESS);
        }
        if (api->axis_event_get_rz) {
            got_rz = (api->axis_event_get_rz(event, &raw_rz) == GAME_CONTROLLER_SUCCESS);
        }
        if (!got_z && !got_rz) {
            if (api->axis_event_get_x) {
                (void)api->axis_event_get_x(event, &raw_z);
            }
            if (api->axis_event_get_y) {
                (void)api->axis_event_get_y(event, &raw_rz);
            }
        }
        float x = static_cast<float>(raw_z);
        float y = static_cast<float>(-raw_rz);
        ApplyRadialDeadzone(x, y, kStickDeadzone);
        std::scoped_lock slock(state_mutex_);
        if (backgrounded_.load(std::memory_order_acquire)) {
            break;
        }
        OhosInputHub::GetInstance().SetGamepadAnalog(Analog3DS::CStick, x, y);
        if (x != 0.0f || y != 0.0f) {
            RecordActivityLocked(dev_id);
        }
        break;
    }

    case DPAD: {
        double hat_x = 0.0;
        double hat_y = 0.0;
        if (api->axis_event_get_hat_x) {
            (void)api->axis_event_get_hat_x(event, &hat_x);
        }
        if (api->axis_event_get_hat_y) {
            (void)api->axis_event_get_hat_y(event, &hat_y);
        }

        std::scoped_lock slock(state_mutex_);
        if (backgrounded_.load(std::memory_order_acquire)) {
            break;
        }
        pressed_hat_keys_.clear();
        if (hat_x < -kDpadAxisThreshold) {
            pressed_hat_keys_.insert(GamepadKeyCode::DPAD_LEFT);
        } else if (hat_x > kDpadAxisThreshold) {
            pressed_hat_keys_.insert(GamepadKeyCode::DPAD_RIGHT);
        }
        if (hat_y < -kDpadAxisThreshold) {
            pressed_hat_keys_.insert(GamepadKeyCode::DPAD_UP);
        } else if (hat_y > kDpadAxisThreshold) {
            pressed_hat_keys_.insert(GamepadKeyCode::DPAD_DOWN);
        }
        RecomputeButtonMaskLocked();
        if (!pressed_hat_keys_.empty()) {
            RecordActivityLocked(dev_id);
        }
        break;
    }

    case LEFT_TRIGGER: {
        double brake = 0.0;
        if (api->axis_event_get_brake) {
            (void)api->axis_event_get_brake(event, &brake);
        }
        const bool pressed = (brake > kTriggerAxisThreshold);
        std::scoped_lock slock(state_mutex_);
        if (backgrounded_.load(std::memory_order_acquire)) {
            break;
        }
        if (pressed) {
            pressed_trigger_keys_.insert(GamepadKeyCode::BUTTON_L2);
            RecordActivityLocked(dev_id);
        } else {
            pressed_trigger_keys_.erase(GamepadKeyCode::BUTTON_L2);
        }
        RecomputeButtonMaskLocked();
        break;
    }

    case RIGHT_TRIGGER: {
        double gas = 0.0;
        if (api->axis_event_get_gas) {
            (void)api->axis_event_get_gas(event, &gas);
        }
        const bool pressed = (gas > kTriggerAxisThreshold);
        std::scoped_lock slock(state_mutex_);
        if (backgrounded_.load(std::memory_order_acquire)) {
            break;
        }
        if (pressed) {
            pressed_trigger_keys_.insert(GamepadKeyCode::BUTTON_R2);
            RecordActivityLocked(dev_id);
        } else {
            pressed_trigger_keys_.erase(GamepadKeyCode::BUTTON_R2);
        }
        RecomputeButtonMaskLocked();
        break;
    }

    default:
        break;
    }
}

bool OhosGamepad::SetButtonMapping(int32_t physical_key_code, int32_t button_3ds) {
    if (physical_key_code <= 0) {
        return false;
    }
    std::scoped_lock slock(state_mutex_);
    if (button_3ds < 0) {
        button_mapping_.erase(physical_key_code);
        RecomputeButtonMaskLocked();
        return true;
    }
    if (!IsValidButton3DS(button_3ds)) {
        return false;
    }
    button_mapping_[physical_key_code] = static_cast<Button3DS>(button_3ds);
    RecomputeButtonMaskLocked();
    return true;
}

std::vector<GamepadButtonBinding> OhosGamepad::GetButtonMapping() const {
    std::scoped_lock slock(state_mutex_);
    std::vector<GamepadButtonBinding> out;
    out.reserve(button_mapping_.size());
    for (const auto& [key_code, btn] : button_mapping_) {
        out.push_back({key_code, static_cast<int32_t>(btn)});
    }
    std::sort(out.begin(), out.end(),
              [](const GamepadButtonBinding& a, const GamepadButtonBinding& b) {
                  return a.key_code < b.key_code;
              });
    return out;
}

void OhosGamepad::ResetMapping() {
    std::scoped_lock slock(state_mutex_);
    LoadDefaultMappingLocked();
    RecomputeButtonMaskLocked();
}

GamepadStatus OhosGamepad::GetStatus() const {
    GamepadStatus status{};
    status.available = kit_available_.load(std::memory_order_acquire);
    status.last_input_timestamp_ms = last_input_timestamp_ms_.load(std::memory_order_acquire);
    std::scoped_lock slock(state_mutex_);
    status.connected_count = static_cast<int32_t>(connected_devices_.size());
    status.active_device_name = active_device_name_;
    return status;
}

} // namespace AzaharOhos
