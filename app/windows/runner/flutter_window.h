#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shobjidl.h>

#include <memory>
#include <optional>
#include <string>

#include "desktop_platform_controller.h"
#include "hdr_surface_controller.h"
#include "smtc_controller.h"
#include "win32_window.h"

#include <shellapi.h>

// A window that hosts the Flutter view and Windows desktop integrations.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // "dev.fira.player/file_drop": forwards WM_DROPFILES paths to Dart.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      drop_channel_;

  // "dev.fira.player/media_session": bridges Windows SMTC flyout & media keys.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      media_session_channel_;
  std::unique_ptr<SmtcController> smtc_controller_;

  // "dev.fira.player/native_hdr_surface": manages child HWND for true 10-bit HDR vo=gpu-next.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      hdr_surface_channel_;
  HdrSurfaceController hdr_surface_controller_;

  // "dev.fira.player/desktop_platform": Windows AFR display refresh matching
  // and aspect-locked frameless Desktop PiP mini-window.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      desktop_platform_channel_;
  DesktopPlatformController desktop_platform_controller_;

  // "dev.fira.player/window": dark caption, title, compact mini-mode bypass,
  // localized taskbar labels, and ITaskbarList3 media thumbnail toolbar.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;
  std::optional<bool> dark_caption_;
  UINT taskbar_created_msg_ = 0;
  ITaskbarList3* taskbar_list_ = nullptr;
  bool taskbar_buttons_added_ = false;
  bool taskbar_is_playing_ = false;
  HICON icon_prev_ = nullptr;
  HICON icon_play_ = nullptr;
  HICON icon_pause_ = nullptr;
  HICON icon_next_ = nullptr;
  std::wstring tip_previous_ = L"Previous";
  std::wstring tip_play_ = L"Play";
  std::wstring tip_pause_ = L"Pause";
  std::wstring tip_next_ = L"Next";

  void HandleDropFiles(HDROP hdrop);
  void SetupMediaSessionChannel();
  void SetupNativeHdrSurfaceChannel();
  void SetupDesktopPlatformChannel();
  void SetupWindowChannel();
  void ApplyCaptionTheme();
  void InitTaskbarToolbar();
  void UpdateTaskbarToolbar(bool all_buttons = false);
  void DestroyTaskbarIcons();
  void ReleaseTaskbarResources();
  void DispatchPendingSmtcEvents();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
