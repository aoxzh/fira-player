#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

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

  void HandleDropFiles(HDROP hdrop);
  void SetupMediaSessionChannel();
  void SetupNativeHdrSurfaceChannel();
  void SetupDesktopPlatformChannel();
  void DispatchPendingSmtcEvents();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
