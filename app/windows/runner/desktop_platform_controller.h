#ifndef RUNNER_DESKTOP_PLATFORM_CONTROLLER_H_
#define RUNNER_DESKTOP_PLATFORM_CONTROLLER_H_

#include <windows.h>

#include <string>

// Native Windows Desktop Platform Parity controller:
// 1. Auto Frame-Rate (AFR) display refresh-rate matching via
//    EnumDisplaySettingsExW + ChangeDisplaySettingsExW on the monitor hosting
//    the Flutter window, with guaranteed original DEVMODEW restoration.
// 2. Aspect-locked frameless always-on-top Desktop PiP mini-window with
//    WM_SIZING aspect enforcement and full WINDOWPLACEMENT / style restoration.
//
// Compatible with /W4 /WX and _HAS_EXCEPTIONS=0 (zero external dependencies).
class DesktopPlatformController {
 public:
  struct AfrResult {
    bool matched = false;
    double applied_hz = 0.0;
    double original_hz = 0.0;
    std::string strategy = "unmatched";
  };

  DesktopPlatformController() = default;
  ~DesktopPlatformController();

  DesktopPlatformController(const DesktopPlatformController&) = delete;
  DesktopPlatformController& operator=(const DesktopPlatformController&) =
      delete;

  // Matches the refresh rate of the monitor hosting |hwnd| to |fps| (exact or
  // clean integer multiple while preserving resolution & color depth).
  AfrResult SetAutoFrameRate(HWND hwnd, double fps);

  // Restores the saved original display mode if AFR changed it. Safe to call
  // repeatedly or when AFR is inactive.
  bool RestoreDisplayMode();

  // Enters aspect-locked frameless always-on-top Desktop PiP mode on |hwnd|.
  bool EnterDesktopPip(HWND hwnd, double aspect_ratio);

  // Exits Desktop PiP mode and restores original style, placement, and Z-order.
  bool ExitDesktopPip(HWND hwnd);

  // Initiates native caption drag for the frameless Desktop PiP window.
  bool StartWindowDrag(HWND hwnd);

  // Enforces the locked aspect ratio during WM_SIZING when PiP is active.
  // Returns true if |rect| was adjusted.
  bool HandleSizing(HWND hwnd, WPARAM edge, RECT* rect) const;

  // Relaxes minimum window track size during WM_GETMINMAXINFO in PiP mode
  // using monitor DPI scaling consistent with HandleSizing.
  bool HandleGetMinMaxInfo(HWND hwnd, MINMAXINFO* info) const;

  // Restores display mode and exits PiP cleanly during WM_DESTROY / teardown.
  void Shutdown(HWND hwnd);

  bool IsPipActive() const { return pip_active_; }
  bool IsAfrActive() const { return has_saved_display_mode_; }

 private:
  static double EffectiveFrequencyHz(DWORD dm_display_frequency);

  // Saved original display mode for guaranteed AFR restoration.
  bool has_saved_display_mode_ = false;
  std::wstring original_device_name_;
  DEVMODEW original_display_mode_{};

  // Saved window state for Desktop PiP restoration.
  bool pip_active_ = false;
  double pip_aspect_ratio_ = 16.0 / 9.0;
  HWND pip_hwnd_ = nullptr;
  WINDOWPLACEMENT saved_placement_{};
  LONG_PTR saved_style_ = 0;
  LONG_PTR saved_ex_style_ = 0;
  RECT saved_rect_{};
  bool saved_was_maximized_ = false;
};

#endif  // RUNNER_DESKTOP_PLATFORM_CONTROLLER_H_
