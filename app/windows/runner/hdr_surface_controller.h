#ifndef RUNNER_HDR_SURFACE_CONTROLLER_H_
#define RUNNER_HDR_SURFACE_CONTROLLER_H_

#include <windows.h>

#include <cstdint>

// Manages a Win32 child HWND embedded inside Flutter's FlutterView HWND so
// libmpv (`vo=gpu-next`, `gpu-api=d3d11`, `target-colorspace-hint=yes`) can
// present true 10-bit PQ HDR & Dolby Vision swapchains directly underneath
// Flutter's topmost DirectComposition UI visual.
class HdrSurfaceController {
 public:
  struct AttachResult {
    bool supported = false;
    int64_t wid = 0;
    bool hdr_display_active = false;
    double max_luminance_nits = 0.0;
    bool is_qualcomm_adreno = false;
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

  bool IsAttached() const { return hwnd_ != nullptr; }

 private:
  void QueryDisplayAndGpuCaps(HWND ref_hwnd, bool* hdr_active,
                              double* max_nits, bool* is_adreno) const;

  HWND parent_view_ = nullptr;
  HWND hwnd_ = nullptr;
  bool has_custom_rect_ = false;
};

#endif  // RUNNER_HDR_SURFACE_CONTROLLER_H_
