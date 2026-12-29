#include "smtc_controller.h"

#include <roapi.h>
#include <shcore.h>
#include <systemmediatransportcontrolsinterop.h>
#include <windows.foundation.h>
#include <windows.media.h>
#include <windows.storage.h>
#include <windows.storage.streams.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/wrappers/corewrappers.h>

#include <algorithm>
#include <cctype>
#include <utility>

namespace {

using ABI::Windows::Foundation::ITypedEventHandler;
using ABI::Windows::Foundation::IUriRuntimeClass;
using ABI::Windows::Foundation::IUriRuntimeClassFactory;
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
using ABI::Windows::Storage::FileAccessMode_Read;
using ABI::Windows::Storage::Streams::IRandomAccessStream;
using ABI::Windows::Storage::Streams::IRandomAccessStreamReference;
using ABI::Windows::Storage::Streams::IRandomAccessStreamReferenceStatics;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;

constexpr int64_t kTicksPerMillisecond = 10000;
constexpr int64_t kSeekStepMs = 10000;
constexpr size_t kMaxArtworkSourceLength = 2048;
constexpr uint64_t kMaxLocalArtworkBytes = 16ULL * 1024ULL * 1024ULL;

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

std::string TrimAscii(const std::string& input) {
  const auto first = input.find_first_not_of(" \t\r\n");
  if (first == std::string::npos) return {};
  const auto last = input.find_last_not_of(" \t\r\n");
  return input.substr(first, last - first + 1);
}

bool HasControlChars(const std::string& s) {
  for (unsigned char c : s) {
    if (c < 0x20 || c == 0x7F) return true;
  }
  return false;
}

bool StartsWithCaseInsensitive(const std::string& s, const char* prefix) {
  const size_t n = std::strlen(prefix);
  if (s.size() < n) return false;
  for (size_t i = 0; i < n; ++i) {
    if (std::tolower(static_cast<unsigned char>(s[i])) !=
        std::tolower(static_cast<unsigned char>(prefix[i]))) {
      return false;
    }
  }
  return true;
}

bool IsSafeHttpArtworkUrl(const std::string& url) {
  if (url.size() > kMaxArtworkSourceLength || HasControlChars(url)) {
    return false;
  }
  size_t scheme_end = url.find("://");
  if (scheme_end == std::string::npos) return false;
  const size_t authority_start = scheme_end + 3;
  const size_t authority_end = url.find_first_of("/?#", authority_start);
  const std::string authority =
      url.substr(authority_start, authority_end == std::string::npos
                                      ? std::string::npos
                                      : authority_end - authority_start);
  if (authority.empty() || authority.find('@') != std::string::npos) {
    return false;
  }

  std::string host = authority;
  if (!host.empty() && host.front() == '[') {
    const size_t close = host.find(']');
    if (close == std::string::npos) return false;
    host = host.substr(1, close - 1);
  } else {
    const size_t colon = host.rfind(':');
    if (colon != std::string::npos) {
      host = host.substr(0, colon);
    }
  }
  std::transform(host.begin(), host.end(), host.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  if (host.empty() || host == "0.0.0.0" || host == "::" ||
      host == "metadata.google.internal" || host == "metadata.goog" ||
      host.rfind("169.254.", 0) == 0 || host.rfind("fe80", 0) == 0 ||
      host.find("::ffff:169.254.") != std::string::npos) {
    return false;
  }
  return true;
}

int HexNibble(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

std::string DecodeFileUriToLocalPath(const std::string& uri) {
  std::string body = uri.substr(7);  // strip "file://"
  if (StartsWithCaseInsensitive(body, "localhost/")) {
    body = body.substr(9);
  }
  // Windows file:///C:/... -> C:/...
  if (body.size() >= 3 && body[0] == '/' &&
      std::isalpha(static_cast<unsigned char>(body[1])) && body[2] == ':') {
    body = body.substr(1);
  }
  std::string decoded;
  decoded.reserve(body.size());
  for (size_t i = 0; i < body.size(); ++i) {
    if (body[i] == '%' && i + 2 < body.size()) {
      int hi = HexNibble(body[i + 1]);
      int lo = HexNibble(body[i + 2]);
      if (hi >= 0 && lo >= 0) {
        decoded.push_back(static_cast<char>((hi << 4) | lo));
        i += 2;
        continue;
      }
    }
    decoded.push_back(body[i] == '/' ? '\\' : body[i]);
  }
  return decoded;
}

ComPtr<IRandomAccessStreamReference> CreateThumbnailReference(
    const std::string& raw_artwork) {
  const std::string trimmed = TrimAscii(raw_artwork);
  if (trimmed.empty() || trimmed.size() > kMaxArtworkSourceLength ||
      HasControlChars(trimmed)) {
    return nullptr;
  }

  ComPtr<IRandomAccessStreamReferenceStatics> stream_ref_statics;
  HStringReference stream_ref_class(
      RuntimeClass_Windows_Storage_Streams_RandomAccessStreamReference);
  if (FAILED(::RoGetActivationFactory(stream_ref_class.Get(),
                                      IID_PPV_ARGS(&stream_ref_statics))) ||
      !stream_ref_statics) {
    return nullptr;
  }

  if (StartsWithCaseInsensitive(trimmed, "http://") ||
      StartsWithCaseInsensitive(trimmed, "https://")) {
    if (!IsSafeHttpArtworkUrl(trimmed)) {
      return nullptr;
    }
    const std::wstring wide_url = Utf8ToWide(trimmed);
    if (wide_url.empty()) return nullptr;

    ComPtr<IUriRuntimeClassFactory> uri_factory;
    HStringReference uri_class(RuntimeClass_Windows_Foundation_Uri);
    if (FAILED(::RoGetActivationFactory(uri_class.Get(),
                                        IID_PPV_ARGS(&uri_factory))) ||
        !uri_factory) {
      return nullptr;
    }
    ComPtr<IUriRuntimeClass> winrt_uri;
    HStringReference url_ref(wide_url.c_str(),
                             static_cast<UINT32>(wide_url.size()));
    if (FAILED(uri_factory->CreateUri(url_ref.Get(), &winrt_uri)) ||
        !winrt_uri) {
      return nullptr;
    }
    ComPtr<IRandomAccessStreamReference> thumb_ref;
    if (SUCCEEDED(stream_ref_statics->CreateFromUri(winrt_uri.Get(),
                                                    &thumb_ref))) {
      return thumb_ref;
    }
    return nullptr;
  }

  std::string local_path = trimmed;
  if (StartsWithCaseInsensitive(trimmed, "file://")) {
    local_path = DecodeFileUriToLocalPath(trimmed);
  }
  if (local_path.empty() || HasControlChars(local_path)) {
    return nullptr;
  }

  const std::wstring wide_path = Utf8ToWide(local_path);
  if (wide_path.empty()) return nullptr;

  WIN32_FILE_ATTRIBUTE_DATA attr{};
  if (!::GetFileAttributesExW(wide_path.c_str(), GetFileExInfoStandard,
                              &attr)) {
    return nullptr;
  }
  if ((attr.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return nullptr;
  }
  const uint64_t file_size =
      (static_cast<uint64_t>(attr.nFileSizeHigh) << 32) | attr.nFileSizeLow;
  if (file_size == 0 || file_size > kMaxLocalArtworkBytes) {
    return nullptr;
  }

  ComPtr<IRandomAccessStream> file_stream;
  if (FAILED(::CreateRandomAccessStreamOnFile(
          wide_path.c_str(), static_cast<DWORD>(FileAccessMode_Read),
          IID_PPV_ARGS(&file_stream))) ||
      !file_stream) {
    return nullptr;
  }
  ComPtr<IRandomAccessStreamReference> thumb_ref;
  if (SUCCEEDED(stream_ref_statics->CreateFromStream(file_stream.Get(),
                                                     &thumb_ref))) {
    return thumb_ref;
  }
  return nullptr;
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
  cached_title_ = params.title.empty() ? "Fira Player" : params.title;
  cached_subtitle_ = params.subtitle;
  cached_artwork_path_ = TrimAscii(params.artwork_path);

  impl_->smtc->put_IsEnabled(TRUE);
  impl_->smtc->put_IsPlayEnabled(TRUE);
  impl_->smtc->put_IsPauseEnabled(TRUE);
  impl_->smtc->put_IsStopEnabled(TRUE);
  impl_->smtc->put_IsFastForwardEnabled(TRUE);
  impl_->smtc->put_IsRewindEnabled(TRUE);
  impl_->smtc->put_IsNextEnabled(params.can_skip_next ? TRUE : FALSE);
  impl_->smtc->put_IsPreviousEnabled(params.can_skip_prev ? TRUE : FALSE);

  PushMetadata(cached_title_, cached_subtitle_, cached_artwork_path_,
               /*update_thumbnail=*/true);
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
  bool metadata_changed = false;
  bool thumbnail_changed = false;
  if (params.title.has_value()) {
    const std::string next_title =
        params.title->empty() ? "Fira Player" : *params.title;
    if (next_title != cached_title_) {
      cached_title_ = next_title;
      metadata_changed = true;
    }
  }
  if (params.subtitle.has_value() && *params.subtitle != cached_subtitle_) {
    cached_subtitle_ = *params.subtitle;
    metadata_changed = true;
  }
  if (params.artwork_path.has_value()) {
    const std::string next_artwork = TrimAscii(*params.artwork_path);
    if (next_artwork != cached_artwork_path_) {
      cached_artwork_path_ = next_artwork;
      metadata_changed = true;
      thumbnail_changed = true;
    }
  }
  if (metadata_changed) {
    PushMetadata(cached_title_, cached_subtitle_, cached_artwork_path_,
                 thumbnail_changed);
  }
  PushPlaybackState(params.is_playing, params.position_ms, params.speed,
                    params.can_skip_next, params.can_skip_prev);
  PushTimeline(params.position_ms, cached_duration_ms_);
  return true;
}

bool SmtcController::StopSession() {
  cached_duration_ms_ = 0;
  cached_title_ = "Fira Player";
  cached_subtitle_.clear();
  cached_artwork_path_.clear();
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
                                  const std::string& subtitle,
                                  const std::string& artwork_path,
                                  bool update_thumbnail) {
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
  if (update_thumbnail) {
    if (artwork_path.empty()) {
      updater->put_Thumbnail(nullptr);
    } else {
      ComPtr<IRandomAccessStreamReference> thumb =
          CreateThumbnailReference(artwork_path);
      updater->put_Thumbnail(thumb.Get());
    }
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
