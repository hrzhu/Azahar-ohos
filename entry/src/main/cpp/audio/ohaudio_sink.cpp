// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "audio/ohaudio_sink.h"

#include <algorithm>
#include <cstring>

#include <hilog/log.h>
#include <multimedia/native_audio_channel_layout.h>

#include "common/scope_exit.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD001
#define LOG_TAG "AzaharAudio"

namespace AudioCore {

namespace {

std::atomic<bool> g_global_muted{false};
std::atomic<bool> g_global_paused{false};

std::mutex g_active_sink_mutex;
OHAudioSink* g_active_sink{nullptr};

const char* LatencyModeName(OH_AudioStream_LatencyMode mode) {
    return mode == AUDIOSTREAM_LATENCY_MODE_FAST ? "FAST" : "NORMAL";
}

} // namespace

class OHAudioSink::CallbackGuard {
public:
    explicit CallbackGuard(OHAudioSink& owner) noexcept : owner_(owner) {
        owner_.active_callbacks_.fetch_add(1, std::memory_order_seq_cst);
        active_ = !owner_.stopping_.load(std::memory_order_seq_cst);
    }

    ~CallbackGuard() {
        if (owner_.active_callbacks_.fetch_sub(1, std::memory_order_acq_rel) == 1) {
            std::scoped_lock lock(owner_.cb_drain_mutex_);
            owner_.cb_drain_cv_.notify_all();
        }
    }

    CallbackGuard(const CallbackGuard&) = delete;
    CallbackGuard& operator=(const CallbackGuard&) = delete;

    bool IsActive() const noexcept {
        return active_;
    }

private:
    OHAudioSink& owner_;
    bool active_{false};
};

OHAudioSink::OHAudioSink(std::string_view /*target_device_name*/) {
    // Prefer low-latency FAST path at 48 kHz (standard mobile fast-mixer rate), then fallback
    // gracefully across sample rates and NORMAL latency mode so unsupported devices never crash.
    constexpr std::array<int32_t, 3> kCandidateRates = {48000, 44100, 32000};
    bool created = false;
    for (const int32_t rate : kCandidateRates) {
        if (TryCreateRenderer(AUDIOSTREAM_LATENCY_MODE_FAST, rate)) {
            created = true;
            break;
        }
    }
    if (!created) {
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "FAST latency audio renderer unavailable, falling back to NORMAL mode");
        for (const int32_t rate : kCandidateRates) {
            if (TryCreateRenderer(AUDIOSTREAM_LATENCY_MODE_NORMAL, rate)) {
                created = true;
                break;
            }
        }
    }

    if (created && renderer_) {
        control_thread_ = std::thread(&OHAudioSink::ControlThreadMain, this);
    }

    // Publish sink and synchronize initial mute/pause state atomically under g_active_sink_mutex
    // -> control_mutex_ lock order so concurrent SetGlobalMuted/SetGlobalPaused never get lost.
    {
        std::scoped_lock reg_lock(g_active_sink_mutex);
        g_active_sink = this;
        const bool initial_muted = g_global_muted.load(std::memory_order_acquire);
        const bool initial_paused = g_global_paused.load(std::memory_order_acquire);
        user_muted_.store(initial_muted, std::memory_order_release);
        app_paused_.store(initial_paused, std::memory_order_release);

        if (!created || !renderer_) {
            OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                         "Failed to create OHAudioRenderer; running with silent fallback");
            return;
        }

        std::scoped_lock lock(control_mutex_);
        (void)OH_AudioRenderer_SetVolume(renderer_, initial_muted ? 0.0f : 1.0f);
        if (!initial_paused) {
            StartStreamLocked();
        }
    }
}

OHAudioSink::~OHAudioSink() {
    stopping_.store(true, std::memory_order_seq_cst);

    {
        std::scoped_lock reg_lock(g_active_sink_mutex);
        if (g_active_sink == this) {
            g_active_sink = nullptr;
        }
    }

    {
        std::scoped_lock cmd_lock(cmd_mutex_);
        cmd_stop_ = true;
    }
    cmd_cv_.notify_all();
    if (control_thread_.joinable()) {
        control_thread_.join();
    }

    {
        std::scoped_lock cb_lock(cb_mutex_);
        cb_ = nullptr;
    }

    OH_AudioRenderer* to_release = nullptr;
    {
        std::scoped_lock lock(control_mutex_);
        to_release = renderer_;
        renderer_ = nullptr;
    }

    if (to_release) {
        OH_AudioStream_State cur_state = AUDIOSTREAM_STATE_INVALID;
        if (OH_AudioRenderer_GetCurrentState(to_release, &cur_state) == AUDIOSTREAM_SUCCESS) {
            if (cur_state == AUDIOSTREAM_STATE_RUNNING || cur_state == AUDIOSTREAM_STATE_PAUSED) {
                (void)OH_AudioRenderer_Stop(to_release);
            }
        }
        (void)OH_AudioRenderer_Release(to_release);
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, "OHAudioRenderer released cleanly");
    }

    // Drain any in-flight OHAudio system callbacks before destroying member state.
    {
        std::unique_lock<std::mutex> dlock(cb_drain_mutex_);
        cb_drain_cv_.wait(dlock, [this] {
            return active_callbacks_.load(std::memory_order_acquire) == 0;
        });
    }
}

bool OHAudioSink::TryCreateRenderer(OH_AudioStream_LatencyMode requested_latency,
                                    int32_t requested_rate) {
    OH_AudioStreamBuilder* builder = nullptr;
    OH_AudioStream_Result res = OH_AudioStreamBuilder_Create(&builder, AUDIOSTREAM_TYPE_RENDERER);
    if (res != AUDIOSTREAM_SUCCESS || !builder) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "OH_AudioStreamBuilder_Create failed: %{public}d", static_cast<int>(res));
        return false;
    }
    SCOPE_EXIT({ (void)OH_AudioStreamBuilder_Destroy(builder); });

    if (OH_AudioStreamBuilder_SetSamplingRate(builder, requested_rate) != AUDIOSTREAM_SUCCESS) {
        return false;
    }
    if (OH_AudioStreamBuilder_SetChannelCount(builder, 2) != AUDIOSTREAM_SUCCESS) {
        return false;
    }
    (void)OH_AudioStreamBuilder_SetChannelLayout(builder, CH_LAYOUT_STEREO);
    if (OH_AudioStreamBuilder_SetSampleFormat(builder, AUDIOSTREAM_SAMPLE_S16LE) !=
        AUDIOSTREAM_SUCCESS) {
        return false;
    }
    if (OH_AudioStreamBuilder_SetEncodingType(builder, AUDIOSTREAM_ENCODING_TYPE_RAW) !=
        AUDIOSTREAM_SUCCESS) {
        return false;
    }
    (void)OH_AudioStreamBuilder_SetRendererInfo(builder, AUDIOSTREAM_USAGE_GAME);
    (void)OH_AudioStreamBuilder_SetLatencyMode(builder, requested_latency);
    (void)OH_AudioStreamBuilder_SetRendererInterruptMode(builder, AUDIOSTREAM_INTERRUPT_MODE_SHARE);

    // For normal-latency streams, request a compact 20ms callback period to avoid excessive lag.
    // For fast-latency streams, let the HAL pick its native hardware fast burst size (5ms/10ms).
    if (requested_latency == AUDIOSTREAM_LATENCY_MODE_NORMAL) {
        (void)OH_AudioStreamBuilder_SetFrameSizeInCallback(builder, requested_rate / 50);
    }

    // API 20 non-deprecated separate renderer callbacks
    if (OH_AudioStreamBuilder_SetRendererWriteDataCallback(
            builder, &OHAudioSink::OnWriteDataCallback, this) != AUDIOSTREAM_SUCCESS) {
        return false;
    }
    (void)OH_AudioStreamBuilder_SetRendererInterruptCallback(
        builder, &OHAudioSink::OnInterruptCallback, this);
    (void)OH_AudioStreamBuilder_SetRendererOutputDeviceChangeCallback(
        builder, &OHAudioSink::OnOutputDeviceChangeCallback, this);
    (void)OH_AudioStreamBuilder_SetRendererErrorCallback(builder, &OHAudioSink::OnErrorCallback,
                                                         this);

    OH_AudioRenderer* created_renderer = nullptr;
    res = OH_AudioStreamBuilder_GenerateRenderer(builder, &created_renderer);
    if (res != AUDIOSTREAM_SUCCESS || !created_renderer) {
        OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                     "GenerateRenderer(latency=%{public}s, rate=%{public}d) returned %{public}d",
                     LatencyModeName(requested_latency), requested_rate, static_cast<int>(res));
        return false;
    }

    int32_t actual_rate = requested_rate;
    if (OH_AudioRenderer_GetSamplingRate(created_renderer, &actual_rate) != AUDIOSTREAM_SUCCESS ||
        actual_rate <= 0) {
        actual_rate = requested_rate;
    }

    OH_AudioStream_LatencyMode actual_latency = requested_latency;
    (void)OH_AudioRenderer_GetLatencyMode(created_renderer, &actual_latency);

    OH_AudioStream_FastStatus fast_status = AUDIOSTREAM_FASTSTATUS_NORMAL;
    (void)OH_AudioRenderer_GetFastStatus(created_renderer, &fast_status);

    int32_t cb_frames = 0;
    (void)OH_AudioRenderer_GetFrameSizeInCallback(created_renderer, &cb_frames);

    renderer_ = created_renderer;
    device_sample_rate_ = actual_rate;
    active_latency_mode_ = actual_latency;
    step_q32_ = (static_cast<uint64_t>(native_sample_rate) << 32) /
                static_cast<uint64_t>(std::max<int32_t>(1, actual_rate));
    ResetResamplerForFadeIn();

    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "OHAudioRenderer ready: srcRate=%{public}d dstRate=%{public}d "
                 "latency=%{public}s fastStatus=%{public}d cbFrames=%{public}d",
                 native_sample_rate, device_sample_rate_, LatencyModeName(active_latency_mode_),
                 static_cast<int>(fast_status), cb_frames);
    return true;
}

void OHAudioSink::SetCallback(std::function<void(s16*, std::size_t)> cb) {
    std::scoped_lock lock(cb_mutex_);
    cb_ = std::move(cb);
}

void OHAudioSink::ResetResamplerForFadeIn() noexcept {
    reset_resampler_requested_.store(true, std::memory_order_release);
}

void OHAudioSink::StartStreamLocked(bool allow_reacquire_focus) {
    if (!renderer_ || stopping_.load(std::memory_order_acquire)) {
        return;
    }
    if (app_paused_.load(std::memory_order_acquire) ||
        interrupted_paused_.load(std::memory_order_acquire)) {
        return;
    }
    const bool was_focus_lost = focus_lost_.load(std::memory_order_acquire);
    if (was_focus_lost && !allow_reacquire_focus) {
        return;
    }
    OH_AudioStream_State state = AUDIOSTREAM_STATE_INVALID;
    if (OH_AudioRenderer_GetCurrentState(renderer_, &state) != AUDIOSTREAM_SUCCESS) {
        return;
    }
    if (state == AUDIOSTREAM_STATE_RUNNING) {
        if (was_focus_lost) {
            focus_lost_.store(false, std::memory_order_release);
        }
        return;
    }
    if (state == AUDIOSTREAM_STATE_PAUSED || state == AUDIOSTREAM_STATE_PREPARED ||
        state == AUDIOSTREAM_STATE_STOPPED) {
        if (state == AUDIOSTREAM_STATE_PAUSED) {
            (void)OH_AudioRenderer_Flush(renderer_);
        }
        ResetResamplerForFadeIn();
        const OH_AudioStream_Result res = OH_AudioRenderer_Start(renderer_);
        if (res != AUDIOSTREAM_SUCCESS) {
            OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                         "OH_AudioRenderer_Start failed (state=%{public}d, err=%{public}d)",
                         static_cast<int>(state), static_cast<int>(res));
        } else if (was_focus_lost) {
            // Only clear focus_lost_ once the system audio policy actually accepted Start().
            focus_lost_.store(false, std::memory_order_release);
        }
    }
}

void OHAudioSink::PauseStreamLocked() {
    if (!renderer_ || stopping_.load(std::memory_order_acquire)) {
        return;
    }
    OH_AudioStream_State state = AUDIOSTREAM_STATE_INVALID;
    if (OH_AudioRenderer_GetCurrentState(renderer_, &state) != AUDIOSTREAM_SUCCESS) {
        return;
    }
    if (state == AUDIOSTREAM_STATE_RUNNING) {
        (void)OH_AudioRenderer_Pause(renderer_);
        (void)OH_AudioRenderer_Flush(renderer_);
    }
    ResetResamplerForFadeIn();
}

void OHAudioSink::StopStreamLocked() {
    if (!renderer_ || stopping_.load(std::memory_order_acquire)) {
        return;
    }
    OH_AudioStream_State state = AUDIOSTREAM_STATE_INVALID;
    if (OH_AudioRenderer_GetCurrentState(renderer_, &state) != AUDIOSTREAM_SUCCESS) {
        return;
    }
    if (state == AUDIOSTREAM_STATE_RUNNING || state == AUDIOSTREAM_STATE_PAUSED) {
        (void)OH_AudioRenderer_Stop(renderer_);
    }
    ResetResamplerForFadeIn();
}

void OHAudioSink::EnqueueInterruptCmd(InterruptCmd cmd) noexcept {
    {
        std::scoped_lock lock(cmd_mutex_);
        if (cmd_stop_) {
            return;
        }
        pending_interrupt_cmd_ = cmd;
    }
    cmd_cv_.notify_one();
}

void OHAudioSink::EnqueueDeviceUnavailableCheck() noexcept {
    {
        std::scoped_lock lock(cmd_mutex_);
        if (cmd_stop_) {
            return;
        }
        pending_device_check_ = true;
    }
    cmd_cv_.notify_one();
}

void OHAudioSink::ControlThreadMain() {
    while (true) {
        InterruptCmd cmd = InterruptCmd::None;
        bool check_device = false;
        {
            std::unique_lock<std::mutex> lock(cmd_mutex_);
            cmd_cv_.wait(lock, [this] {
                return cmd_stop_ || pending_interrupt_cmd_ != InterruptCmd::None ||
                       pending_device_check_;
            });
            if (cmd_stop_ || stopping_.load(std::memory_order_acquire)) {
                break;
            }
            cmd = pending_interrupt_cmd_;
            pending_interrupt_cmd_ = InterruptCmd::None;
            check_device = pending_device_check_;
            pending_device_check_ = false;
        }

        std::scoped_lock lock(control_mutex_);
        if (!renderer_ || stopping_.load(std::memory_order_acquire)) {
            break;
        }

        switch (cmd) {
        case InterruptCmd::Pause:
            if (interrupted_paused_.load(std::memory_order_acquire)) {
                PauseStreamLocked();
            }
            break;
        case InterruptCmd::Stop:
            if (focus_lost_.load(std::memory_order_acquire)) {
                StopStreamLocked();
            }
            break;
        case InterruptCmd::Resume:
            StartStreamLocked();
            break;
        case InterruptCmd::None:
        default:
            break;
        }

        if (check_device && !app_paused_.load(std::memory_order_acquire) &&
            !interrupted_paused_.load(std::memory_order_acquire) &&
            !focus_lost_.load(std::memory_order_acquire)) {
            OH_AudioStream_State state = AUDIOSTREAM_STATE_INVALID;
            if (OH_AudioRenderer_GetCurrentState(renderer_, &state) == AUDIOSTREAM_SUCCESS &&
                state == AUDIOSTREAM_STATE_PAUSED) {
                StartStreamLocked();
            }
        }
    }
}

void OHAudioSink::PauseStream() {
    app_paused_.store(true, std::memory_order_release);
    std::scoped_lock lock(control_mutex_);
    PauseStreamLocked();
}

void OHAudioSink::ResumeStream() {
    app_paused_.store(false, std::memory_order_release);
    // In HarmonyOS OHAudio, HINT_STOP never emits a subsequent HINT_RESUME; explicit foreground /
    // user resume attempts OH_AudioRenderer_Start() to re-acquire focus, clearing focus_lost_
    // only if Start() succeeds (still respecting any ongoing transient HINT_PAUSE).
    std::scoped_lock lock(control_mutex_);
    StartStreamLocked(/*allow_reacquire_focus=*/true);
}

void OHAudioSink::ApplyMuteState(bool muted) {
    user_muted_.store(muted, std::memory_order_release);
    if (!muted) {
        ResetResamplerForFadeIn();
    }
    std::scoped_lock lock(control_mutex_);
    if (renderer_ && !stopping_.load(std::memory_order_acquire)) {
        (void)OH_AudioRenderer_SetVolume(renderer_, muted ? 0.0f : 1.0f);
    }
}

void OHAudioSink::SetGlobalMuted(bool muted) {
    g_global_muted.store(muted, std::memory_order_release);
    std::scoped_lock reg_lock(g_active_sink_mutex);
    if (g_active_sink) {
        g_active_sink->ApplyMuteState(muted);
    }
}

bool OHAudioSink::IsGlobalMuted() {
    return g_global_muted.load(std::memory_order_acquire);
}

void OHAudioSink::SetGlobalPaused(bool paused) {
    g_global_paused.store(paused, std::memory_order_release);
    std::scoped_lock reg_lock(g_active_sink_mutex);
    if (g_active_sink) {
        if (paused) {
            g_active_sink->PauseStream();
        } else {
            g_active_sink->ResumeStream();
        }
    }
}

bool OHAudioSink::IsGlobalPaused() {
    return g_global_paused.load(std::memory_order_acquire);
}

OH_AudioData_Callback_Result OHAudioSink::HandleWriteData(void* audio_data,
                                                          int32_t audio_data_size) noexcept {
    if (!audio_data || audio_data_size <= 0) {
        return AUDIO_DATA_CALLBACK_RESULT_INVALID;
    }

    if (reset_resampler_requested_.exchange(false, std::memory_order_acq_rel)) {
        phase_q32_ = 0;
        hist_l_ = {0, 0};
        hist_r_ = {0, 0};
        fade_in_pos_ = 0;
    }

    // Never block or drain FIFO when paused, interrupted, focus-lost, or tearing down
    if (stopping_.load(std::memory_order_acquire) || app_paused_.load(std::memory_order_acquire) ||
        interrupted_paused_.load(std::memory_order_acquire) ||
        focus_lost_.load(std::memory_order_acquire)) {
        std::memset(audio_data, 0, static_cast<std::size_t>(audio_data_size));
        return AUDIO_DATA_CALLBACK_RESULT_VALID;
    }

    std::unique_lock<std::mutex> cb_lock(cb_mutex_, std::try_to_lock);
    if (!cb_lock.owns_lock() || !cb_) {
        std::memset(audio_data, 0, static_cast<std::size_t>(audio_data_size));
        return AUDIO_DATA_CALLBACK_RESULT_VALID;
    }

    constexpr int32_t kBytesPerStereoFrame = static_cast<int32_t>(2 * sizeof(s16));
    const int32_t total_out_frames = audio_data_size / kBytesPerStereoFrame;
    const int32_t trailing_bytes = audio_data_size - total_out_frames * kBytesPerStereoFrame;
    if (trailing_bytes > 0) {
        std::memset(static_cast<uint8_t*>(audio_data) + total_out_frames * kBytesPerStereoFrame, 0,
                    static_cast<std::size_t>(trailing_bytes));
    }

    const bool muted = user_muted_.load(std::memory_order_relaxed) ||
                       system_muted_.load(std::memory_order_relaxed);
    const bool ducked = ducked_.load(std::memory_order_relaxed);

    auto* out_samples = static_cast<s16*>(audio_data);
    int32_t frames_remaining = total_out_frames;

    const uint64_t safe_step = std::max<uint64_t>(1ULL, step_q32_);
    const uint64_t max_phase_budget = static_cast<uint64_t>(kResampleScratchFrames) << 32;

    while (frames_remaining > 0) {
        const uint64_t remaining_budget =
            (phase_q32_ < max_phase_budget) ? (max_phase_budget - phase_q32_) : 0ULL;
        const int32_t max_out_for_scratch = static_cast<int32_t>(std::clamp<uint64_t>(
            remaining_budget / safe_step, 1ULL, static_cast<uint64_t>(kMaxChunkOutFrames)));
        const int32_t chunk_out = std::min(frames_remaining, max_out_for_scratch);
        const uint64_t end_phase =
            phase_q32_ + static_cast<uint64_t>(chunk_out) * safe_step;
        const std::size_t in_needed =
            std::min<std::size_t>(static_cast<std::size_t>(end_phase >> 32), kResampleScratchFrames);

        if (in_needed > 0) {
            cb_(src_scratch_.data(), in_needed);
        }

        if (muted) {
            // Keep FIFO drained in real-time while muted so unmuting has zero stale backlog,
            // but emit pure silence to OHAudio.
            std::memset(out_samples, 0, static_cast<std::size_t>(chunk_out) * kBytesPerStereoFrame);
            phase_q32_ = end_phase & 0xFFFF'FFFFULL;
            hist_l_ = {0, 0};
            hist_r_ = {0, 0};
            fade_in_pos_ = 0;
        } else {
            std::size_t src_idx = 0;
            for (int32_t i = 0; i < chunk_out; ++i) {
                const int32_t alpha = static_cast<int32_t>(phase_q32_ >> 17); // [0..32767]
                int32_t l = hist_l_[0] + (((static_cast<int32_t>(hist_l_[1]) - hist_l_[0]) * alpha) >> 15);
                int32_t r = hist_r_[0] + (((static_cast<int32_t>(hist_r_[1]) - hist_r_[0]) * alpha) >> 15);

                if (ducked) {
                    l >>= 2;
                    r >>= 2;
                }
                if (fade_in_pos_ < kFadeInFrames) {
                    l = (l * fade_in_pos_) / kFadeInFrames;
                    r = (r * fade_in_pos_) / kFadeInFrames;
                    ++fade_in_pos_;
                }

                out_samples[i * 2 + 0] = static_cast<s16>(std::clamp(l, -32768, 32767));
                out_samples[i * 2 + 1] = static_cast<s16>(std::clamp(r, -32768, 32767));

                phase_q32_ += step_q32_;
                while (phase_q32_ >= (1ULL << 32)) {
                    phase_q32_ -= (1ULL << 32);
                    hist_l_[0] = hist_l_[1];
                    hist_r_[0] = hist_r_[1];
                    if (src_idx < in_needed) {
                        hist_l_[1] = src_scratch_[src_idx * 2 + 0];
                        hist_r_[1] = src_scratch_[src_idx * 2 + 1];
                        ++src_idx;
                    }
                }
            }
        }

        out_samples += chunk_out * 2;
        frames_remaining -= chunk_out;
    }

    return AUDIO_DATA_CALLBACK_RESULT_VALID;
}

void OHAudioSink::HandleInterrupt(OH_AudioInterrupt_ForceType force_type,
                                  OH_AudioInterrupt_Hint hint) noexcept {
    if (stopping_.load(std::memory_order_acquire)) {
        return;
    }

    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Audio interrupt event: forceType=%{public}d hint=%{public}d",
                 static_cast<int>(force_type), static_cast<int>(hint));

    switch (hint) {
    case AUDIOSTREAM_INTERRUPT_HINT_PAUSE: {
        interrupted_paused_.store(true, std::memory_order_release);
        ResetResamplerForFadeIn();
        if (force_type == AUDIOSTREAM_INTERRUPT_SHARE) {
            EnqueueInterruptCmd(InterruptCmd::Pause);
        }
        break;
    }
    case AUDIOSTREAM_INTERRUPT_HINT_STOP: {
        focus_lost_.store(true, std::memory_order_release);
        interrupted_paused_.store(false, std::memory_order_release);
        ResetResamplerForFadeIn();
        if (force_type == AUDIOSTREAM_INTERRUPT_SHARE) {
            EnqueueInterruptCmd(InterruptCmd::Stop);
        }
        break;
    }
    case AUDIOSTREAM_INTERRUPT_HINT_RESUME: {
        interrupted_paused_.store(false, std::memory_order_release);
        focus_lost_.store(false, std::memory_order_release);
        ResetResamplerForFadeIn();
        if (!app_paused_.load(std::memory_order_acquire)) {
            EnqueueInterruptCmd(InterruptCmd::Resume);
        }
        break;
    }
    case AUDIOSTREAM_INTERRUPT_HINT_DUCK:
        if (force_type == AUDIOSTREAM_INTERRUPT_SHARE) {
            ducked_.store(true, std::memory_order_release);
        }
        break;
    case AUDIOSTREAM_INTERRUPT_HINT_UNDUCK:
        ducked_.store(false, std::memory_order_release);
        break;
    case AUDIOSTREAM_INTERRUPT_HINT_MUTE:
        system_muted_.store(true, std::memory_order_release);
        break;
    case AUDIOSTREAM_INTERRUPT_HINT_UNMUTE:
        system_muted_.store(false, std::memory_order_release);
        ResetResamplerForFadeIn();
        break;
    case AUDIOSTREAM_INTERRUPT_HINT_NONE:
    default:
        break;
    }
}

void OHAudioSink::HandleOutputDeviceChange(OH_AudioStream_DeviceChangeReason reason) noexcept {
    if (stopping_.load(std::memory_order_acquire)) {
        return;
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                 "Audio output device changed: reason=%{public}d", static_cast<int>(reason));

    // Reset resampler carryover & apply a smooth fade-in ramp across route transitions
    // (e.g., headphone plug/unplug or Bluetooth switch) to eliminate DC jumps and crackles.
    ResetResamplerForFadeIn();

    if (reason == REASON_OLD_DEVICE_UNAVAILABLE) {
        EnqueueDeviceUnavailableCheck();
    }
}

void OHAudioSink::HandleError(OH_AudioStream_Result error) noexcept {
    OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                 "OHAudioRenderer error callback: code=%{public}d", static_cast<int>(error));
    ResetResamplerForFadeIn();
}

OH_AudioData_Callback_Result OHAudioSink::OnWriteDataCallback(OH_AudioRenderer* /*renderer*/,
                                                              void* user_data, void* audio_data,
                                                              int32_t audio_data_size) {
    auto* self = static_cast<OHAudioSink*>(user_data);
    if (!self) {
        if (audio_data && audio_data_size > 0) {
            std::memset(audio_data, 0, static_cast<std::size_t>(audio_data_size));
        }
        return AUDIO_DATA_CALLBACK_RESULT_INVALID;
    }
    CallbackGuard guard(*self);
    if (!guard.IsActive()) {
        if (audio_data && audio_data_size > 0) {
            std::memset(audio_data, 0, static_cast<std::size_t>(audio_data_size));
        }
        return AUDIO_DATA_CALLBACK_RESULT_VALID;
    }
    return self->HandleWriteData(audio_data, audio_data_size);
}

void OHAudioSink::OnInterruptCallback(OH_AudioRenderer* /*renderer*/, void* user_data,
                                      OH_AudioInterrupt_ForceType type,
                                      OH_AudioInterrupt_Hint hint) {
    if (auto* self = static_cast<OHAudioSink*>(user_data)) {
        CallbackGuard guard(*self);
        if (guard.IsActive()) {
            self->HandleInterrupt(type, hint);
        }
    }
}

void OHAudioSink::OnOutputDeviceChangeCallback(OH_AudioRenderer* /*renderer*/, void* user_data,
                                               OH_AudioStream_DeviceChangeReason reason) {
    if (auto* self = static_cast<OHAudioSink*>(user_data)) {
        CallbackGuard guard(*self);
        if (guard.IsActive()) {
            self->HandleOutputDeviceChange(reason);
        }
    }
}

void OHAudioSink::OnErrorCallback(OH_AudioRenderer* /*renderer*/, void* user_data,
                                  OH_AudioStream_Result error) {
    if (auto* self = static_cast<OHAudioSink*>(user_data)) {
        CallbackGuard guard(*self);
        if (guard.IsActive()) {
            self->HandleError(error);
        }
    }
}

std::unique_ptr<Sink> CreateOHAudioSink(std::string_view device_id) {
    return std::make_unique<OHAudioSink>(device_id);
}

std::vector<std::string> ListOHAudioSinkDevices() {
    return {"Auto"};
}

} // namespace AudioCore
