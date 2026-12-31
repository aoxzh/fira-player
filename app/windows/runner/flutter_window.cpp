#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <algorithm>
#include <cstdint>
#include <cwchar>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

namespace {

constexpr UINT kWmAppSmtcEvent = WM_APP + 101;
constexpr UINT kThumbBtnPrev = 4001;
constexpr UINT kThumbBtnPlayPause = 4002;
constexpr UINT kThumbBtnNext = 4003;

std::optional<std::string> GetStringArg(const flutter::EncodableMap& map,
                                        const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (const auto* s = std::get_if<std::string>(&it->second)) {
    return *s;
  }
  return std::nullopt;
}

std::optional<bool> GetBoolArg(const flutter::EncodableMap& map,
                               const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (const auto* b = std::get_if<bool>(&it->second)) {
    return *b;
  }
  return std::nullopt;
}

std::optional<int64_t> GetInt64Arg(const flutter::EncodableMap& map,
                                   const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
    return *v64;
  }
  if (const auto* v32 = std::get_if<int32_t>(&it->second)) {
    return static_cast<int64_t>(*v32);
  }
  return std::nullopt;
}

std::optional<double> GetDoubleArg(const flutter::EncodableMap& map,
                                   const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (const auto* d = std::get_if<double>(&it->second)) {
    return *d;
  }
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*v64);
  }
  if (const auto* v32 = std::get_if<int32_t>(&it->second)) {
    return static_cast<double>(*v32);
  }
  return std::nullopt;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  int len = ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                  static_cast<int>(wide.size()), nullptr, 0,
                                  nullptr, nullptr);
  if (len <= 0) return {};
  std::string utf8(static_cast<size_t>(len), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                        utf8.data(), len, nullptr, nullptr);
  return utf8;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring wide(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                        static_cast<int>(utf8.size()), wide.data(), len);
  return wide;
}

template <size_t N>
void CopyThumbTip(wchar_t (&dest)[N], const std::wstring& src) {
  ::wcsncpy_s(dest, N, src.c_str(), _TRUNCATE);
}

// Synthesizes 16x16 white monochrome transport icons for the Windows Taskbar
// thumbnail toolbar without requiring extra .ico resource assets.
HICON CreateTransportIcon(int kind) {
  constexpr int kSize = 16;
  BITMAPV5HEADER bi = {};
  bi.bV5Size = sizeof(BITMAPV5HEADER);
  bi.bV5Width = kSize;
  bi.bV5Height = -kSize;
  bi.bV5Planes = 1;
  bi.bV5BitCount = 32;
  bi.bV5Compression = BI_BITFIELDS;
  bi.bV5RedMask = 0x00FF0000;
  bi.bV5GreenMask = 0x0000FF00;
  bi.bV5BlueMask = 0x000000FF;
  bi.bV5AlphaMask = 0xFF000000;

  void* bits = nullptr;
  HDC screen_dc = ::GetDC(nullptr);
  HBITMAP color_bmp = ::CreateDIBSection(
      screen_dc, reinterpret_cast<BITMAPINFO*>(&bi), DIB_RGB_COLORS, &bits,
      nullptr, 0);
  ::ReleaseDC(nullptr, screen_dc);
  if (!color_bmp || !bits) {
    if (color_bmp) ::DeleteObject(color_bmp);
    return nullptr;
  }

  auto* px = static_cast<uint32_t*>(bits);
  std::fill(px, px + kSize * kSize, 0x00000000u);
  auto set_px = [&](int x, int y) {
    if (x >= 0 && x < kSize && y >= 0 && y < kSize) {
      px[y * kSize + x] = 0xFFFFFFFFu;
    }
  };
  auto fill_rect = [&](int x0, int y0, int w, int h) {
    for (int y = y0; y < y0 + h; ++y) {
      for (int x = x0; x < x0 + w; ++x) set_px(x, y);
    }
  };
  auto fill_tri_right = [&](int x0, int w) {
    for (int dx = 0; dx < w; ++dx) {
      int half = ((w - 1 - dx) * 5) / std::max(w - 1, 1);
      for (int y = 8 - half; y <= 8 + half; ++y) set_px(x0 + dx, y);
    }
  };
  auto fill_tri_left = [&](int x_right, int w) {
    for (int dx = 0; dx < w; ++dx) {
      int half = ((w - 1 - dx) * 5) / std::max(w - 1, 1);
      for (int y = 8 - half; y <= 8 + half; ++y) set_px(x_right - dx, y);
    }
  };

  if (kind == 0) {
    fill_rect(3, 3, 2, 10);
    fill_tri_left(12, 7);
  } else if (kind == 1) {
    fill_tri_right(5, 8);
  } else if (kind == 2) {
    fill_rect(4, 3, 3, 10);
    fill_rect(9, 3, 3, 10);
  } else {
    fill_tri_right(3, 7);
    fill_rect(11, 3, 2, 10);
  }

  static constexpr uint8_t kEmptyMask[kSize * 2] = {};
  HBITMAP mask_bmp = ::CreateBitmap(kSize, kSize, 1, 1, kEmptyMask);
  ICONINFO ii = {};
  ii.fIcon = TRUE;
  ii.hbmMask = mask_bmp;
  ii.hbmColor = color_bmp;
  HICON icon = ::CreateIconIndirect(&ii);
  ::DeleteObject(color_bmp);
  if (mask_bmp) ::DeleteObject(mask_bmp);
  return icon;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  ReleaseTaskbarResources();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Enable native Win32 drag-and-drop for video files and media folders.
  if (HWND hwnd = GetHandle(); hwnd != nullptr) {
    ::DragAcceptFiles(hwnd, TRUE);
  }

  drop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "dev.fira.player/file_drop",
          &flutter::StandardMethodCodec::GetInstance());

  SetupMediaSessionChannel();
  SetupNativeHdrSurfaceChannel();
  SetupDesktopPlatformChannel();
  SetupWindowChannel();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::HandleDropFiles(HDROP hdrop) {
  if (!drop_channel_) {
    ::DragFinish(hdrop);
    return;
  }

  UINT count = ::DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
  flutter::EncodableList list;
  list.reserve(count);
  for (UINT i = 0; i < count; ++i) {
    UINT len = ::DragQueryFileW(hdrop, i, nullptr, 0);
    if (len == 0) continue;
    std::wstring buf(len + 1, L'\0');
    if (::DragQueryFileW(hdrop, i, buf.data(), len + 1) > 0) {
      buf.resize(len);
      std::string utf8 = WideToUtf8(buf);
      if (!utf8.empty()) {
        list.push_back(flutter::EncodableValue(std::move(utf8)));
      }
    }
  }
  ::DragFinish(hdrop);

  if (!list.empty()) {
    drop_channel_->InvokeMethod(
        "onFilesDropped",
        std::make_unique<flutter::EncodableValue>(std::move(list)));
  }
}

void FlutterWindow::SetupMediaSessionChannel() {
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    smtc_controller_ = std::make_unique<SmtcController>(hwnd, kWmAppSmtcEvent);
    // Best-effort eager init; degrades silently if WinRT SMTC is unavailable.
    smtc_controller_->Initialize();
  }

  media_session_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "dev.fira.player/media_session",
          &flutter::StandardMethodCodec::GetInstance());

  media_session_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (!smtc_controller_) {
          result->Success(flutter::EncodableValue(false));
          return;
        }
        const std::string& method = call.method_name();
        if (method == "startSession") {
          SmtcController::SessionParams params;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            params.title = GetStringArg(*map, "title").value_or("Fira Player");
            params.subtitle = GetStringArg(*map, "subtitle").value_or("");
            if (auto art = GetStringArg(*map, "artworkPath");
                art.has_value() && !art->empty()) {
              params.artwork_path = *art;
            } else if (auto art_url = GetStringArg(*map, "artworkUrl");
                       art_url.has_value() && !art_url->empty()) {
              params.artwork_path = *art_url;
            }
            params.duration_ms = GetInt64Arg(*map, "durationMs").value_or(0);
            params.is_playing = GetBoolArg(*map, "isPlaying").value_or(true);
            params.position_ms = GetInt64Arg(*map, "positionMs").value_or(0);
            params.speed = GetDoubleArg(*map, "speed").value_or(1.0);
            params.can_skip_next =
                GetBoolArg(*map, "canSkipNext").value_or(false);
            params.can_skip_prev =
                GetBoolArg(*map, "canSkipPrev").value_or(false);
          }
          result->Success(
              flutter::EncodableValue(smtc_controller_->StartSession(params)));
          return;
        }
        if (method == "updatePlaybackState") {
          SmtcController::PlaybackStateParams params;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            params.is_playing = GetBoolArg(*map, "isPlaying").value_or(false);
            params.position_ms = GetInt64Arg(*map, "positionMs").value_or(0);
            params.speed = GetDoubleArg(*map, "speed").value_or(1.0);
            params.can_skip_next =
                GetBoolArg(*map, "canSkipNext").value_or(false);
            params.can_skip_prev =
                GetBoolArg(*map, "canSkipPrev").value_or(false);
            params.duration_ms = GetInt64Arg(*map, "durationMs");
            params.title = GetStringArg(*map, "title");
            params.subtitle = GetStringArg(*map, "subtitle");
            if (auto art = GetStringArg(*map, "artworkPath"); art.has_value()) {
              params.artwork_path = art;
            } else if (auto art_url = GetStringArg(*map, "artworkUrl");
                       art_url.has_value()) {
              params.artwork_path = art_url;
            }
          }
          result->Success(flutter::EncodableValue(
              smtc_controller_->UpdatePlaybackState(params)));
          return;
        }
        if (method == "stopSession") {
          result->Success(
              flutter::EncodableValue(smtc_controller_->StopSession()));
          return;
        }
        if (method == "setBackgroundAudioEnabled") {
          // Windows desktop audio continues in background natively.
          result->Success(flutter::EncodableValue(true));
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::DispatchPendingSmtcEvents() {
  if (!smtc_controller_ || !media_session_channel_) return;
  auto events = smtc_controller_->DrainPendingEvents();
  for (const auto& ev : events) {
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("type")] = flutter::EncodableValue(ev.type);
    if (ev.position_ms.has_value()) {
      payload[flutter::EncodableValue("positionMs")] =
          flutter::EncodableValue(*ev.position_ms);
    }
    if (ev.offset_ms.has_value()) {
      payload[flutter::EncodableValue("offsetMs")] =
          flutter::EncodableValue(*ev.offset_ms);
    }
    media_session_channel_->InvokeMethod(
        "onMediaAction",
        std::make_unique<flutter::EncodableValue>(std::move(payload)));
  }
}

void FlutterWindow::SetupNativeHdrSurfaceChannel() {
  hdr_surface_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "dev.fira.player/native_hdr_surface",
          &flutter::StandardMethodCodec::GetInstance());

  hdr_surface_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "attach") {
          int width = 1280;
          int height = 720;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            width = static_cast<int>(GetInt64Arg(*map, "width").value_or(1280));
            height = static_cast<int>(GetInt64Arg(*map, "height").value_or(720));
          }
          HWND view_hwnd = flutter_controller_ && flutter_controller_->view()
                               ? flutter_controller_->view()->GetNativeWindow()
                               : nullptr;
          auto res = hdr_surface_controller_.Attach(view_hwnd, width, height);
          flutter::EncodableMap out;
          out[flutter::EncodableValue("supported")] =
              flutter::EncodableValue(res.supported);
          out[flutter::EncodableValue("wid")] =
              flutter::EncodableValue(res.wid);
          out[flutter::EncodableValue("backend")] =
              flutter::EncodableValue(std::string("d3d11"));
          out[flutter::EncodableValue("renderMode")] =
              flutter::EncodableValue(std::string("wid"));
          out[flutter::EncodableValue("hdrDisplayActive")] =
              flutter::EncodableValue(res.hdr_display_active);
          out[flutter::EncodableValue("hdrSupported")] =
              flutter::EncodableValue(res.hdr_supported);
          out[flutter::EncodableValue("acmActive")] =
              flutter::EncodableValue(res.acm_active);
          out[flutter::EncodableValue("sdrWhiteNits")] =
              flutter::EncodableValue(res.sdr_white_nits);
          out[flutter::EncodableValue("maxLuminanceNits")] =
              flutter::EncodableValue(res.max_luminance_nits);
          out[flutter::EncodableValue("isQualcommAdreno")] =
              flutter::EncodableValue(res.is_qualcomm_adreno);
          result->Success(flutter::EncodableValue(std::move(out)));
          return;
        }
        if (method == "queryHdrCapability") {
          HWND target_hwnd = flutter_controller_ && flutter_controller_->view()
                                 ? flutter_controller_->view()->GetNativeWindow()
                                 : GetHandle();
          auto cap =
              hdr_surface_controller_.QueryWindowsHdrCapability(target_hwnd);
          flutter::EncodableMap out;
          out[flutter::EncodableValue("supported")] =
              flutter::EncodableValue(cap.supported);
          out[flutter::EncodableValue("active")] =
              flutter::EncodableValue(cap.active);
          out[flutter::EncodableValue("acmActive")] =
              flutter::EncodableValue(cap.acm_active);
          out[flutter::EncodableValue("sdrWhiteNits")] =
              flutter::EncodableValue(cap.sdr_white_nits);
          out[flutter::EncodableValue("maxLuminanceNits")] =
              flutter::EncodableValue(cap.max_luminance_nits);
          out[flutter::EncodableValue("backend")] =
              flutter::EncodableValue(std::string("d3d11"));
          out[flutter::EncodableValue("renderMode")] =
              flutter::EncodableValue(std::string("wid"));
          result->Success(flutter::EncodableValue(std::move(out)));
          return;
        }
        if (method == "configureHdrOutput") {
          // Windows manages swapchain colorspace directly via mpv's D3D11
          // backend (`target-colorspace-hint=yes` + `d3d11-output-csp=auto`).
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (method == "setWindowsHdr") {
          bool enable = false;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            enable = GetBoolArg(*map, "enable").value_or(false);
          }
          HWND target_hwnd = flutter_controller_ && flutter_controller_->view()
                                 ? flutter_controller_->view()->GetNativeWindow()
                                 : GetHandle();
          auto res =
              hdr_surface_controller_.SetWindowsHdr(target_hwnd, enable);
          flutter::EncodableMap out;
          out[flutter::EncodableValue("ok")] = flutter::EncodableValue(res.ok);
          out[flutter::EncodableValue("active")] =
              flutter::EncodableValue(res.active);
          out[flutter::EncodableValue("changed")] =
              flutter::EncodableValue(res.changed);
          out[flutter::EncodableValue("strategy")] =
              flutter::EncodableValue(res.strategy);
          out[flutter::EncodableValue("sdrWhiteNits")] =
              flutter::EncodableValue(res.sdr_white_nits);
          result->Success(flutter::EncodableValue(std::move(out)));
          return;
        }
        if (method == "restoreWindowsHdr") {
          result->Success(flutter::EncodableValue(
              hdr_surface_controller_.RestoreWindowsHdr()));
          return;
        }
        if (method == "setRect") {
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            int left = static_cast<int>(GetInt64Arg(*map, "left").value_or(0));
            int top = static_cast<int>(GetInt64Arg(*map, "top").value_or(0));
            int width =
                static_cast<int>(GetInt64Arg(*map, "width").value_or(1));
            int height =
                static_cast<int>(GetInt64Arg(*map, "height").value_or(1));
            hdr_surface_controller_.SetRect(left, top, width, height);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (method == "setInsets") {
          int left = 0;
          int top = 0;
          int right = 0;
          int bottom = 0;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            left = static_cast<int>(GetInt64Arg(*map, "left").value_or(0));
            top = static_cast<int>(GetInt64Arg(*map, "top").value_or(0));
            right = static_cast<int>(GetInt64Arg(*map, "right").value_or(0));
            bottom = static_cast<int>(GetInt64Arg(*map, "bottom").value_or(0));
          }
          hdr_surface_controller_.SetInsets(left, top, right, bottom);
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (method == "clearInsets") {
          hdr_surface_controller_.ClearInsets();
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (method == "setVisible") {
          bool visible = true;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            visible = GetBoolArg(*map, "visible").value_or(true);
          }
          hdr_surface_controller_.SetVisible(visible);
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (method == "detach") {
          hdr_surface_controller_.Detach();
          result->Success(flutter::EncodableValue(true));
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::SetupDesktopPlatformChannel() {
  desktop_platform_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "dev.fira.player/desktop_platform",
          &flutter::StandardMethodCodec::GetInstance());

  desktop_platform_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        HWND hwnd = GetHandle();
        if (method == "setAutoFrameRate") {
          double fps = 0.0;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            fps = GetDoubleArg(*map, "fps").value_or(0.0);
          }
          auto res = desktop_platform_controller_.SetAutoFrameRate(hwnd, fps);
          flutter::EncodableMap out;
          out[flutter::EncodableValue("matched")] =
              flutter::EncodableValue(res.matched);
          out[flutter::EncodableValue("appliedHz")] =
              flutter::EncodableValue(res.applied_hz);
          out[flutter::EncodableValue("originalHz")] =
              flutter::EncodableValue(res.original_hz);
          out[flutter::EncodableValue("strategy")] =
              flutter::EncodableValue(res.strategy);
          result->Success(flutter::EncodableValue(std::move(out)));
          return;
        }
        if (method == "restoreDisplayMode") {
          result->Success(flutter::EncodableValue(
              desktop_platform_controller_.RestoreDisplayMode()));
          return;
        }
        if (method == "enterDesktopPip") {
          double aspect_ratio = 16.0 / 9.0;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            aspect_ratio =
                GetDoubleArg(*map, "aspectRatio").value_or(16.0 / 9.0);
          }
          const bool ok =
              desktop_platform_controller_.EnterDesktopPip(hwnd, aspect_ratio);
          result->Success(flutter::EncodableValue(ok));
          return;
        }
        if (method == "exitDesktopPip") {
          const bool ok = desktop_platform_controller_.ExitDesktopPip(hwnd);
          result->Success(flutter::EncodableValue(ok));
          return;
        }
        if (method == "isDesktopPipActive") {
          result->Success(flutter::EncodableValue(
              desktop_platform_controller_.IsPipActive()));
          return;
        }
        if (method == "startWindowDrag") {
          result->Success(flutter::EncodableValue(
              desktop_platform_controller_.StartWindowDrag(hwnd)));
          return;
        }
        if (method == "startMediaSession" || method == "updateMediaSession" ||
            method == "stopMediaSession") {
          // Windows uses SMTC via dev.fira.player/media_session.
          result->Success(flutter::EncodableValue(false));
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::SetupWindowChannel() {
  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarButtonCreated");

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "dev.fira.player/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "setDarkCaption") {
          const auto* dark = std::get_if<bool>(call.arguments());
          if (dark == nullptr) {
            result->Error("bad-args", "expected a bool");
            return;
          }
          dark_caption_ = *dark;
          ApplyCaptionTheme();
          result->Success();
          return;
        }
        if (method == "setWindowTitle") {
          const auto* title = std::get_if<std::string>(call.arguments());
          if (title == nullptr || title->empty()) {
            result->Error("bad-args", "expected a non-empty string");
            return;
          }
          std::wstring wide = Utf8ToWide(*title);
          if (!wide.empty()) {
            if (HWND hwnd = GetHandle(); hwnd != nullptr) {
              ::SetWindowTextW(hwnd, wide.c_str());
            }
          }
          result->Success();
          return;
        }
        if (method == "setCompactWindow") {
          const auto* compact = std::get_if<bool>(call.arguments());
          if (compact == nullptr) {
            result->Error("bad-args", "expected a bool");
            return;
          }
          SetCompact(*compact);
          result->Success();
          return;
        }
        if (method == "isIntegratedChrome") {
          result->Success(flutter::EncodableValue(false));
          return;
        }
        if (method == "setTaskbarLabels") {
          const auto* map =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (map == nullptr) {
            result->Error("bad-args", "expected a map");
            return;
          }
          auto read_label = [&](const char* key, std::wstring& target) {
            if (auto val = GetStringArg(*map, key);
                val.has_value() && !val->empty()) {
              std::wstring wide = Utf8ToWide(*val);
              if (!wide.empty()) target = std::move(wide);
            }
          };
          read_label("previous", tip_previous_);
          read_label("play", tip_play_);
          read_label("pause", tip_pause_);
          read_label("next", tip_next_);
          UpdateTaskbarToolbar(/*all_buttons=*/true);
          result->Success();
          return;
        }
        if (method == "updateTaskbarTransport") {
          const auto* playing = std::get_if<bool>(call.arguments());
          if (playing != nullptr) {
            taskbar_is_playing_ = *playing;
            UpdateTaskbarToolbar(/*all_buttons=*/false);
          }
          result->Success();
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::ApplyCaptionTheme() {
  HWND window = GetHandle();
  if (!dark_caption_.has_value() || window == nullptr) return;
  BOOL dark = *dark_caption_ ? TRUE : FALSE;
  ::DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark,
                          sizeof(dark));
}

void FlutterWindow::DestroyTaskbarIcons() {
  if (icon_prev_) ::DestroyIcon(icon_prev_);
  if (icon_play_) ::DestroyIcon(icon_play_);
  if (icon_pause_) ::DestroyIcon(icon_pause_);
  if (icon_next_) ::DestroyIcon(icon_next_);
  icon_prev_ = icon_play_ = icon_pause_ = icon_next_ = nullptr;
}

void FlutterWindow::ReleaseTaskbarResources() {
  DestroyTaskbarIcons();
  if (taskbar_list_ != nullptr) {
    taskbar_list_->Release();
    taskbar_list_ = nullptr;
  }
  taskbar_buttons_added_ = false;
}

void FlutterWindow::InitTaskbarToolbar() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  if (taskbar_list_ == nullptr) {
    if (FAILED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&taskbar_list_)))) {
      return;
    }
    if (FAILED(taskbar_list_->HrInit())) {
      taskbar_list_->Release();
      taskbar_list_ = nullptr;
      return;
    }
  }
  if (icon_prev_ == nullptr) {
    icon_prev_ = CreateTransportIcon(0);
    icon_play_ = CreateTransportIcon(1);
    icon_pause_ = CreateTransportIcon(2);
    icon_next_ = CreateTransportIcon(3);
  }
  THUMBBUTTON buttons[3] = {};
  buttons[0].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[0].iId = kThumbBtnPrev;
  buttons[0].hIcon = icon_prev_;
  CopyThumbTip(buttons[0].szTip, tip_previous_);
  buttons[0].dwFlags = THBF_ENABLED;

  buttons[1].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[1].iId = kThumbBtnPlayPause;
  buttons[1].hIcon = taskbar_is_playing_ ? icon_pause_ : icon_play_;
  CopyThumbTip(buttons[1].szTip,
               taskbar_is_playing_ ? tip_pause_ : tip_play_);
  buttons[1].dwFlags = THBF_ENABLED;

  buttons[2].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[2].iId = kThumbBtnNext;
  buttons[2].hIcon = icon_next_;
  CopyThumbTip(buttons[2].szTip, tip_next_);
  buttons[2].dwFlags = THBF_ENABLED;

  if (!taskbar_buttons_added_) {
    if (SUCCEEDED(taskbar_list_->ThumbBarAddButtons(hwnd, 3, buttons))) {
      taskbar_buttons_added_ = true;
    }
  } else {
    taskbar_list_->ThumbBarUpdateButtons(hwnd, 3, buttons);
  }
}

void FlutterWindow::UpdateTaskbarToolbar(bool all_buttons) {
  if (taskbar_list_ == nullptr || !taskbar_buttons_added_) return;
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  if (all_buttons) {
    THUMBBUTTON buttons[3] = {};
    buttons[0].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
    buttons[0].iId = kThumbBtnPrev;
    buttons[0].hIcon = icon_prev_;
    CopyThumbTip(buttons[0].szTip, tip_previous_);
    buttons[0].dwFlags = THBF_ENABLED;

    buttons[1].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
    buttons[1].iId = kThumbBtnPlayPause;
    buttons[1].hIcon = taskbar_is_playing_ ? icon_pause_ : icon_play_;
    CopyThumbTip(buttons[1].szTip,
                 taskbar_is_playing_ ? tip_pause_ : tip_play_);
    buttons[1].dwFlags = THBF_ENABLED;

    buttons[2].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
    buttons[2].iId = kThumbBtnNext;
    buttons[2].hIcon = icon_next_;
    CopyThumbTip(buttons[2].szTip, tip_next_);
    buttons[2].dwFlags = THBF_ENABLED;
    taskbar_list_->ThumbBarUpdateButtons(hwnd, 3, buttons);
    return;
  }
  THUMBBUTTON btn = {};
  btn.dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  btn.iId = kThumbBtnPlayPause;
  btn.hIcon = taskbar_is_playing_ ? icon_pause_ : icon_play_;
  CopyThumbTip(btn.szTip, taskbar_is_playing_ ? tip_pause_ : tip_play_);
  btn.dwFlags = THBF_ENABLED;
  taskbar_list_->ThumbBarUpdateButtons(hwnd, 1, &btn);
}

void FlutterWindow::OnDestroy() {
  ReleaseTaskbarResources();
  if (window_channel_) {
    window_channel_->SetMethodCallHandler(nullptr);
    window_channel_ = nullptr;
  }
  desktop_platform_controller_.Shutdown(GetHandle());
  if (desktop_platform_channel_) {
    desktop_platform_channel_->SetMethodCallHandler(nullptr);
    desktop_platform_channel_ = nullptr;
  }
  hdr_surface_controller_.RestoreWindowsHdr();
  hdr_surface_controller_.Detach();
  if (hdr_surface_channel_) {
    hdr_surface_channel_->SetMethodCallHandler(nullptr);
    hdr_surface_channel_ = nullptr;
  }
  if (HWND hwnd = GetHandle(); hwnd != nullptr) {
    ::DragAcceptFiles(hwnd, FALSE);
  }
  if (smtc_controller_) {
    smtc_controller_->Shutdown();
    smtc_controller_ = nullptr;
  }
  if (media_session_channel_) {
    media_session_channel_->SetMethodCallHandler(nullptr);
    media_session_channel_ = nullptr;
  }
  drop_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_ENDSESSION && wparam != 0) {
    hdr_surface_controller_.RestoreWindowsHdr();
  }
  if (message == WM_DROPFILES) {
    HandleDropFiles(reinterpret_cast<HDROP>(wparam));
    return 0;
  }
  if (message == kWmAppSmtcEvent) {
    DispatchPendingSmtcEvents();
    return 0;
  }
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    // explorer.exe may restart and recreate the taskbar button; re-add buttons.
    taskbar_buttons_added_ = false;
    InitTaskbarToolbar();
    return 0;
  }
  if (message == WM_COMMAND && HIWORD(wparam) == THBN_CLICKED &&
      window_channel_) {
    const char* action = nullptr;
    switch (LOWORD(wparam)) {
      case kThumbBtnPrev:
        action = "previous";
        break;
      case kThumbBtnPlayPause:
        action = "play_pause";
        break;
      case kThumbBtnNext:
        action = "next";
        break;
    }
    if (action != nullptr) {
      window_channel_->InvokeMethod(
          "taskbarAction",
          std::make_unique<flutter::EncodableValue>(std::string(action)));
      return 0;
    }
  }
  if (message == WM_SIZING && desktop_platform_controller_.IsPipActive()) {
    if (desktop_platform_controller_.HandleSizing(
            hwnd, wparam, reinterpret_cast<RECT*>(lparam))) {
      return TRUE;
    }
  }
  if (message == WM_GETMINMAXINFO &&
      desktop_platform_controller_.IsPipActive()) {
    desktop_platform_controller_.HandleGetMinMaxInfo(
        hwnd, reinterpret_cast<MINMAXINFO*>(lparam));
    return 0;
  }
  if (message == WM_GETMINMAXINFO && IsCompact()) {
    auto info = reinterpret_cast<MINMAXINFO*>(lparam);
    info->ptMinTrackSize.x = 200;
    info->ptMinTrackSize.y = 72;
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_SIZE:
      if (wparam != SIZE_MINIMIZED && hdr_surface_controller_.IsAttached()) {
        hdr_surface_controller_.OnParentResize(LOWORD(lparam), HIWORD(lparam));
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_DWMCOLORIZATIONCOLORCHANGED: {
      LRESULT handled =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      ApplyCaptionTheme();
      return handled;
    }
  }

  const LRESULT win32_result =
      Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  if (message == WM_DPICHANGED && hdr_surface_controller_.IsAttached()) {
    HWND view_hwnd = flutter_controller_ && flutter_controller_->view()
                         ? flutter_controller_->view()->GetNativeWindow()
                         : hwnd;
    RECT view_rect{};
    if (view_hwnd != nullptr && ::GetClientRect(view_hwnd, &view_rect)) {
      hdr_surface_controller_.OnParentResize(
          view_rect.right - view_rect.left, view_rect.bottom - view_rect.top);
    }
  }
  return win32_result;
}
