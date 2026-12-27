// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "input/ohos_input.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

#include "audio_core/input.h"
#include "audio_core/input_details.h"
#include "common/param_package.h"
#include "common/settings.h"
#include "core/frontend/input.h"

namespace AzaharOhos {

namespace {

constexpr float kAnalogActiveEpsilon = 1e-4f;

class OhosButtonDevice final : public Input::ButtonDevice {
public:
    explicit OhosButtonDevice(Button3DS button) : button_{button} {}

    bool GetStatus() const override {
        return OhosInputHub::GetInstance().GetButtonState(button_);
    }

private:
    Button3DS button_;
};

class OhosButtonFactory final : public Input::Factory<Input::ButtonDevice> {
public:
    std::unique_ptr<Input::ButtonDevice> Create(const Common::ParamPackage& params) override {
        const int button_id = params.Get("button", -1);
        if (!IsValidButton3DS(button_id)) {
            return std::make_unique<Input::ButtonDevice>();
        }
        return std::make_unique<OhosButtonDevice>(static_cast<Button3DS>(button_id));
    }
};

class OhosAnalogDevice final : public Input::AnalogDevice {
public:
    explicit OhosAnalogDevice(Analog3DS analog) : analog_{analog} {}

    std::tuple<float, float> GetStatus() const override {
        return OhosInputHub::GetInstance().GetAnalogState(analog_);
    }

private:
    Analog3DS analog_;
};

class OhosAnalogFactory final : public Input::Factory<Input::AnalogDevice> {
public:
    std::unique_ptr<Input::AnalogDevice> Create(const Common::ParamPackage& params) override {
        const int analog_id = params.Get("analog", -1);
        if (!IsValidAnalog3DS(analog_id)) {
            return std::make_unique<Input::AnalogDevice>();
        }
        return std::make_unique<OhosAnalogDevice>(static_cast<Analog3DS>(analog_id));
    }
};

class OhosTouchDevice final : public Input::TouchDevice {
public:
    OhosTouchDevice()
        : seen_press_count_{OhosInputHub::GetInstance().GetTouchPressCount()},
          seen_reset_gen_{OhosInputHub::GetInstance().GetTouchResetGen()} {}

    std::tuple<float, float, bool> GetStatus() const override {
        return OhosInputHub::GetInstance().PollTouchForDevice(seen_press_count_, seen_reset_gen_);
    }

private:
    mutable uint64_t seen_press_count_{0};
    mutable uint64_t seen_reset_gen_{0};
};

class OhosTouchFactory final : public Input::Factory<Input::TouchDevice> {
public:
    std::unique_ptr<Input::TouchDevice> Create(const Common::ParamPackage& /*params*/) override {
        return std::make_unique<OhosTouchDevice>();
    }
};

std::string MakeButtonParam(Button3DS btn) {
    Common::ParamPackage pkg{
        {"engine", "ohos"},
        {"button", std::to_string(static_cast<int32_t>(btn))},
    };
    return pkg.Serialize();
}

std::string MakeAnalogParam(Analog3DS analog) {
    Common::ParamPackage pkg{
        {"engine", "ohos"},
        {"analog", std::to_string(static_cast<int32_t>(analog))},
    };
    return pkg.Serialize();
}

std::string MakeTouchParam() {
    Common::ParamPackage pkg{
        {"engine", "ohos"},
    };
    return pkg.Serialize();
}

} // namespace

OhosInputHub& OhosInputHub::GetInstance() {
    static OhosInputHub instance;
    return instance;
}

void OhosInputHub::ClampUnitCircle(float& x, float& y) noexcept {
    if (!std::isfinite(x)) {
        x = 0.0f;
    }
    if (!std::isfinite(y)) {
        y = 0.0f;
    }
    x = std::clamp(x, -1.0f, 1.0f);
    y = std::clamp(y, -1.0f, 1.0f);
    const float mag_sq = x * x + y * y;
    if (mag_sq > 1.0f) {
        const float inv_mag = 1.0f / std::sqrt(mag_sq);
        x *= inv_mag;
        y *= inv_mag;
    }
}

void OhosInputHub::SetVirtualButton(Button3DS button, bool pressed) noexcept {
    const int32_t idx = static_cast<int32_t>(button);
    if (!IsValidButton3DS(idx)) {
        return;
    }
    const uint32_t bit = 1u << static_cast<uint32_t>(idx);
    if (pressed) {
        virtual_buttons_.fetch_or(bit, std::memory_order_relaxed);
    } else {
        virtual_buttons_.fetch_and(~bit, std::memory_order_relaxed);
    }
}

void OhosInputHub::SetVirtualAnalog(Analog3DS analog, float x, float y) noexcept {
    ClampUnitCircle(x, y);
    if (analog == Analog3DS::CirclePad) {
        virtual_cpad_x_.store(x, std::memory_order_relaxed);
        virtual_cpad_y_.store(y, std::memory_order_relaxed);
    } else if (analog == Analog3DS::CStick) {
        virtual_cstick_x_.store(x, std::memory_order_relaxed);
        virtual_cstick_y_.store(y, std::memory_order_relaxed);
    }
}

void OhosInputHub::SetMicBlowing(bool active) noexcept {
    mic_blowing_.store(active, std::memory_order_relaxed);
}

bool OhosInputHub::IsMicBlowing() const noexcept {
    return mic_blowing_.load(std::memory_order_relaxed);
}

void OhosInputHub::ResetVirtualInputs() noexcept {
    virtual_buttons_.store(0, std::memory_order_relaxed);
    virtual_cpad_x_.store(0.0f, std::memory_order_relaxed);
    virtual_cpad_y_.store(0.0f, std::memory_order_relaxed);
    virtual_cstick_x_.store(0.0f, std::memory_order_relaxed);
    virtual_cstick_y_.store(0.0f, std::memory_order_relaxed);
    mic_blowing_.store(false, std::memory_order_relaxed);
}

void OhosInputHub::SetGamepadButton(Button3DS button, bool pressed) noexcept {
    const int32_t idx = static_cast<int32_t>(button);
    if (!IsValidButton3DS(idx)) {
        return;
    }
    const uint32_t bit = 1u << static_cast<uint32_t>(idx);
    if (pressed) {
        gamepad_buttons_.fetch_or(bit, std::memory_order_relaxed);
    } else {
        gamepad_buttons_.fetch_and(~bit, std::memory_order_relaxed);
    }
}

void OhosInputHub::SetGamepadButtonMask(uint32_t mask) noexcept {
    constexpr uint32_t kValidMask = (1u << static_cast<uint32_t>(Button3DS::Count)) - 1u;
    gamepad_buttons_.store(mask & kValidMask, std::memory_order_relaxed);
}

void OhosInputHub::SetGamepadAnalog(Analog3DS analog, float x, float y) noexcept {
    ClampUnitCircle(x, y);
    if (analog == Analog3DS::CirclePad) {
        gamepad_cpad_x_.store(x, std::memory_order_relaxed);
        gamepad_cpad_y_.store(y, std::memory_order_relaxed);
    } else if (analog == Analog3DS::CStick) {
        gamepad_cstick_x_.store(x, std::memory_order_relaxed);
        gamepad_cstick_y_.store(y, std::memory_order_relaxed);
    }
}

void OhosInputHub::ResetGamepadInputs() noexcept {
    gamepad_buttons_.store(0, std::memory_order_relaxed);
    gamepad_cpad_x_.store(0.0f, std::memory_order_relaxed);
    gamepad_cpad_y_.store(0.0f, std::memory_order_relaxed);
    gamepad_cstick_x_.store(0.0f, std::memory_order_relaxed);
    gamepad_cstick_y_.store(0.0f, std::memory_order_relaxed);
}

void OhosInputHub::SetTouchNormalized(float nx, float ny, bool is_new_press) noexcept {
    if (!std::isfinite(nx) || !std::isfinite(ny)) {
        return;
    }
    // Clamp strictly below 1.0 so static_cast<u16>(coord * 320/240) never hits 320 or 240
    const float clamped_x = std::clamp(nx, 0.0f, 0.9999f);
    const float clamped_y = std::clamp(ny, 0.0f, 0.9999f);

    touch_x_.store(clamped_x, std::memory_order_relaxed);
    touch_y_.store(clamped_y, std::memory_order_relaxed);
    last_press_x_.store(clamped_x, std::memory_order_relaxed);
    last_press_y_.store(clamped_y, std::memory_order_relaxed);

    const bool was_pressed = touch_pressed_.exchange(true, std::memory_order_acq_rel);
    if (is_new_press || !was_pressed) {
        touch_press_count_.fetch_add(1, std::memory_order_release);
    }
}

void OhosInputHub::ReleaseTouch() noexcept {
    if (touch_pressed_.exchange(false, std::memory_order_seq_cst)) {
        last_press_x_.store(touch_x_.load(std::memory_order_relaxed), std::memory_order_relaxed);
        last_press_y_.store(touch_y_.load(std::memory_order_relaxed), std::memory_order_relaxed);
    }
    touch_x_.store(0.0f, std::memory_order_relaxed);
    touch_y_.store(0.0f, std::memory_order_relaxed);
}

bool OhosInputHub::IsTouchActive() const noexcept {
    return touch_pressed_.load(std::memory_order_acquire);
}

uint64_t OhosInputHub::GetTouchPressCount() const noexcept {
    return touch_press_count_.load(std::memory_order_acquire);
}

uint64_t OhosInputHub::GetTouchResetGen() const noexcept {
    return touch_reset_gen_.load(std::memory_order_acquire);
}

std::tuple<float, float, bool>
OhosInputHub::PollTouchForDevice(uint64_t& seen_press_count,
                                 uint64_t& seen_reset_gen) const noexcept {
    // Read pressed BEFORE touch_reset_gen_ (paired with seq_cst increment before ReleaseTouch in
    // ResetAllInputs) so any pressed==false caused by ResetAllInputs always observes the new gen.
    const bool pressed = touch_pressed_.load(std::memory_order_seq_cst);
    const uint64_t cur_gen = touch_reset_gen_.load(std::memory_order_seq_cst);
    const uint64_t cur_count = touch_press_count_.load(std::memory_order_acquire);
    if (seen_reset_gen != cur_gen) {
        // Discard any unconsumed pre-reset tap so pause/resume never emits a ghost touch
        seen_reset_gen = cur_gen;
        seen_press_count = cur_count;
        if (!pressed) {
            return std::make_tuple(0.0f, 0.0f, false);
        }
        return std::make_tuple(touch_x_.load(std::memory_order_relaxed),
                               touch_y_.load(std::memory_order_relaxed), true);
    }
    if (!pressed && seen_press_count != cur_count) {
        // Ensure sub-frame quick taps are still observed by the 3DS HID poller
        seen_press_count = cur_count;
        return std::make_tuple(last_press_x_.load(std::memory_order_relaxed),
                               last_press_y_.load(std::memory_order_relaxed), true);
    }
    seen_press_count = cur_count;
    if (!pressed) {
        return std::make_tuple(0.0f, 0.0f, false);
    }
    return std::make_tuple(touch_x_.load(std::memory_order_relaxed),
                           touch_y_.load(std::memory_order_relaxed), true);
}

bool OhosInputHub::GetButtonState(Button3DS button) const noexcept {
    const int32_t idx = static_cast<int32_t>(button);
    if (!IsValidButton3DS(idx)) {
        return false;
    }
    const uint32_t combined = virtual_buttons_.load(std::memory_order_relaxed) |
                              gamepad_buttons_.load(std::memory_order_relaxed);
    return (combined & (1u << static_cast<uint32_t>(idx))) != 0u;
}

std::tuple<float, float> OhosInputHub::GetAnalogState(Analog3DS analog) const noexcept {
    float vx = 0.0f;
    float vy = 0.0f;
    float gx = 0.0f;
    float gy = 0.0f;

    if (analog == Analog3DS::CirclePad) {
        vx = virtual_cpad_x_.load(std::memory_order_relaxed);
        vy = virtual_cpad_y_.load(std::memory_order_relaxed);
        gx = gamepad_cpad_x_.load(std::memory_order_relaxed);
        gy = gamepad_cpad_y_.load(std::memory_order_relaxed);
    } else {
        vx = virtual_cstick_x_.load(std::memory_order_relaxed);
        vy = virtual_cstick_y_.load(std::memory_order_relaxed);
        gx = gamepad_cstick_x_.load(std::memory_order_relaxed);
        gy = gamepad_cstick_y_.load(std::memory_order_relaxed);
    }

    const float v_mag_sq = vx * vx + vy * vy;
    const float g_mag_sq = gx * gx + gy * gy;
    const bool v_active = v_mag_sq > (kAnalogActiveEpsilon * kAnalogActiveEpsilon);
    const bool g_active = g_mag_sq > (kAnalogActiveEpsilon * kAnalogActiveEpsilon);

    if (g_active && !v_active) {
        return std::make_tuple(gx, gy);
    }
    if (v_active && !g_active) {
        return std::make_tuple(vx, vy);
    }
    if (g_active && v_active) {
        return (g_mag_sq >= v_mag_sq) ? std::make_tuple(gx, gy) : std::make_tuple(vx, vy);
    }
    return std::make_tuple(0.0f, 0.0f);
}

void OhosInputHub::ResetAllInputs() noexcept {
    ResetVirtualInputs();
    ResetGamepadInputs();
    // Bump generation BEFORE ReleaseTouch() so PollTouchForDevice never observes
    // pressed==false with an old generation and emits a stale last_press ghost tap.
    touch_reset_gen_.fetch_add(1, std::memory_order_seq_cst);
    ReleaseTouch();
}

void OhosInputHub::RegisterInputFactories() {
    Input::RegisterFactory<Input::ButtonDevice>("ohos", std::make_shared<OhosButtonFactory>());
    Input::RegisterFactory<Input::AnalogDevice>("ohos", std::make_shared<OhosAnalogFactory>());
    Input::RegisterFactory<Input::TouchDevice>("ohos", std::make_shared<OhosTouchFactory>());
}

void OhosInputHub::UnregisterInputFactories() {
    Input::UnregisterFactory<Input::ButtonDevice>("ohos");
    Input::UnregisterFactory<Input::AnalogDevice>("ohos");
    Input::UnregisterFactory<Input::TouchDevice>("ohos");
}

void OhosInputHub::ApplyInputProfile() {
    using namespace Settings::NativeButton;
    auto& profile = Settings::values.current_input_profile;
    profile.buttons.fill("");
    profile.buttons[A] = MakeButtonParam(Button3DS::A);
    profile.buttons[B] = MakeButtonParam(Button3DS::B);
    profile.buttons[X] = MakeButtonParam(Button3DS::X);
    profile.buttons[Y] = MakeButtonParam(Button3DS::Y);
    profile.buttons[Up] = MakeButtonParam(Button3DS::Up);
    profile.buttons[Down] = MakeButtonParam(Button3DS::Down);
    profile.buttons[Left] = MakeButtonParam(Button3DS::Left);
    profile.buttons[Right] = MakeButtonParam(Button3DS::Right);
    profile.buttons[L] = MakeButtonParam(Button3DS::L);
    profile.buttons[R] = MakeButtonParam(Button3DS::R);
    profile.buttons[ZL] = MakeButtonParam(Button3DS::ZL);
    profile.buttons[ZR] = MakeButtonParam(Button3DS::ZR);
    profile.buttons[Start] = MakeButtonParam(Button3DS::Start);
    profile.buttons[Select] = MakeButtonParam(Button3DS::Select);
    profile.buttons[Home] = MakeButtonParam(Button3DS::Home);

    profile.analogs[Settings::NativeAnalog::CirclePad] = MakeAnalogParam(Analog3DS::CirclePad);
    profile.analogs[Settings::NativeAnalog::CStick] = MakeAnalogParam(Analog3DS::CStick);
    profile.touch_device = MakeTouchParam();
    profile.motion_device =
        "engine:motion_emu,update_period:100,sensitivity:0.01,tilt_clamp:90.0";
}

} // namespace AzaharOhos

// ============================================================================
// Offline Virtual Microphone Blow Source (Zero MICROPHONE permission required)
// ============================================================================
namespace AudioCore {

namespace {

class OHOSBlowInput final : public Input {
public:
    OHOSBlowInput() = default;
    ~OHOSBlowInput() override = default;

    void StartSampling(const InputParameters& params) override {
        parameters = params;
        is_sampling_ = true;
    }

    void StopSampling() override {
        is_sampling_ = false;
    }

    bool IsSampling() override {
        return is_sampling_;
    }

    void AdjustSampleRate(u32 sample_rate) override {
        parameters.sample_rate = sample_rate;
    }

    Samples Read() override {
        constexpr std::size_t kSampleCount = 16;
        const bool is_8bit = (parameters.sample_size == 8);
        const bool is_signed = (parameters.sign == Signedness::Signed);
        const bool blowing = AzaharOhos::OhosInputHub::GetInstance().IsMicBlowing();

        if (is_8bit) {
            Samples out(kSampleCount);
            if (!blowing) {
                const u8 silence = is_signed ? 0x00u : 0x80u;
                std::fill(out.begin(), out.end(), silence);
                return out;
            }
            for (std::size_t i = 0; i < kSampleCount; ++i) {
                // High-energy broadband wind/breath noise so 3DS games trigger blow detection
                const int8_t s = static_cast<int8_t>((NextRand() % 220u) - 110);
                out[i] = is_signed ? static_cast<u8>(s) : static_cast<u8>(static_cast<int>(s) + 128);
            }
            return out;
        }

        // 16-bit little-endian PCM
        Samples out(kSampleCount * 2);
        if (!blowing) {
            const u16 silence = is_signed ? 0x0000u : 0x8000u;
            for (std::size_t i = 0; i < kSampleCount; ++i) {
                out[i * 2 + 0] = static_cast<u8>(silence & 0xFFu);
                out[i * 2 + 1] = static_cast<u8>((silence >> 8) & 0xFFu);
            }
            return out;
        }

        for (std::size_t i = 0; i < kSampleCount; ++i) {
            const int16_t s = static_cast<int16_t>(static_cast<int32_t>(NextRand() % 56000u) - 28000);
            const u16 encoded =
                is_signed ? static_cast<u16>(s) : static_cast<u16>(static_cast<int32_t>(s) + 32768);
            out[i * 2 + 0] = static_cast<u8>(encoded & 0xFFu);
            out[i * 2 + 1] = static_cast<u8>((encoded >> 8) & 0xFFu);
        }
        return out;
    }

private:
    uint32_t NextRand() noexcept {
        uint32_t x = rng_state_;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        rng_state_ = x;
        return x;
    }

    bool is_sampling_{false};
    uint32_t rng_state_{0xA5A4A35Du};
};

} // namespace

std::unique_ptr<Input> CreateOHOSBlowInput(Core::System& /*system*/,
                                           std::string_view /*device_id*/) {
    return std::make_unique<OHOSBlowInput>();
}

std::vector<std::string> ListOHOSBlowInputDevices() {
    return {"OHOS Virtual Blow"};
}

} // namespace AudioCore
