// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <atomic>
#include <cstdint>
#include <tuple>

namespace AzaharOhos {

/// Canonical 3DS button identifiers exposed to ArkTS / N-API
enum class Button3DS : int32_t {
    A = 0,
    B = 1,
    X = 2,
    Y = 3,
    Up = 4,
    Down = 5,
    Left = 6,
    Right = 7,
    L = 8,
    R = 9,
    ZL = 10,
    ZR = 11,
    Start = 12,
    Select = 13,
    Home = 14,
    Count = 15,
};

/// Canonical 3DS analog stick identifiers exposed to ArkTS / N-API
enum class Analog3DS : int32_t {
    CirclePad = 0,
    CStick = 1,
};

constexpr bool IsValidButton3DS(int32_t raw) noexcept {
    return raw >= 0 && raw < static_cast<int32_t>(Button3DS::Count);
}

constexpr bool IsValidAnalog3DS(int32_t raw) noexcept {
    return raw == static_cast<int32_t>(Analog3DS::CirclePad) ||
           raw == static_cast<int32_t>(Analog3DS::CStick);
}

/**
 * Lock-free input state hub shared between UI thread (virtual pad / touch / blow),
 * Game Controller Kit callback threads (physical gamepad), and Azahar emulation thread.
 *
 * All emulation-thread reads are completely lock-free atomic loads.
 */
class OhosInputHub {
public:
    static OhosInputHub& GetInstance();

    // ---- Virtual inputs (UI thread) ----
    void SetVirtualButton(Button3DS button, bool pressed) noexcept;
    void SetVirtualAnalog(Analog3DS analog, float x, float y) noexcept;
    void SetMicBlowing(bool active) noexcept;
    bool IsMicBlowing() const noexcept;
    void ResetVirtualInputs() noexcept;

    // ---- Physical gamepad inputs (Game Controller Kit callback threads) ----
    void SetGamepadButton(Button3DS button, bool pressed) noexcept;
    void SetGamepadButtonMask(uint32_t mask) noexcept;
    void SetGamepadAnalog(Analog3DS analog, float x, float y) noexcept;
    void ResetGamepadInputs() noexcept;

    // ---- Bottom-screen normalized touch (UI thread -> emulation thread) ----
    void SetTouchNormalized(float nx, float ny, bool is_new_press) noexcept;
    void ReleaseTouch() noexcept;
    bool IsTouchActive() const noexcept;
    std::tuple<float, float, bool> PollTouchForDevice(uint64_t& seen_press_count,
                                                      uint64_t& seen_reset_gen) const noexcept;
    uint64_t GetTouchPressCount() const noexcept;
    uint64_t GetTouchResetGen() const noexcept;

    // ---- Combined lock-free readers (emulation thread) ----
    bool GetButtonState(Button3DS button) const noexcept;
    std::tuple<float, float> GetAnalogState(Analog3DS analog) const noexcept;

    /// Clears all virtual, physical gamepad, touch, and simulated mic blow inputs
    /// (called on pause, app background, and emulation stop to prevent stuck inputs).
    void ResetAllInputs() noexcept;

    /// Registers/unregisters the "ohos" ButtonDevice, AnalogDevice, and TouchDevice factories
    /// with Azahar's Input registry.
    static void RegisterInputFactories();
    static void UnregisterInputFactories();

    /// Binds all 3DS buttons, Circle Pad, C-Stick, and touch screen in Settings::values to "ohos".
    static void ApplyInputProfile();

private:
    OhosInputHub() = default;
    ~OhosInputHub() = default;
    OhosInputHub(const OhosInputHub&) = delete;
    OhosInputHub& operator=(const OhosInputHub&) = delete;

    static void ClampUnitCircle(float& x, float& y) noexcept;

    std::atomic<uint32_t> virtual_buttons_{0};
    std::atomic<uint32_t> gamepad_buttons_{0};

    std::atomic<float> virtual_cpad_x_{0.0f};
    std::atomic<float> virtual_cpad_y_{0.0f};
    std::atomic<float> virtual_cstick_x_{0.0f};
    std::atomic<float> virtual_cstick_y_{0.0f};

    std::atomic<float> gamepad_cpad_x_{0.0f};
    std::atomic<float> gamepad_cpad_y_{0.0f};
    std::atomic<float> gamepad_cstick_x_{0.0f};
    std::atomic<float> gamepad_cstick_y_{0.0f};

    std::atomic<bool> mic_blowing_{false};

    // Touch state: seq-lock free via atomic fields + press_count for sub-frame tap preservation
    std::atomic<bool> touch_pressed_{false};
    std::atomic<float> touch_x_{0.0f};
    std::atomic<float> touch_y_{0.0f};
    std::atomic<uint64_t> touch_press_count_{0};
    std::atomic<uint64_t> touch_reset_gen_{0};
    std::atomic<float> last_press_x_{0.0f};
    std::atomic<float> last_press_y_{0.0f};
};

} // namespace AzaharOhos
