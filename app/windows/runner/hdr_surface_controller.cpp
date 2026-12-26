#include "hdr_surface_controller.h"

#include <dxgi1_6.h>

#include <algorithm>

namespace {

constexpr DWORD kVideoHostWindowStyle =
    WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS | WS_DISABLED;

constexpr UINT kQualcommFourCc = 0x4D4F4351;  // 'QCOM'
constexpr UINT kQualcommPci = 0x5143;

}  // namespace

HdrSurfaceController::~HdrSurfaceController() { Detach(); }

HdrSurfaceController::AttachResult HdrSurfaceController::Attach(
    HWND parent_view, int width, int height) {
  Detach();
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
  // view, while Flutter's DComp visual renders all OSD/drawers above it.
  HWND child = ::CreateWindowExW(
      WS_EX_NOPARENTNOTIFY, L"STATIC", L"", kVideoHostWindowStyle, 0, 0, width,
      height, parent_view, nullptr, ::GetModuleHandleW(nullptr), nullptr);
  if (child == nullptr) {
    return res;
  }

  parent_view_ = parent_view;
  hwnd_ = child;
  has_custom_rect_ = false;

  res.supported = true;
  res.wid = reinterpret_cast<int64_t>(child);
  QueryDisplayAndGpuCaps(parent_view, &res.hdr_display_active,
                         &res.max_luminance_nits, &res.is_qualcomm_adreno);
  return res;
}

void HdrSurfaceController::SetRect(int left, int top, int width, int height) {
  if (hwnd_ == nullptr) return;
  has_custom_rect_ = true;
  ::SetWindowPos(hwnd_, nullptr, left, top, (std::max)(width, 1),
                 (std::max)(height, 1),
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
}

void HdrSurfaceController::OnParentResize(int width, int height) {
  if (hwnd_ == nullptr || has_custom_rect_) return;
  ::SetWindowPos(hwnd_, nullptr, 0, 0, (std::max)(width, 1),
                 (std::max)(height, 1),
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
}

void HdrSurfaceController::SetVisible(bool visible) {
  if (hwnd_ == nullptr) return;
  ::ShowWindow(hwnd_, visible ? SW_SHOWNA : SW_HIDE);
}

void HdrSurfaceController::Detach() {
  if (hwnd_ != nullptr) {
    HWND to_destroy = hwnd_;
    hwnd_ = nullptr;
    parent_view_ = nullptr;
    has_custom_rect_ = false;
    if (::IsWindow(to_destroy)) {
      ::DestroyWindow(to_destroy);
    }
  }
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
