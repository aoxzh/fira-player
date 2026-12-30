#include "hdr_surface_controller.h"

#include <dxgi1_6.h>

#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <cwchar>
#include <vector>

namespace {

constexpr DWORD kVideoHostWindowStyle =
    WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS | WS_DISABLED;

constexpr UINT kQualcommFourCc = 0x4D4F4351;  // 'QCOM'
constexpr UINT kQualcommPci = 0x5143;

// Win32 CCD DisplayConfig device info type values.
constexpr UINT32 kFiraDisplayConfigGetAdvancedColorInfo = 9;
constexpr UINT32 kFiraDisplayConfigSetAdvancedColorState = 10;
constexpr UINT32 kFiraDisplayConfigGetSdrWhiteLevel = 11;
constexpr UINT32 kFiraDisplayConfigGetAdvancedColorInfo2 = 15;
constexpr UINT32 kFiraDisplayConfigSetHdrState = 16;

// DISPLAYCONFIG_ADVANCED_COLOR_MODE values (Windows 11 24H2+).
constexpr UINT32 kFiraAdvancedColorModeSdr = 0;
constexpr UINT32 kFiraAdvancedColorModeWcg = 1;
constexpr UINT32 kFiraAdvancedColorModeHdr = 2;

// Bit masks for legacy DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO flags.
constexpr UINT32 kLegacyAdvColorSupported = 1u << 0;
constexpr UINT32 kLegacyAdvColorEnabled = 1u << 1;
constexpr UINT32 kLegacyWideColorEnforced = 1u << 2;
constexpr UINT32 kLegacyAdvColorForceDisabled = 1u << 3;

// Bit masks for Win11 24H2 DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO_2 flags.
constexpr UINT32 kAdvColor2HighDynamicRangeSupported = 1u << 4;

// ABI-compatible internal CCD structs (distinct names avoid collisions across
// older Windows SDKs and Windows 11 24H2 SDK 10.0.26100+).
struct FiraDisplayConfigGetAdvancedColorInfo2 {
  DISPLAYCONFIG_DEVICE_INFO_HEADER header;
  UINT32 flags;
  DISPLAYCONFIG_COLOR_ENCODING colorEncoding;
  UINT32 bitsPerColorChannel;
  UINT32 activeColorMode;
};

struct FiraDisplayConfigSetHdrState {
  DISPLAYCONFIG_DEVICE_INFO_HEADER header;
  UINT32 enableHdr;
};

struct FiraDisplayConfigGetAdvancedColorInfo {
  DISPLAYCONFIG_DEVICE_INFO_HEADER header;
  UINT32 flags;
  DISPLAYCONFIG_COLOR_ENCODING colorEncoding;
  UINT32 bitsPerColorChannel;
};

struct FiraDisplayConfigSetAdvancedColorState {
  DISPLAYCONFIG_DEVICE_INFO_HEADER header;
  UINT32 enableAdvancedColor;
};

struct FiraDisplayConfigSdrWhiteLevel {
  DISPLAYCONFIG_DEVICE_INFO_HEADER header;
  ULONG sdrWhiteLevel;
};

static_assert(sizeof(FiraDisplayConfigGetAdvancedColorInfo2) == 36,
              "Unexpected ABI size for FiraDisplayConfigGetAdvancedColorInfo2");
static_assert(sizeof(FiraDisplayConfigSetHdrState) == 24,
              "Unexpected ABI size for FiraDisplayConfigSetHdrState");
static_assert(sizeof(FiraDisplayConfigGetAdvancedColorInfo) == 32,
              "Unexpected ABI size for FiraDisplayConfigGetAdvancedColorInfo");
static_assert(sizeof(FiraDisplayConfigSetAdvancedColorState) == 24,
              "Unexpected ABI size for FiraDisplayConfigSetAdvancedColorState");
static_assert(sizeof(FiraDisplayConfigSdrWhiteLevel) == 24,
              "Unexpected ABI size for FiraDisplayConfigSdrWhiteLevel");

struct ResolvedTarget {
  bool found = false;
  LUID adapter_id{};
  UINT32 target_id = 0;
};

bool IsUnsupportedInfoTypeStatus(LONG status) {
  return status == ERROR_INVALID_PARAMETER || status == ERROR_NOT_SUPPORTED;
}

std::wstring GetMonitorDeviceName(HWND hwnd) {
  if (hwnd == nullptr || !::IsWindow(hwnd)) return {};
  HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  if (monitor == nullptr) return {};
  MONITORINFOEXW mon_info{};
  mon_info.cbSize = sizeof(mon_info);
  if (!::GetMonitorInfoW(monitor, &mon_info)) return {};
  return std::wstring(mon_info.szDevice);
}

// Always re-query active CCD paths because Windows 11 24H2 rejects stale
// adapter/target identifiers after topology or mode transitions.
ResolvedTarget ResolveActiveTargetForDevice(const std::wstring& device_name) {
  ResolvedTarget result;
  if (device_name.empty()) return result;

  std::vector<DISPLAYCONFIG_PATH_INFO> paths;
  std::vector<DISPLAYCONFIG_MODE_INFO> modes;
  LONG status = ERROR_INSUFFICIENT_BUFFER;

  for (int attempt = 0; attempt < 3; ++attempt) {
    UINT32 num_paths = 0;
    UINT32 num_modes = 0;
    status = ::GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &num_paths,
                                           &num_modes);
    if (status != ERROR_SUCCESS || num_paths == 0) {
      return result;
    }
    paths.resize(num_paths);
    modes.resize(num_modes);
    status = ::QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &num_paths,
                                  paths.data(), &num_modes, modes.data(),
                                  nullptr);
    if (status == ERROR_SUCCESS) {
      paths.resize(num_paths);
      modes.resize(num_modes);
      break;
    }
    if (status != ERROR_INSUFFICIENT_BUFFER) {
      return result;
    }
  }
  if (status != ERROR_SUCCESS) return result;

  for (const auto& path : paths) {
    DISPLAYCONFIG_SOURCE_DEVICE_NAME source_name{};
    source_name.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
    source_name.header.size = sizeof(source_name);
    source_name.header.adapterId = path.sourceInfo.adapterId;
    source_name.header.id = path.sourceInfo.id;
    if (::DisplayConfigGetDeviceInfo(&source_name.header) != ERROR_SUCCESS) {
      continue;
    }
    if (std::wcscmp(source_name.viewGdiDeviceName, device_name.c_str()) == 0) {
      result.found = true;
      result.adapter_id = path.targetInfo.adapterId;
      result.target_id = path.targetInfo.id;
      return result;
    }
  }
  return result;
}

double QueryTargetSdrWhiteNits(const ResolvedTarget& target) {
  if (!target.found) return 0.0;
  FiraDisplayConfigSdrWhiteLevel white_level{};
  white_level.header.type =
      static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(
          kFiraDisplayConfigGetSdrWhiteLevel);
  white_level.header.size = sizeof(white_level);
  white_level.header.adapterId = target.adapter_id;
  white_level.header.id = target.target_id;
  if (::DisplayConfigGetDeviceInfo(&white_level.header) != ERROR_SUCCESS) {
    return 0.0;
  }
  if (white_level.sdrWhiteLevel == 0) return 0.0;
  return (static_cast<double>(white_level.sdrWhiteLevel) / 1000.0) * 80.0;
}

bool QueryTargetColorState(const ResolvedTarget& target, bool* supported,
                           bool* active, bool* acm_active) {
  *supported = false;
  *active = false;
  *acm_active = false;
  if (!target.found) return false;

  // Prefer Win11 24H2 ACM-safe query (type 15).
  FiraDisplayConfigGetAdvancedColorInfo2 info2{};
  info2.header.type = static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(
      kFiraDisplayConfigGetAdvancedColorInfo2);
  info2.header.size = sizeof(info2);
  info2.header.adapterId = target.adapter_id;
  info2.header.id = target.target_id;
  LONG status2 = ::DisplayConfigGetDeviceInfo(&info2.header);
  if (status2 == ERROR_SUCCESS) {
    *supported = (info2.flags & kAdvColor2HighDynamicRangeSupported) != 0;
    *active = info2.activeColorMode == kFiraAdvancedColorModeHdr;
    *acm_active = info2.activeColorMode == kFiraAdvancedColorModeWcg;
    return true;
  }
  if (!IsUnsupportedInfoTypeStatus(status2)) {
    return false;
  }

  // Fallback for Windows 10 / Windows 11 < 24H2 (type 9).
  FiraDisplayConfigGetAdvancedColorInfo info{};
  info.header.type = static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(
      kFiraDisplayConfigGetAdvancedColorInfo);
  info.header.size = sizeof(info);
  info.header.adapterId = target.adapter_id;
  info.header.id = target.target_id;
  if (::DisplayConfigGetDeviceInfo(&info.header) != ERROR_SUCCESS) {
    return false;
  }
  const bool adv_supported = (info.flags & kLegacyAdvColorSupported) != 0;
  const bool force_disabled = (info.flags & kLegacyAdvColorForceDisabled) != 0;
  const bool adv_enabled = (info.flags & kLegacyAdvColorEnabled) != 0;
  const bool wide_enforced = (info.flags & kLegacyWideColorEnforced) != 0;
  *supported = adv_supported && !force_disabled;
  *active = adv_enabled;
  *acm_active = !adv_enabled && wide_enforced;
  return true;
}

LONG SetTargetHdrState(const ResolvedTarget& target, bool enable,
                       std::string* strategy) {
  *strategy = "set_failed";
  if (!target.found) {
    *strategy = "target_not_found";
    return ERROR_NOT_FOUND;
  }

  // Prefer Win11 24H2 SET_HDR_STATE (type 16) so WCG/ACM is left untouched.
  FiraDisplayConfigSetHdrState set_hdr{};
  set_hdr.header.type =
      static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(kFiraDisplayConfigSetHdrState);
  set_hdr.header.size = sizeof(set_hdr);
  set_hdr.header.adapterId = target.adapter_id;
  set_hdr.header.id = target.target_id;
  set_hdr.enableHdr = enable ? 1u : 0u;
  LONG status2 = ::DisplayConfigSetDeviceInfo(&set_hdr.header);
  if (status2 == ERROR_SUCCESS) {
    *strategy = "set_hdr_state_v2";
    return ERROR_SUCCESS;
  }
  if (!IsUnsupportedInfoTypeStatus(status2)) {
    return status2;
  }

  // Fallback for Windows 10 / Windows 11 < 24H2 (type 10).
  FiraDisplayConfigSetAdvancedColorState set_adv{};
  set_adv.header.type = static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(
      kFiraDisplayConfigSetAdvancedColorState);
  set_adv.header.size = sizeof(set_adv);
  set_adv.header.adapterId = target.adapter_id;
  set_adv.header.id = target.target_id;
  set_adv.enableAdvancedColor = enable ? 1u : 0u;
  LONG status1 = ::DisplayConfigSetDeviceInfo(&set_adv.header);
  if (status1 == ERROR_SUCCESS) {
    *strategy = "set_advanced_color_legacy";
  }
  return status1;
}

// Process-global POD/atomic Auto-HDR restore safety net.
// Never allocates heap memory and never dereferences any HdrSurfaceController
// instance so it remains safe inside atexit() and SetUnhandledExceptionFilter().
std::atomic<bool> g_emergency_hdr_armed{false};
std::atomic<DWORD> g_emergency_adapter_low{0};
std::atomic<LONG> g_emergency_adapter_high{0};
std::atomic<UINT32> g_emergency_target_id{0};
std::atomic<bool> g_emergency_hooks_installed{false};
std::atomic<LPTOP_LEVEL_EXCEPTION_FILTER> g_previous_exception_filter{nullptr};

bool DisableTargetHdrNoAlloc(LUID adapter_id, UINT32 target_id) noexcept {
  FiraDisplayConfigSetHdrState set_hdr{};
  set_hdr.header.type = static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(
      kFiraDisplayConfigSetHdrState);
  set_hdr.header.size = sizeof(set_hdr);
  set_hdr.header.adapterId = adapter_id;
  set_hdr.header.id = target_id;
  set_hdr.enableHdr = 0u;
  const LONG status2 = ::DisplayConfigSetDeviceInfo(&set_hdr.header);
  if (status2 == ERROR_SUCCESS) {
    return true;
  }
  if (!IsUnsupportedInfoTypeStatus(status2)) {
    return false;
  }

  FiraDisplayConfigSetAdvancedColorState set_adv{};
  set_adv.header.type = static_cast<DISPLAYCONFIG_DEVICE_INFO_TYPE>(
      kFiraDisplayConfigSetAdvancedColorState);
  set_adv.header.size = sizeof(set_adv);
  set_adv.header.adapterId = adapter_id;
  set_adv.header.id = target_id;
  set_adv.enableAdvancedColor = 0u;
  return ::DisplayConfigSetDeviceInfo(&set_adv.header) == ERROR_SUCCESS;
}

bool RestoreEmergencyWindowsHdrPod() noexcept {
  if (!g_emergency_hdr_armed.exchange(false, std::memory_order_acq_rel)) {
    return false;
  }
  LUID adapter_id{};
  adapter_id.LowPart = g_emergency_adapter_low.load(std::memory_order_relaxed);
  adapter_id.HighPart =
      g_emergency_adapter_high.load(std::memory_order_relaxed);
  const UINT32 target_id =
      g_emergency_target_id.load(std::memory_order_relaxed);
  return DisableTargetHdrNoAlloc(adapter_id, target_id);
}

void EmergencyHdrRestoreAtExit() {
  RestoreEmergencyWindowsHdrPod();
}

LONG WINAPI EmergencyHdrUnhandledExceptionFilter(
    EXCEPTION_POINTERS* exception_info) {
  RestoreEmergencyWindowsHdrPod();
  LPTOP_LEVEL_EXCEPTION_FILTER prev =
      g_previous_exception_filter.load(std::memory_order_acquire);
  if (prev != nullptr && prev != &EmergencyHdrUnhandledExceptionFilter) {
    return prev(exception_info);
  }
  return EXCEPTION_CONTINUE_SEARCH;
}

void InstallEmergencyHdrRestoreHooksOnce() noexcept {
  bool expected = false;
  if (!g_emergency_hooks_installed.compare_exchange_strong(
          expected, true, std::memory_order_acq_rel)) {
    return;
  }
  std::atexit(&EmergencyHdrRestoreAtExit);
  LPTOP_LEVEL_EXCEPTION_FILTER prev =
      ::SetUnhandledExceptionFilter(&EmergencyHdrUnhandledExceptionFilter);
  g_previous_exception_filter.store(prev, std::memory_order_release);
}

void ArmEmergencyHdrRestore(const ResolvedTarget& target) noexcept {
  InstallEmergencyHdrRestoreHooksOnce();
  // Disarm while publishing POD target coordinates, then release-publish armed.
  g_emergency_hdr_armed.store(false, std::memory_order_release);
  g_emergency_adapter_low.store(target.adapter_id.LowPart,
                                std::memory_order_relaxed);
  g_emergency_adapter_high.store(target.adapter_id.HighPart,
                                 std::memory_order_relaxed);
  g_emergency_target_id.store(target.target_id, std::memory_order_relaxed);
  g_emergency_hdr_armed.store(true, std::memory_order_release);
}

void DisarmEmergencyHdrRestore() noexcept {
  g_emergency_hdr_armed.store(false, std::memory_order_release);
}

}  // namespace

HdrSurfaceController::~HdrSurfaceController() {
  RestoreWindowsHdr();
  Detach();
}

HdrSurfaceController::AttachResult HdrSurfaceController::Attach(
    HWND parent_view, int width, int height) {
  // Re-attaching destroys the previous child HWND without tearing down an
  // active HDR toggle owned by this controller on the same window.
  if (hwnd_ != nullptr) {
    HWND to_destroy = hwnd_;
    hwnd_ = nullptr;
    parent_view_ = nullptr;
    visible_ = true;
    collapsed_by_insets_ = false;
    has_custom_rect_ = false;
    has_insets_ = false;
    inset_left_ = 0;
    inset_top_ = 0;
    inset_right_ = 0;
    inset_bottom_ = 0;
    if (::IsWindow(to_destroy)) {
      ::DestroyWindow(to_destroy);
    }
  }
  AttachResult res;
  if (parent_view == nullptr || !::IsWindow(parent_view)) {
    return res;
  }

  RECT parent_rect{};
  if (::GetClientRect(parent_view, &parent_rect)) {
    int pw = parent_rect.right - parent_rect.left;
    int ph = parent_rect.bottom - parent_rect.top;
    if (pw > 0 && ph > 0) {
      width = pw;
      height = ph;
    }
  }
  width = (std::max)(width, 1);
  height = (std::max)(height, 1);

  // WS_DISABLED ensures mouse, touch, wheel, and pen hit-testing pass directly
  // through this child window (and mpv's inner thread window) to Flutter's
  // view. Stock Flutter on Windows paints an opaque surface, so callers shrink
  // this HWND with SetInsets/SetRect for docked bars/drawers or hide it with
  // SetVisible(false) when showing full-window Flutter overlays.
  HWND child = ::CreateWindowExW(
      WS_EX_NOPARENTNOTIFY, L"STATIC", L"", kVideoHostWindowStyle, 0, 0, width,
      height, parent_view, nullptr, ::GetModuleHandleW(nullptr), nullptr);
  if (child == nullptr) {
    return res;
  }

  parent_view_ = parent_view;
  hwnd_ = child;
  visible_ = true;
  collapsed_by_insets_ = false;
  has_custom_rect_ = false;
  has_insets_ = false;
  inset_left_ = 0;
  inset_top_ = 0;
  inset_right_ = 0;
  inset_bottom_ = 0;

  res.supported = true;
  res.wid = reinterpret_cast<int64_t>(child);
  bool dxgi_hdr_active = false;
  QueryDisplayAndGpuCaps(parent_view, &dxgi_hdr_active,
                         &res.max_luminance_nits, &res.is_qualcomm_adreno);
  HdrCapability cap = QueryWindowsHdrCapability(parent_view);
  res.hdr_supported = cap.supported;
  res.acm_active = cap.acm_active;
  res.sdr_white_nits = cap.sdr_white_nits;
  res.hdr_display_active =
      cap.supported || cap.active || cap.acm_active ? cap.active
                                                    : dxgi_hdr_active;
  return res;
}

void HdrSurfaceController::SetRect(int left, int top, int width, int height) {
  if (hwnd_ == nullptr) return;
  has_insets_ = false;
  inset_left_ = 0;
  inset_top_ = 0;
  inset_right_ = 0;
  inset_bottom_ = 0;
  has_custom_rect_ = true;
  ::SetWindowPos(hwnd_, nullptr, left, top, (std::max)(width, 1),
                 (std::max)(height, 1),
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
  if (collapsed_by_insets_) {
    collapsed_by_insets_ = false;
    UpdateWindowVisibility();
  }
}

void HdrSurfaceController::SetInsets(int left, int top, int right, int bottom) {
  inset_left_ = (std::max)(left, 0);
  inset_top_ = (std::max)(top, 0);
  inset_right_ = (std::max)(right, 0);
  inset_bottom_ = (std::max)(bottom, 0);
  has_insets_ = true;
  has_custom_rect_ = false;
  if (hwnd_ == nullptr || parent_view_ == nullptr || !::IsWindow(parent_view_)) {
    return;
  }
  RECT parent_rect{};
  if (::GetClientRect(parent_view_, &parent_rect)) {
    const int pw = parent_rect.right - parent_rect.left;
    const int ph = parent_rect.bottom - parent_rect.top;
    if (pw > 0 && ph > 0) {
      ApplyInsetsToWindow(pw, ph);
    }
  }
}

void HdrSurfaceController::ClearInsets() {
  has_insets_ = false;
  inset_left_ = 0;
  inset_top_ = 0;
  inset_right_ = 0;
  inset_bottom_ = 0;
  has_custom_rect_ = false;
  const bool was_collapsed = collapsed_by_insets_;
  collapsed_by_insets_ = false;
  if (hwnd_ == nullptr || parent_view_ == nullptr || !::IsWindow(parent_view_)) {
    return;
  }
  RECT parent_rect{};
  if (::GetClientRect(parent_view_, &parent_rect)) {
    const int pw = parent_rect.right - parent_rect.left;
    const int ph = parent_rect.bottom - parent_rect.top;
    if (pw > 0 && ph > 0) {
      OnParentResize(pw, ph);
    }
  }
  if (was_collapsed) {
    UpdateWindowVisibility();
  }
}

void HdrSurfaceController::UpdateWindowVisibility() {
  if (hwnd_ == nullptr) return;
  const bool should_show = visible_ && !collapsed_by_insets_;
  ::ShowWindow(hwnd_, should_show ? SW_SHOWNA : SW_HIDE);
}

void HdrSurfaceController::ApplyInsetsToWindow(int parent_width,
                                               int parent_height) {
  if (hwnd_ == nullptr || !has_insets_) return;
  const int target_w = parent_width - inset_left_ - inset_right_;
  const int target_h = parent_height - inset_top_ - inset_bottom_;
  if (target_w <= 0 || target_h <= 0) {
    if (!collapsed_by_insets_) {
      collapsed_by_insets_ = true;
      UpdateWindowVisibility();
    }
    return;
  }
  ::SetWindowPos(hwnd_, nullptr, inset_left_, inset_top_, target_w, target_h,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
  if (collapsed_by_insets_) {
    collapsed_by_insets_ = false;
    UpdateWindowVisibility();
  }
}

void HdrSurfaceController::OnParentResize(int width, int height) {
  if (hwnd_ == nullptr) return;
  if (width <= 0 || height <= 0) return;
  if (has_insets_) {
    ApplyInsetsToWindow(width, height);
    return;
  }
  if (has_custom_rect_) return;
  ::SetWindowPos(hwnd_, nullptr, 0, 0, width, height,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
}

void HdrSurfaceController::SetVisible(bool visible) {
  visible_ = visible;
  if (hwnd_ == nullptr) return;
  UpdateWindowVisibility();
}

void HdrSurfaceController::Detach() {
  if (hwnd_ != nullptr) {
    HWND to_destroy = hwnd_;
    hwnd_ = nullptr;
    parent_view_ = nullptr;
    visible_ = true;
    collapsed_by_insets_ = false;
    has_custom_rect_ = false;
    has_insets_ = false;
    inset_left_ = 0;
    inset_top_ = 0;
    inset_right_ = 0;
    inset_bottom_ = 0;
    if (::IsWindow(to_destroy)) {
      ::DestroyWindow(to_destroy);
    }
  }
  RestoreWindowsHdr();
}

HdrSurfaceController::HdrCapability
HdrSurfaceController::QueryWindowsHdrCapability(HWND hwnd) const {
  HdrCapability cap;
  if (hwnd == nullptr || !::IsWindow(hwnd)) {
    return cap;
  }

  const std::wstring device_name = GetMonitorDeviceName(hwnd);
  const ResolvedTarget target = ResolveActiveTargetForDevice(device_name);
  bool ccd_ok = false;
  if (target.found) {
    ccd_ok = QueryTargetColorState(target, &cap.supported, &cap.active,
                                   &cap.acm_active);
    cap.sdr_white_nits = QueryTargetSdrWhiteNits(target);
  }

  bool dxgi_hdr_active = false;
  bool unused_adreno = false;
  QueryDisplayAndGpuCaps(hwnd, &dxgi_hdr_active, &cap.max_luminance_nits,
                         &unused_adreno);
  if (!ccd_ok) {
    cap.active = dxgi_hdr_active;
  }
  return cap;
}

HdrSurfaceController::HdrToggleResult HdrSurfaceController::SetWindowsHdr(
    HWND hwnd, bool enable) {
  HdrToggleResult result;
  if (!enable) {
    const bool had_ownership = we_enabled_hdr_;
    const bool restored = RestoreWindowsHdr();
    const HdrCapability after = QueryWindowsHdrCapability(hwnd);
    result.ok = had_ownership ? restored : true;
    result.active = after.active;
    result.changed = had_ownership && restored;
    result.strategy = had_ownership ? (restored ? "restored" : "restore_failed")
                                    : "not_owned";
    result.sdr_white_nits = after.sdr_white_nits;
    return result;
  }

  if (hwnd == nullptr || !::IsWindow(hwnd)) {
    result.strategy = "invalid_window";
    return result;
  }

  const std::wstring device_name = GetMonitorDeviceName(hwnd);
  if (device_name.empty()) {
    result.strategy = "monitor_unavailable";
    return result;
  }

  const HdrCapability cap = QueryWindowsHdrCapability(hwnd);
  result.sdr_white_nits = cap.sdr_white_nits;
  if (!cap.supported) {
    result.strategy = "unsupported";
    return result;
  }
  if (cap.active) {
    // Do NOT take ownership when HDR was already enabled by the user.
    result.ok = true;
    result.active = true;
    result.changed = false;
    result.strategy = "already_active";
    return result;
  }

  // If the window moved to another monitor while we owned HDR, restore first.
  if (we_enabled_hdr_ && !saved_device_name_.empty() &&
      saved_device_name_ != device_name) {
    RestoreWindowsHdr();
  }

  const ResolvedTarget target = ResolveActiveTargetForDevice(device_name);
  if (!target.found) {
    result.strategy = "target_not_found";
    return result;
  }

  std::string strategy;
  const LONG status = SetTargetHdrState(target, true, &strategy);
  result.strategy = strategy;
  if (status != ERROR_SUCCESS) {
    result.ok = false;
    result.active = false;
    result.changed = false;
    return result;
  }

  we_enabled_hdr_ = true;
  saved_device_name_ = device_name;
  result.ok = true;
  result.active = true;
  result.changed = true;
  const ResolvedTarget refreshed_target =
      ResolveActiveTargetForDevice(device_name);
  ArmEmergencyHdrRestore(refreshed_target.found ? refreshed_target : target);
  const double updated_white = QueryTargetSdrWhiteNits(refreshed_target);
  if (updated_white > 0.0) {
    result.sdr_white_nits = updated_white;
  }
  return result;
}

bool HdrSurfaceController::RestoreWindowsHdr() {
  if (!we_enabled_hdr_) return false;
  const std::wstring device_name = saved_device_name_;
  we_enabled_hdr_ = false;
  saved_device_name_.clear();
  DisarmEmergencyHdrRestore();

  const ResolvedTarget target = ResolveActiveTargetForDevice(device_name);
  if (!target.found) {
    LUID fallback_adapter{};
    fallback_adapter.LowPart =
        g_emergency_adapter_low.load(std::memory_order_relaxed);
    fallback_adapter.HighPart =
        g_emergency_adapter_high.load(std::memory_order_relaxed);
    const UINT32 fallback_target =
        g_emergency_target_id.load(std::memory_order_relaxed);
    if (fallback_target != 0 || fallback_adapter.LowPart != 0 ||
        fallback_adapter.HighPart != 0) {
      return DisableTargetHdrNoAlloc(fallback_adapter, fallback_target);
    }
    return false;
  }
  std::string strategy;
  return SetTargetHdrState(target, false, &strategy) == ERROR_SUCCESS;
}

void HdrSurfaceController::QueryDisplayAndGpuCaps(HWND ref_hwnd,
                                                  bool* hdr_active,
                                                  double* max_nits,
                                                  bool* is_adreno) const {
  *hdr_active = false;
  *max_nits = 0.0;
  *is_adreno = false;

  HMONITOR target_mon =
      ::MonitorFromWindow(ref_hwnd, MONITOR_DEFAULTTONEAREST);

  IDXGIFactory1* factory = nullptr;
  if (FAILED(::CreateDXGIFactory1(IID_PPV_ARGS(&factory))) || !factory) {
    return;
  }

  IDXGIAdapter1* adapter = nullptr;
  for (UINT i = 0; SUCCEEDED(factory->EnumAdapters1(i, &adapter)); ++i) {
    DXGI_ADAPTER_DESC1 desc{};
    if (SUCCEEDED(adapter->GetDesc1(&desc))) {
      if (desc.VendorId == kQualcommFourCc || desc.VendorId == kQualcommPci) {
        *is_adreno = true;
      }
    }

    IDXGIOutput* output = nullptr;
    for (UINT j = 0; SUCCEEDED(adapter->EnumOutputs(j, &output)); ++j) {
      IDXGIOutput6* output6 = nullptr;
      if (SUCCEEDED(output->QueryInterface(IID_PPV_ARGS(&output6))) &&
          output6) {
        DXGI_OUTPUT_DESC1 odesc{};
        if (SUCCEEDED(output6->GetDesc1(&odesc))) {
          if (target_mon == nullptr || odesc.Monitor == target_mon) {
            if (odesc.ColorSpace ==
                DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020) {
              *hdr_active = true;
            }
            if (odesc.MaxLuminance > *max_nits) {
              *max_nits = static_cast<double>(odesc.MaxLuminance);
            }
          }
        }
        output6->Release();
      }
      output->Release();
    }
    adapter->Release();
  }
  factory->Release();
}
