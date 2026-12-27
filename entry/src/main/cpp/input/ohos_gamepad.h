// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <unordered_map>
#include <vector>

#include "input/ohos_input.h"

namespace AzaharOhos {

/// Standard OHOS GamePad physical key codes (aligned with <multimodalinput/oh_key_code.h>)
namespace GamepadKeyCode {
constexpr int32_t DPAD_UP = 2012;
constexpr int32_t DPAD_DOWN = 2013;
constexpr int32_t DPAD_LEFT = 2014;
constexpr int32_t DPAD_RIGHT = 2015;
constexpr int32_t BUTTON_A = 2301;
constexpr int32_t BUTTON_B = 2302;
constexpr int32_t BUTTON_C = 2303;
constexpr int32_t BUTTON_X = 2304;
constexpr int32_t BUTTON_Y = 2305;
constexpr int32_t BUTTON_Z = 2306;
constexpr int32_t BUTTON_L1 = 2307;
constexpr int32_t BUTTON_R1 = 2308;
constexpr int32_t BUTTON_L2 = 2309;
constexpr int32_t BUTTON_R2 = 2310;
constexpr int32_t BUTTON_SELECT = 2311;
constexpr int32_t BUTTON_START = 2312;
constexpr int32_t BUTTON_MODE = 2313;
constexpr int32_t BUTTON_THUMBL = 2314;
constexpr int32_t BUTTON_THUMBR = 2315;
} // namespace GamepadKeyCode

struct GamepadButtonBinding {
    int32_t key_code{0};
    int32_t button{0};
};

struct GamepadStatus {
    bool available{false};
    int32_t connected_count{0};
    std::string active_device_name;
    int64_t last_input_timestamp_ms{0};
};

struct GamepadLastKeyEvent {
    int32_t key_code{0};
    uint64_t seq{0};
};

/**
 * Physical Bluetooth/USB gamepad bridge powered by HarmonyOS Game Controller Kit C API
 * (libohgame_controller.z.so, @since 21).
 *
 * Uses runtime dlopen/dlsym so libentry.so has ZERO link-time DT_NEEDED dependency on
 * API 21+ libraries and degrades cleanly on API 20 devices.
 */
class OhosGamepad {
public:
    static OhosGamepad& GetInstance();

    /// Loads libohgame_controller.z.so dynamically and registers device/button/axis monitors.
    /// Idempotent and safe when no controller is connected or on API 20 devices without the kit.
    bool Initialize();

    /// Unregisters all callbacks, clears gamepad input state, and closes the library handle.
    void Shutdown();

    /// Suppresses input forwarding while backgrounded and clears any held gamepad buttons/axes.
    void SetBackgrounded(bool backgrounded);

    /// Runtime button remapping: binds physicalKeyCode -> Button3DS (or unbinds if button < 0).
    bool SetButtonMapping(int32_t physical_key_code, int32_t button_3ds);
    std::vector<GamepadButtonBinding> GetButtonMapping() const;
    void ResetMapping();

    /// Controls automatic Switch Pro (0x057E:0x2009) default keymap workaround on HarmonyOS.
    /// Default ON; users can turn it OFF if a future HarmonyOS release fixes the HID driver.
    void SetSwitchProFixEnabled(bool enabled);
    bool IsSwitchProFixEnabled() const;

    /// Snapshot of connected gamepad count, active device name, and last input Unix timestamp (ms).
    GamepadStatus GetStatus() const;

    /// Returns the most recently pressed physical gamepad keyCode with a monotonic sequence number
    /// (used by the UI key-mapping capture modal to capture Kit, Nonstandard, and Trigger inputs).
    GamepadLastKeyEvent GetLastPressedKey() const;

    /// Fallback host KeyEvent path from ArkUI onKeyEvent for keys that GameControllerKit does not
    /// dispatch to its standard monitors (e.g. KEYCODE_BUTTON_SELECT=2311 or nonstandard mappings).
    void HandleHostKeyEvent(int32_t key_code, bool pressed);

    /// Internal callback dispatchers (invoked by static C trampolines)
    void HandleDeviceEvent(const void* device_event);
    void HandleButtonEvent(const void* button_event, int32_t fallback_key_code);
    void HandleAxisEvent(const void* axis_event);

private:
    OhosGamepad();
    ~OhosGamepad();
    OhosGamepad(const OhosGamepad&) = delete;
    OhosGamepad& operator=(const OhosGamepad&) = delete;

    struct KitApi;
    class CallbackGuard;
    struct DeviceMeta {
        std::string name;
        int32_t vendor{0};
        int32_t product{0};
    };

    static bool IsSwitchProDevice(const DeviceMeta& meta) noexcept;
    void LoadStandardDefaultMappingLocked();
    void LoadSwitchProDefaultMappingLocked();
    void LoadDefaultMappingForActiveDeviceLocked();
    void RefreshConnectedDevicesLocked(KitApi* api);
    void RecomputeButtonMaskLocked();
    void ClearPressedStateLocked();
    void RecordActivityLocked(const std::string& device_id);
    static int64_t CurrentEpochMs() noexcept;
    static void ApplyRadialDeadzone(float& x, float& y, float deadzone) noexcept;

    std::mutex lifecycle_mutex_;
    void* lib_handle_{nullptr};
    std::atomic<KitApi*> api_{nullptr};
    std::atomic<bool> kit_available_{false};
    std::atomic<bool> initialized_{false};
    std::atomic<bool> backgrounded_{false};
    std::atomic<int32_t> active_callbacks_{0};
    std::mutex drain_mutex_;
    std::condition_variable drain_cv_;

    mutable std::mutex state_mutex_;
    std::map<std::string, DeviceMeta> connected_devices_; // deviceId -> metadata
    std::string active_device_id_;
    std::string active_device_name_;
    bool has_custom_mapping_{false};
    bool switch_pro_fix_enabled_{true};
    bool active_profile_is_switch_pro_{false};
    std::unordered_map<int32_t, Button3DS> button_mapping_;

    // Track pressed physical keys separately by source so digital & axis events never cancel each other
    std::set<int32_t> pressed_digital_keys_;
    std::set<int32_t> pressed_hat_keys_;
    std::set<int32_t> pressed_trigger_keys_;
    std::set<int32_t> pressed_host_keys_;

    // Keys observed from GameControllerKit in the current session (prevents duplicate host KeyEvent input)
    std::set<int32_t> kit_seen_keys_;

    int32_t last_pressed_key_code_{0};
    uint64_t last_pressed_key_seq_{0};

    std::atomic<int64_t> last_input_timestamp_ms_{0};
};

} // namespace AzaharOhos
