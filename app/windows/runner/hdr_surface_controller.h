#ifndef RUNNER_HDR_SURFACE_CONTROLLER_H_
#define RUNNER_HDR_SURFACE_CONTROLLER_H_

#include <windows.h>

#include <cstdint>
#include <string>

// Manages a Win32 child HWND embedded inside Flutter's FlutterView HWND so
// libmpv (`vo=gpu-next`, `gpu-api=d3d11`, `target-colorspace-hint=yes`) can
// present true 10-bit PQ HDR & Dolby Vision swapchains directly underneath
// Flutter's topmost DirectComposition UI visual. Also owns per-monitor Windows
// CCD (`DisplayConfig`) HDR capability queries, Win11 24H2 ACM-safe HDR toggle,
// SDR white-level readout, and guaranteed restore on teardown.
class HdrSurfaceController {
 public:
  struct AttachResult {
    bool supported = false;
    int64_t wid = 0;
    bool hdr_display_active = false;
    bool hdr_supported = false;
    bool acm_active = false;
    double sdr_white_nits = 0.0;
    double max_luminance_nits = 0.0;
    bool is_qualcomm_adreno = false;
  };

  struct HdrCapability {
    bool supported = false;
    bool active = false;
    bool acm_active = false;
    double sdr_white_nits = 0.0;
    double max_luminance_nits = 0.0;
  };

  struct HdrToggleResult {
    bool ok = false;
    bool active = false;
    bool changed = false;
    std::string strategy;
    double sdr_white_nits = 0.0;
  };

  HdrSurfaceController() = default;
  ~HdrSurfaceController();

  HdrSurfaceController(const HdrSurfaceController&) = delete;
  HdrSurfaceController& operator=(const HdrSurfaceController&) = delete;

  AttachResult Attach(HWND parent_view, int width, int height);
  void SetRect(int left, int top, int width, int height);
  void OnParentResize(int width, int height);
  void SetVisible(bool visible);
  void Detach();

  HdrCapability QueryWindowsHdrCapability(HWND hwnd) const;
  HdrToggleResult SetWindowsHdr(HWND hwnd, bool enable);
  bool RestoreWindowsHdr();

  bool IsAttached() const { return hwnd_ != nullptr; }
  bool DidEnableWindowsHdr() const { return we_enabled_hdr_; }

 private:
  void QueryDisplayAndGpuCaps(HWND ref_hwnd, bool* hdr_active,
                              double* max_nits, bool* is_adreno) const;

  HWND parent_view_ = nullptr;
  HWND hwnd_ = nullptr;
  bool has_custom_rect_ = false;
  bool we_enabled_hdr_ = false;
  std::wstring saved_device_name_;
};

#endif  // RUNNER_HDR_SURFACE_CONTROLLER_H_
