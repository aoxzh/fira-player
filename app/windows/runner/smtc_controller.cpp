#include "smtc_controller.h"

#include <roapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <windows.foundation.h>
#include <windows.media.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/wrappers/corewrappers.h>

#include <algorithm>
#include <utility>

namespace {

using ABI::Windows::Foundation::ITypedEventHandler;
using ABI::Windows::Foundation::TimeSpan;
using ABI::Windows::Media::IPlaybackPositionChangeRequestedEventArgs;
using ABI::Windows::Media::ISystemMediaTransportControls;
using ABI::Windows::Media::ISystemMediaTransportControls2;
using ABI::Windows::Media::ISystemMediaTransportControlsButtonPressedEventArgs;
using ABI::Windows::Media::ISystemMediaTransportControlsDisplayUpdater;
using ABI::Windows::Media::ISystemMediaTransportControlsTimelineProperties;
using ABI::Windows::Media::IVideoDisplayProperties;
using ABI::Windows::Media::MediaPlaybackStatus;
using ABI::Windows::Media::MediaPlaybackType;
using ABI::Windows::Media::PlaybackPositionChangeRequestedEventArgs;
using ABI::Windows::Media::SystemMediaTransportControls;
using ABI::Windows::Media::SystemMediaTransportControlsButton;
using ABI::Windows::Media::SystemMediaTransportControlsButtonPressedEventArgs;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;

constexpr int64_t kTicksPerMillisecond = 10000;
constexpr int64_t kSeekStepMs = 10000;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring wide(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                        wide.data(), len);
  return wide;
}

}  // namespace

struct SmtcController::Impl {
  ComPtr<ISystemMediaTransportControls> smtc;
  ComPtr<ISystemMediaTransportControls2> smtc2;
  EventRegistrationToken button_pressed_token{};
  EventRegistrationToken position_change_token{};
  bool has_button_token = false;
  bool has_position_token = false;
};

SmtcController::SmtcController(HWND hwnd, UINT notify_message)
    : hwnd_(hwnd),
      notify_message_(notify_message),
      shared_state_(std::make_shared<SharedCallbackState>()),
      impl_(std::make_unique<Impl>()) {
  shared_state_->hwnd = hwnd;
  shared_state_->notify_message = notify_message;
}

SmtcController::~SmtcController() {
  Shutdown();
}

bool SmtcController::Initialize() {
  if (initialized_) return true;
  if (hwnd_ == nullptr || !::IsWindow(hwnd_)) return false;

  HRESULT ro_hr = ::RoInitialize(RO_INIT_SINGLETHREADED);
  if (SUCCEEDED(ro_hr)) {
    ro_initialized_ = true;
  } else if (ro_hr != RPC_E_CHANGED_MODE) {
    return false;
  }

  ComPtr<ISystemMediaTransportControlsInterop> interop;
  HStringReference class_id(
      RuntimeClass_Windows_Media_SystemMediaTransportControls);
  HRESULT hr = ::RoGetActivationFactory(class_id.Get(), IID_PPV_ARGS(&interop));
  if (FAILED(hr) || !interop) {
    Shutdown();
    return false;
  }

  hr = interop->GetForWindow(hwnd_, IID_PPV_ARGS(&impl_->smtc));
  if (FAILED(hr) || !impl_->smtc) {
    Shutdown();
    return false;
  }

  // Optional Windows 10+ ISystemMediaTransportControls2 for timeline & playback rate.
  impl_->smtc.As(&impl_->smtc2);

  // Register ButtonPressed handler (dispatched on WinRT MTA thread -> posted to UI HWND).
  auto state_for_buttons = shared_state_;
  auto button_handler = Callback<ITypedEventHandler<
      SystemMediaTransportControls*,
      SystemMediaTransportControlsButtonPressedEventArgs*>>(
      [state = std::move(state_for_buttons)](
          ISystemMediaTransportControls*,
          ISystemMediaTransportControlsButtonPressedEventArgs* args) -> HRESULT {
        if (!args || !state || !state->alive.load(std::memory_order_acquire)) {
          return S_OK;
        }
        SystemMediaTransportControlsButton button{};
        if (FAILED(args->get_Button(&button))) {
          return S_OK;
        }

        ActionEvent ev;
        switch (button) {
          case ABI::Windows::Media::SystemMediaTransportControlsButton_Play:
            ev.type = "play";
            break;
          case ABI::Windows::Media::SystemMediaTransportControlsButton_Pause:
            ev.type = "pause";
            break;
          case ABI::Windows::Media::SystemMediaTransportControlsButton_Next:
            ev.type = "next";
            break;
          case ABI::Windows::Media::SystemMediaTransportControlsButton_Previous:
            ev.type = "previous";
            break;
          case ABI::Windows::Media::SystemMediaTransportControlsButton_Stop:
            ev.type = "stop";
            break;
          case ABI::Windows::Media::SystemMediaTransportControlsButton_FastForward:
            ev.type = "seekRelative";
            ev.offset_ms = kSeekStepMs;
            break;
          case ABI::Windows::Media::SystemMediaTransportControlsButton_Rewind:
            ev.type = "seekRelative";
            ev.offset_ms = -kSeekStepMs;
            break;
          default:
            return S_OK;
        }

        HWND target_hwnd = nullptr;
        UINT target_msg = 0;
        {
          std::lock_guard<std::mutex> lock(state->mutex);
          if (!state->alive.load(std::memory_order_acquire)) {
            return S_OK;
          }
          state->pending_events.push_back(std::move(ev));
          target_hwnd = state->hwnd;
          target_msg = state->notify_message;
        }
        if (target_hwnd != nullptr && target_msg != 0) {
          ::PostMessageW(target_hwnd, target_msg, 0, 0);
        }
        return S_OK;
      });

  if (button_handler) {
    hr = impl_->smtc->add_ButtonPressed(button_handler.Get(),
                                        &impl_->button_pressed_token);
    if (SUCCEEDED(hr)) {
      impl_->has_button_token = true;
    }
  }

  // Register timeline scrub handler if ISystemMediaTransportControls2 is present.
  if (impl_->smtc2) {
    auto state_for_seek = shared_state_;
    auto seek_handler = Callback<ITypedEventHandler<
        SystemMediaTransportControls*,
        PlaybackPositionChangeRequestedEventArgs*>>(
        [state = std::move(state_for_seek)](
            ISystemMediaTransportControls*,
            IPlaybackPositionChangeRequestedEventArgs* args) -> HRESULT {
          if (!args || !state || !state->alive.load(std::memory_order_acquire)) {
            return S_OK;
          }
          TimeSpan requested{};
          if (FAILED(args->get_RequestedPlaybackPosition(&requested))) {
            return S_OK;
          }
          int64_t pos_ms = std::max<int64_t>(0, requested.Duration / kTicksPerMillisecond);
          ActionEvent ev;
          ev.type = "seekTo";
          ev.position_ms = pos_ms;

          HWND target_hwnd = nullptr;
          UINT target_msg = 0;
          {
            std::lock_guard<std::mutex> lock(state->mutex);
            if (!state->alive.load(std::memory_order_acquire)) {
              return S_OK;
            }
            state->pending_events.push_back(std::move(ev));
            target_hwnd = state->hwnd;
            target_msg = state->notify_message;
          }
          if (target_hwnd != nullptr && target_msg != 0) {
            ::PostMessageW(target_hwnd, target_msg, 0, 0);
          }
          return S_OK;
        });

    if (seek_handler) {
      hr = impl_->smtc2->add_PlaybackPositionChangeRequested(
          seek_handler.Get(), &impl_->position_change_token);
      if (SUCCEEDED(hr)) {
        impl_->has_position_token = true;
      }
    }
  }

  // Keep SMTC disabled until a media session explicitly starts.
  impl_->smtc->put_IsEnabled(FALSE);
  initialized_ = true;
  return true;
}

bool SmtcController::StartSession(const SessionParams& params) {
  if (!initialized_ && !Initialize()) {
    return false;
  }
  if (!impl_->smtc) return false;

  cached_duration_ms_ = std::max<int64_t>(0, params.duration_ms);
  impl_->smtc->put_IsEnabled(TRUE);
  impl_->smtc->put_IsPlayEnabled(TRUE);
  impl_->smtc->put_IsPauseEnabled(TRUE);
  impl_->smtc->put_IsStopEnabled(TRUE);
  impl_->smtc->put_IsFastForwardEnabled(TRUE);
  impl_->smtc->put_IsRewindEnabled(TRUE);
  impl_->smtc->put_IsNextEnabled(params.can_skip_next ? TRUE : FALSE);
  impl_->smtc->put_IsPreviousEnabled(params.can_skip_prev ? TRUE : FALSE);

  PushMetadata(params.title.empty() ? "Fira Player" : params.title,
               params.subtitle);
  PushPlaybackState(params.is_playing, params.position_ms, params.speed,
                    params.can_skip_next, params.can_skip_prev);
  PushTimeline(params.position_ms, cached_duration_ms_);
  return true;
}

bool SmtcController::UpdatePlaybackState(const PlaybackStateParams& params) {
  if (!initialized_ && !Initialize()) {
    return false;
  }
  if (!impl_->smtc) return false;

  if (params.duration_ms.has_value()) {
    cached_duration_ms_ = std::max<int64_t>(0, *params.duration_ms);
  }
  if (params.title.has_value() || params.subtitle.has_value()) {
    PushMetadata(params.title.value_or("Fira Player"),
                 params.subtitle.value_or(""));
  }
  PushPlaybackState(params.is_playing, params.position_ms, params.speed,
                    params.can_skip_next, params.can_skip_prev);
  PushTimeline(params.position_ms, cached_duration_ms_);
  return true;
}

bool SmtcController::StopSession() {
  cached_duration_ms_ = 0;
  if (!initialized_ || !impl_->smtc) return true;

  impl_->smtc->put_PlaybackStatus(
      ABI::Windows::Media::MediaPlaybackStatus_Stopped);
  ComPtr<ISystemMediaTransportControlsDisplayUpdater> updater;
  if (SUCCEEDED(impl_->smtc->get_DisplayUpdater(&updater)) && updater) {
    updater->ClearAll();
    updater->Update();
  }
  impl_->smtc->put_IsEnabled(FALSE);
  return true;
}

void SmtcController::Shutdown() {
  if (shared_state_) {
    shared_state_->alive.store(false, std::memory_order_release);
    std::lock_guard<std::mutex> lock(shared_state_->mutex);
    shared_state_->hwnd = nullptr;
    shared_state_->pending_events.clear();
  }

  if (impl_) {
    if (impl_->smtc) {
      if (impl_->has_button_token) {
        impl_->smtc->remove_ButtonPressed(impl_->button_pressed_token);
        impl_->has_button_token = false;
      }
      if (impl_->smtc2 && impl_->has_position_token) {
        impl_->smtc2->remove_PlaybackPositionChangeRequested(
            impl_->position_change_token);
        impl_->has_position_token = false;
      }
      impl_->smtc->put_IsEnabled(FALSE);
    }
    impl_->smtc2.Reset();
    impl_->smtc.Reset();
  }

  initialized_ = false;
  if (ro_initialized_) {
    ::RoUninitialize();
    ro_initialized_ = false;
  }
}

std::vector<SmtcController::ActionEvent> SmtcController::DrainPendingEvents() {
  std::vector<ActionEvent> events;
  if (!shared_state_) return events;
  std::lock_guard<std::mutex> lock(shared_state_->mutex);
  events.swap(shared_state_->pending_events);
  return events;
}

void SmtcController::PushMetadata(const std::string& title,
                                  const std::string& subtitle) {
  if (!impl_->smtc) return;
  ComPtr<ISystemMediaTransportControlsDisplayUpdater> updater;
  if (FAILED(impl_->smtc->get_DisplayUpdater(&updater)) || !updater) {
    return;
  }

  updater->put_Type(ABI::Windows::Media::MediaPlaybackType_Video);
  ComPtr<IVideoDisplayProperties> video_props;
  if (SUCCEEDED(updater->get_VideoProperties(&video_props)) && video_props) {
    std::wstring wide_title = Utf8ToWide(title);
    std::wstring wide_subtitle = Utf8ToWide(subtitle);
    HStringReference title_ref(wide_title.c_str(),
                               static_cast<UINT32>(wide_title.size()));
    HStringReference subtitle_ref(wide_subtitle.c_str(),
                                  static_cast<UINT32>(wide_subtitle.size()));
    video_props->put_Title(title_ref.Get());
    video_props->put_Subtitle(subtitle_ref.Get());
  }
  updater->Update();
}

void SmtcController::PushPlaybackState(bool is_playing,
                                       int64_t position_ms,
                                       double speed,
                                       bool can_skip_next,
                                       bool can_skip_prev) {
  if (!impl_->smtc) return;
  (void)position_ms;
  impl_->smtc->put_IsEnabled(TRUE);
  impl_->smtc->put_IsPlayEnabled(TRUE);
  impl_->smtc->put_IsPauseEnabled(TRUE);
  impl_->smtc->put_IsStopEnabled(TRUE);
  impl_->smtc->put_IsNextEnabled(can_skip_next ? TRUE : FALSE);
  impl_->smtc->put_IsPreviousEnabled(can_skip_prev ? TRUE : FALSE);
  impl_->smtc->put_PlaybackStatus(
      is_playing ? ABI::Windows::Media::MediaPlaybackStatus_Playing
                 : ABI::Windows::Media::MediaPlaybackStatus_Paused);

  if (impl_->smtc2 && speed > 0.0 && speed <= 16.0) {
    impl_->smtc2->put_PlaybackRate(speed);
  }
}

void SmtcController::PushTimeline(int64_t position_ms, int64_t duration_ms) {
  if (!impl_->smtc2 || duration_ms <= 0) return;

  ComPtr<IInspectable> inspectable;
  HStringReference class_id(
      RuntimeClass_Windows_Media_SystemMediaTransportControlsTimelineProperties);
  if (FAILED(::RoActivateInstance(class_id.Get(), &inspectable)) || !inspectable) {
    return;
  }
  ComPtr<ISystemMediaTransportControlsTimelineProperties> timeline;
  if (FAILED(inspectable.As(&timeline)) || !timeline) {
    return;
  }

  int64_t clamped_pos = std::clamp<int64_t>(position_ms, 0, duration_ms);
  TimeSpan zero_ts{0};
  TimeSpan end_ts{duration_ms * kTicksPerMillisecond};
  TimeSpan pos_ts{clamped_pos * kTicksPerMillisecond};

  timeline->put_StartTime(zero_ts);
  timeline->put_MinSeekTime(zero_ts);
  timeline->put_EndTime(end_ts);
  timeline->put_MaxSeekTime(end_ts);
  timeline->put_Position(pos_ts);

  impl_->smtc2->UpdateTimelineProperties(timeline.Get());
}
