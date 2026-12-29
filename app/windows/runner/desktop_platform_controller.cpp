#include "desktop_platform_controller.h"

#include <flutter_windows.h>

#include <algorithm>
#include <cmath>
#include <limits>

namespace {

constexpr double kMinValidVideoFps = 10.0;
constexpr double kMaxValidVideoFps = 240.0;
constexpr DWORD kMinValidDisplayHz = 15;
constexpr DWORD kMaxValidDisplayHz = 480;
constexpr int kMaxIntegerMultiple = 8;
constexpr double kMatchRelTolerance = 0.005;
constexpr double kPreciseRelTolerance = 0.0005;

constexpr double kMinPipAspectRatio = 0.5;
constexpr double kMaxPipAspectRatio = 3.0;
constexpr double kDefaultPipAspectRatio = 16.0 / 9.0;
constexpr int kDefaultPipLogicalWidth = 480;
constexpr int kMinPipLogicalWidth = 240;
constexpr int kMaxPipLogicalWidth = 1280;
constexpr int kPipMarginLogical = 24;

double ClampAspectRatio(double aspect_ratio) {
  if (!std::isfinite(aspect_ratio) || aspect_ratio <= 0.0) {
    return kDefaultPipAspectRatio;
  }
  return std::clamp(aspect_ratio, kMinPipAspectRatio, kMaxPipAspectRatio);
}

double GetMonitorDpiScale(HWND hwnd) {
  HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  if (monitor == nullptr) return 1.0;
  UINT dpi = ::FlutterDesktopGetDpiForMonitor(monitor);
  if (dpi == 0) return 1.0;
  return static_cast<double>(dpi) / 96.0;
}

}  // namespace

DesktopPlatformController::~DesktopPlatformController() {
  RestoreDisplayMode();
}

double DesktopPlatformController::EffectiveFrequencyHz(
    DWORD dm_display_frequency) {
  // Windows truncates NTSC fractional refresh rates in DEVMODEW
  // (e.g. 23.976 Hz -> 23, 29.97 -> 29, 47.952 -> 47, 59.94 -> 59,
  // 71.928 -> 71, 119.88 -> 119).
  switch (dm_display_frequency) {
    case 23:
    case 29:
    case 47:
    case 59:
    case 71:
    case 119:
      return static_cast<double>(dm_display_frequency + 1) * (1000.0 / 1001.0);
    default:
      return static_cast<double>(dm_display_frequency);
  }
}

DesktopPlatformController::AfrResult
DesktopPlatformController::SetAutoFrameRate(HWND hwnd, double fps) {
  AfrResult result;
  if (hwnd == nullptr || !::IsWindow(hwnd)) {
    result.strategy = "invalid_window";
    return result;
  }
  if (!std::isfinite(fps) || fps < kMinValidVideoFps ||
      fps > kMaxValidVideoFps) {
    result.strategy = "invalid_fps";
    return result;
  }

  HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  if (monitor == nullptr) {
    result.strategy = "monitor_unavailable";
    return result;
  }

  MONITORINFOEXW mon_info{};
  mon_info.cbSize = sizeof(mon_info);
  if (!::GetMonitorInfoW(monitor, &mon_info)) {
    result.strategy = "monitor_info_failed";
    return result;
  }

  const std::wstring device_name(mon_info.szDevice);
  if (has_saved_display_mode_ && original_device_name_ != device_name) {
    // Window moved to another monitor: restore previous monitor first.
    RestoreDisplayMode();
  }

  DEVMODEW current_mode{};
  current_mode.dmSize = sizeof(current_mode);
  if (!::EnumDisplaySettingsExW(device_name.c_str(), ENUM_CURRENT_SETTINGS,
                                &current_mode, 0)) {
    result.strategy = "enum_current_failed";
    return result;
  }

  const double current_hz =
      EffectiveFrequencyHz(current_mode.dmDisplayFrequency);
  const double original_hz =
      has_saved_display_mode_
          ? EffectiveFrequencyHz(original_display_mode_.dmDisplayFrequency)
          : current_hz;
  result.original_hz = original_hz;

  bool found = false;
  DEVMODEW best_mode{};
  double best_effective_hz = 0.0;
  bool best_is_precise = false;
  int best_multiple = (std::numeric_limits<int>::max)();
  double best_rel_error = (std::numeric_limits<double>::max)();

  const bool check_orientation =
      (current_mode.dmFields & DM_DISPLAYORIENTATION) != 0;

  DEVMODEW candidate{};
  candidate.dmSize = sizeof(candidate);
  for (DWORD mode_index = 0;
       ::EnumDisplaySettingsExW(device_name.c_str(), mode_index, &candidate, 0);
       ++mode_index) {
    if (candidate.dmPelsWidth != current_mode.dmPelsWidth ||
        candidate.dmPelsHeight != current_mode.dmPelsHeight ||
        candidate.dmBitsPerPel != current_mode.dmBitsPerPel) {
      continue;
    }
    if ((candidate.dmFields & DM_DISPLAYFREQUENCY) == 0 ||
        candidate.dmDisplayFrequency < kMinValidDisplayHz ||
        candidate.dmDisplayFrequency > kMaxValidDisplayHz) {
      continue;
    }
    if (check_orientation &&
        (candidate.dmFields & DM_DISPLAYORIENTATION) != 0 &&
        candidate.dmDisplayOrientation != current_mode.dmDisplayOrientation) {
      continue;
    }

    const double effective_hz =
        EffectiveFrequencyHz(candidate.dmDisplayFrequency);
    if (effective_hz < fps * 0.99) {
      continue;
    }

    const int multiple = static_cast<int>(std::llround(effective_hz / fps));
    if (multiple < 1 || multiple > kMaxIntegerMultiple) {
      continue;
    }

    const double expected = static_cast<double>(multiple) * fps;
    const double rel_error = std::fabs(effective_hz - expected) / expected;
    if (rel_error > kMatchRelTolerance) {
      continue;
    }

    const bool is_precise = rel_error <= kPreciseRelTolerance;
    bool better = false;
    if (!found) {
      better = true;
    } else if (is_precise != best_is_precise) {
      better = is_precise;
    } else if (multiple != best_multiple) {
      better = multiple < best_multiple;
    } else if (rel_error < best_rel_error) {
      better = true;
    }

    if (better) {
      found = true;
      best_mode = candidate;
      best_effective_hz = effective_hz;
      best_is_precise = is_precise;
      best_multiple = multiple;
      best_rel_error = rel_error;
    }
  }

  if (!found) {
    result.strategy = "no_matching_mode";
    return result;
  }

  if (best_mode.dmDisplayFrequency == current_mode.dmDisplayFrequency) {
    result.matched = true;
    result.applied_hz = best_effective_hz;
    result.strategy = "already_matched";
    return result;
  }

  if (!has_saved_display_mode_) {
    original_device_name_ = device_name;
    original_display_mode_ = current_mode;
    has_saved_display_mode_ = true;
  }

  DEVMODEW target_mode = best_mode;
  target_mode.dmSize = sizeof(target_mode);
  target_mode.dmFields =
      DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL | DM_DISPLAYFREQUENCY;
  if (check_orientation && (best_mode.dmFields & DM_DISPLAYORIENTATION) != 0) {
    target_mode.dmFields |= DM_DISPLAYORIENTATION;
  }

  // CDS_FULLSCREEN marks the refresh switch as temporary so Windows never
  // persists it to the registry and auto-restores even on abnormal termination.
  const LONG status = ::ChangeDisplaySettingsExW(
      device_name.c_str(), &target_mode, nullptr, CDS_FULLSCREEN, nullptr);
  if (status != DISP_CHANGE_SUCCESSFUL) {
    if (original_display_mode_.dmDisplayFrequency ==
        current_mode.dmDisplayFrequency) {
      has_saved_display_mode_ = false;
      original_device_name_.clear();
    }
    result.strategy = "change_display_failed";
    return result;
  }

  result.matched = true;
  result.applied_hz = best_effective_hz;
  result.strategy = "win32_cds";
  return result;
}

bool DesktopPlatformController::RestoreDisplayMode() {
  if (!has_saved_display_mode_) {
    return true;
  }

  const std::wstring device = original_device_name_;
  DEVMODEW restore_mode = original_display_mode_;
  has_saved_display_mode_ = false;
  original_device_name_.clear();

  // First release temporary CDS_FULLSCREEN override.
  LONG status =
      ::ChangeDisplaySettingsExW(device.c_str(), nullptr, nullptr, 0, nullptr);

  // Verify the monitor actually returned to the saved refresh frequency; if
  // not, explicitly apply the saved DEVMODEW.
  DEVMODEW after_mode{};
  after_mode.dmSize = sizeof(after_mode);
  if (::EnumDisplaySettingsExW(device.c_str(), ENUM_CURRENT_SETTINGS,
                               &after_mode, 0) &&
      after_mode.dmDisplayFrequency != restore_mode.dmDisplayFrequency) {
    restore_mode.dmSize = sizeof(restore_mode);
    restore_mode.dmFields =
        DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL | DM_DISPLAYFREQUENCY;
    status = ::ChangeDisplaySettingsExW(device.c_str(), &restore_mode, nullptr,
                                        0, nullptr);
  }

  return status == DISP_CHANGE_SUCCESSFUL;
}

bool DesktopPlatformController::EnterDesktopPip(HWND hwnd,
                                                double aspect_ratio) {
  if (hwnd == nullptr || !::IsWindow(hwnd)) {
    return false;
  }

  const double ratio = ClampAspectRatio(aspect_ratio);
  pip_aspect_ratio_ = ratio;

  if (!pip_active_) {
    saved_placement_.length = sizeof(WINDOWPLACEMENT);
    ::GetWindowPlacement(hwnd, &saved_placement_);
    saved_style_ = ::GetWindowLongPtrW(hwnd, GWL_STYLE);
    saved_ex_style_ = ::GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    saved_was_maximized_ = (::IsZoomed(hwnd) != FALSE);
    if (saved_was_maximized_) {
      ::ShowWindow(hwnd, SW_RESTORE);
    }
    ::GetWindowRect(hwnd, &saved_rect_);
  }

  const double scale = GetMonitorDpiScale(hwnd);
  RECT work_area{0, 0, 1920, 1080};
  HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  if (monitor != nullptr) {
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    if (::GetMonitorInfoW(monitor, &mi)) {
      work_area = mi.rcWork;
    }
  }

  const int work_w = std::max<int>(320, work_area.right - work_area.left);
  const int work_h = std::max<int>(200, work_area.bottom - work_area.top);
  const int min_w = static_cast<int>(std::llround(kMinPipLogicalWidth * scale));
  const int max_w = std::max<int>(min_w, work_w / 2);
  int target_w =
      static_cast<int>(std::llround(kDefaultPipLogicalWidth * scale));
  target_w = std::clamp(target_w, min_w, max_w);
  int target_h = static_cast<int>(std::llround(target_w / ratio));
  if (target_h > work_h / 2) {
    target_h = std::max<int>(160, work_h / 2);
    target_w = static_cast<int>(std::llround(target_h * ratio));
  }

  const int margin = static_cast<int>(std::llround(kPipMarginLogical * scale));
  const int pos_x = work_area.right - target_w - margin;
  const int pos_y = work_area.bottom - target_h - margin;

  const LONG_PTR pip_style =
      static_cast<LONG_PTR>(WS_POPUP | WS_THICKFRAME | WS_VISIBLE |
                            WS_CLIPCHILDREN | WS_CLIPSIBLINGS);
  const LONG_PTR pip_ex_style =
      (saved_ex_style_ | static_cast<LONG_PTR>(WS_EX_TOPMOST));

  pip_active_ = true;
  pip_hwnd_ = hwnd;

  ::SetWindowLongPtrW(hwnd, GWL_STYLE, pip_style);
  ::SetWindowLongPtrW(hwnd, GWL_EXSTYLE, pip_ex_style);
  ::SetWindowPos(hwnd, HWND_TOPMOST, pos_x, pos_y, target_w, target_h,
                 SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  return true;
}

bool DesktopPlatformController::ExitDesktopPip(HWND hwnd) {
  if (!pip_active_) {
    return true;
  }

  HWND target = (hwnd != nullptr && ::IsWindow(hwnd)) ? hwnd : pip_hwnd_;
  pip_active_ = false;
  pip_hwnd_ = nullptr;

  if (target == nullptr || !::IsWindow(target)) {
    return false;
  }

  const LONG_PTR restored_ex_style =
      saved_ex_style_ & ~static_cast<LONG_PTR>(WS_EX_TOPMOST);
  ::SetWindowLongPtrW(target, GWL_STYLE, saved_style_);
  ::SetWindowLongPtrW(target, GWL_EXSTYLE, restored_ex_style);

  const int restore_w = std::max<int>(320, saved_rect_.right - saved_rect_.left);
  const int restore_h = std::max<int>(240, saved_rect_.bottom - saved_rect_.top);
  ::SetWindowPos(target, HWND_NOTOPMOST, saved_rect_.left, saved_rect_.top,
                 restore_w, restore_h, SWP_FRAMECHANGED | SWP_SHOWWINDOW);

  if (saved_placement_.length == sizeof(WINDOWPLACEMENT)) {
    ::SetWindowPlacement(target, &saved_placement_);
  }
  if (saved_was_maximized_) {
    ::ShowWindow(target, SW_MAXIMIZE);
  }
  return true;
}

bool DesktopPlatformController::StartWindowDrag(HWND hwnd) {
  if (!pip_active_ || hwnd == nullptr || !::IsWindow(hwnd)) {
    return false;
  }
  ::ReleaseCapture();
  ::SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
  return true;
}

bool DesktopPlatformController::HandleSizing(HWND hwnd, WPARAM edge,
                                             RECT* rect) const {
  if (!pip_active_ || rect == nullptr) {
    return false;
  }

  const double ratio = ClampAspectRatio(pip_aspect_ratio_);
  const double scale =
      (hwnd != nullptr && ::IsWindow(hwnd)) ? GetMonitorDpiScale(hwnd) : 1.0;
  const int min_w = static_cast<int>(std::llround(kMinPipLogicalWidth * scale));
  const int max_w = static_cast<int>(std::llround(kMaxPipLogicalWidth * scale));

  int width = rect->right - rect->left;
  int height = rect->bottom - rect->top;

  switch (edge) {
    case WMSZ_LEFT:
    case WMSZ_RIGHT: {
      width = std::clamp(width, min_w, max_w);
      height = std::max<int>(1, static_cast<int>(std::llround(width / ratio)));
      if (edge == WMSZ_LEFT) {
        rect->left = rect->right - width;
      } else {
        rect->right = rect->left + width;
      }
      rect->bottom = rect->top + height;
      return true;
    }
    case WMSZ_TOP:
    case WMSZ_BOTTOM: {
      const int min_h =
          std::max<int>(1, static_cast<int>(std::llround(min_w / ratio)));
      const int max_h =
          std::max<int>(min_h, static_cast<int>(std::llround(max_w / ratio)));
      height = std::clamp(height, min_h, max_h);
      width = std::max<int>(1, static_cast<int>(std::llround(height * ratio)));
      if (edge == WMSZ_TOP) {
        rect->top = rect->bottom - height;
      } else {
        rect->bottom = rect->top + height;
      }
      rect->right = rect->left + width;
      return true;
    }
    case WMSZ_TOPLEFT:
    case WMSZ_TOPRIGHT: {
      width = std::clamp(width, min_w, max_w);
      height = std::max<int>(1, static_cast<int>(std::llround(width / ratio)));
      if (edge == WMSZ_TOPLEFT) {
        rect->left = rect->right - width;
      } else {
        rect->right = rect->left + width;
      }
      rect->top = rect->bottom - height;
      return true;
    }
    case WMSZ_BOTTOMLEFT:
    case WMSZ_BOTTOMRIGHT:
    default: {
      width = std::clamp(width, min_w, max_w);
      height = std::max<int>(1, static_cast<int>(std::llround(width / ratio)));
      if (edge == WMSZ_BOTTOMLEFT) {
        rect->left = rect->right - width;
      } else {
        rect->right = rect->left + width;
      }
      rect->bottom = rect->top + height;
      return true;
    }
  }
}

bool DesktopPlatformController::HandleGetMinMaxInfo(HWND hwnd,
                                                    MINMAXINFO* info) const {
  if (!pip_active_ || info == nullptr) {
    return false;
  }
  HWND target = (hwnd != nullptr && ::IsWindow(hwnd)) ? hwnd : pip_hwnd_;
  const double ratio = ClampAspectRatio(pip_aspect_ratio_);
  const double scale =
      (target != nullptr && ::IsWindow(target)) ? GetMonitorDpiScale(target)
                                                : 1.0;
  const LONG min_w =
      std::max<LONG>(1, static_cast<LONG>(std::llround(kMinPipLogicalWidth * scale)));
  const LONG min_h = std::max<LONG>(
      static_cast<LONG>(std::llround(120.0 * scale)),
      static_cast<LONG>(std::llround(min_w / ratio)));
  const LONG max_w = std::max<LONG>(
      min_w, static_cast<LONG>(std::llround(kMaxPipLogicalWidth * scale)));
  const LONG max_h = std::max<LONG>(
      min_h, static_cast<LONG>(std::llround(max_w / ratio)));
  info->ptMinTrackSize.x = min_w;
  info->ptMinTrackSize.y = min_h;
  info->ptMaxTrackSize.x = max_w;
  info->ptMaxTrackSize.y = max_h;
  return true;
}

void DesktopPlatformController::Shutdown(HWND hwnd) {
  ExitDesktopPip(hwnd);
  RestoreDisplayMode();
}
