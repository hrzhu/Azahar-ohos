// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <array>
#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#include <ohaudio/native_audiorenderer.h>
#include <ohaudio/native_audiostream_base.h>
#include <ohaudio/native_audiostreambuilder.h>

#include "audio_core/audio_types.h"
#include "audio_core/sink.h"

namespace AudioCore {

/**
 * HarmonyOS NEXT NDK OHAudio low-latency stereo PCM16 output sink (API 20 compatible).
 *
 * Key design guarantees:
 * 1. Uses non-deprecated API 20 OHAudio builder callbacks (WriteData, Interrupt,
 *    OutputDeviceChange, Error).
 * 2. Requests AUDIOSTREAM_USAGE_GAME + AUDIOSTREAM_LATENCY_MODE_FAST first and gracefully
 *    falls back to AUDIOSTREAM_LATENCY_MODE_NORMAL when fast mode is rejected by the device.
 * 3. Performs zero-allocation Q32.32 linear resampling from 3DS native 32728 Hz to the
 *    OHAudio hardware rate (48000 / 44100 / 32000 Hz) with soft fade-in ramps on start,
 *    resume, and route changes to prevent clicks/pops.
 * 4. Real-time callback never blocks on control_mutex_, preventing AB-BA deadlocks with
 *    OH_AudioRenderer_Pause / Stop / Release / interrupt callbacks.
 */
class OHAudioSink final : public Sink {
public:
    explicit OHAudioSink(std::string_view target_device_name);
    ~OHAudioSink() override;

    OHAudioSink(const OHAudioSink&) = delete;
    OHAudioSink& operator=(const OHAudioSink&) = delete;

    unsigned int GetNativeSampleRate() const override {
        return native_sample_rate;
    }

    void SetCallback(std::function<void(s16*, std::size_t)> cb) override;

    // Runtime instance controls
    void PauseStream();
    void ResumeStream();
    void ApplyMuteState(bool muted);

    // Global runtime controls synchronized across sink recreations (reset / backend switch)
    static void SetGlobalMuted(bool muted);
    static bool IsGlobalMuted();
    static void SetGlobalPaused(bool paused);
    static bool IsGlobalPaused();

private:
    static constexpr int32_t kMaxChunkOutFrames = 2048;
    static constexpr std::size_t kResampleScratchFrames = 4096;
    static constexpr int32_t kFadeInFrames = 512; // ~10.6ms @ 48 kHz

    bool TryCreateRenderer(OH_AudioStream_LatencyMode requested_latency, int32_t requested_rate);
    void StartStreamLocked(bool allow_reacquire_focus = false);
    void PauseStreamLocked();
    void StopStreamLocked();
    void ResetResamplerForFadeIn() noexcept;
    void ControlThreadMain();

    class CallbackGuard;

    enum class InterruptCmd : uint8_t {
        None = 0,
        Pause = 1,
        Stop = 2,
        Resume = 3,
    };

    void EnqueueInterruptCmd(InterruptCmd cmd) noexcept;
    void EnqueueDeviceUnavailableCheck() noexcept;

    OH_AudioData_Callback_Result HandleWriteData(void* audio_data, int32_t audio_data_size) noexcept;
    void HandleInterrupt(OH_AudioInterrupt_ForceType force_type,
                         OH_AudioInterrupt_Hint hint) noexcept;
    void HandleOutputDeviceChange(OH_AudioStream_DeviceChangeReason reason) noexcept;
    void HandleError(OH_AudioStream_Result error) noexcept;

    static OH_AudioData_Callback_Result OnWriteDataCallback(OH_AudioRenderer* renderer,
                                                            void* user_data, void* audio_data,
                                                            int32_t audio_data_size);
    static void OnInterruptCallback(OH_AudioRenderer* renderer, void* user_data,
                                    OH_AudioInterrupt_ForceType type, OH_AudioInterrupt_Hint hint);
    static void OnOutputDeviceChangeCallback(OH_AudioRenderer* renderer, void* user_data,
                                             OH_AudioStream_DeviceChangeReason reason);
    static void OnErrorCallback(OH_AudioRenderer* renderer, void* user_data,
                                OH_AudioStream_Result error);

    // Guards OH_AudioRenderer lifecycle/state calls (Start/Pause/Stop/Flush/Release/SetVolume).
    // Never acquired on the real-time OnWriteData thread.
    std::mutex control_mutex_;
    OH_AudioRenderer* renderer_{nullptr};
    int32_t device_sample_rate_{48000};
    OH_AudioStream_LatencyMode active_latency_mode_{AUDIOSTREAM_LATENCY_MODE_NORMAL};

    // Guards cb_ assignment/teardown; OnWriteData uses std::try_to_lock so it never blocks.
    std::mutex cb_mutex_;
    std::function<void(s16*, std::size_t)> cb_;

    std::atomic<bool> stopping_{false};
    std::atomic<int32_t> active_callbacks_{0};
    std::mutex cb_drain_mutex_;
    std::condition_variable cb_drain_cv_;
    std::atomic<bool> app_paused_{false};
    std::atomic<bool> interrupted_paused_{false};
    std::atomic<bool> focus_lost_{false};
    std::atomic<bool> user_muted_{false};
    std::atomic<bool> system_muted_{false};
    std::atomic<bool> ducked_{false};
    std::atomic<bool> reset_resampler_requested_{true};

    // Dedicated control worker so interrupt/device callbacks never drop events on try_to_lock
    // and never risk AB-BA deadlocks by calling OH_AudioRenderer_* inside system callbacks.
    std::mutex cmd_mutex_;
    std::condition_variable cmd_cv_;
    InterruptCmd pending_interrupt_cmd_{InterruptCmd::None};
    bool pending_device_check_{false};
    bool cmd_stop_{false};
    std::thread control_thread_;

    // Owned exclusively by the real-time OnWriteData callback thread
    uint64_t step_q32_{1ULL << 32};
    uint64_t phase_q32_{0};
    std::array<s16, 2> hist_l_{0, 0};
    std::array<s16, 2> hist_r_{0, 0};
    int32_t fade_in_pos_{0};
    std::array<s16, kResampleScratchFrames * 2> src_scratch_{};
};

std::unique_ptr<Sink> CreateOHAudioSink(std::string_view device_id);
std::vector<std::string> ListOHAudioSinkDevices();

} // namespace AudioCore
