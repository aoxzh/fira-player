#ifndef RUNNER_WAYLAND_HDR_SURFACE_CONTROLLER_H_
#define RUNNER_WAYLAND_HDR_SURFACE_CONTROLLER_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <cstdint>
#include <string>

#if defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)
#include <condition_variable>
#include <mutex>
#include <thread>
#include <vector>

struct wl_compositor;
struct wl_display;
struct wl_egl_window;
struct wl_event_queue;
struct wl_registry;
struct wl_subcompositor;
struct wl_subsurface;
struct wl_surface;
struct wp_color_manager_v1;
struct wp_color_management_surface_v1;
struct wp_color_management_surface_feedback_v1;
struct mpv_handle;
struct mpv_render_context;
#endif  // defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)

// Native Linux Wayland HDR10 (`wp_color_management_v1` + 10-bit/FP16 EGL +
// `wl_subsurface` + dynamic `libmpv` `mpv_render_context`) controller for
// `dev.fira.player/native_hdr_surface`.
//
// - On X11 or Wayland compositors without `wp_color_management_v1` / 10-bit+
//   EGL configs, cleanly reports `supported: false` so Dart stays on Tier 1
//   `libmpvTexture` with zero crashes or black screens.
// - On Wayland with `wp_color_management_v1`, mounts a desynchronized
//   `wl_subsurface` below the GTK/Flutter parent surface with an empty input
//   region and switches `FlView` background to transparent so Flutter 3.50's
//   RGBA8888 `FlViewRendererSubsurface` composites OSD/drawers directly on top.
// - Strictly C++14 and warning-free under `-Wall -Werror`.
class WaylandHdrSurfaceController {
 public:
  WaylandHdrSurfaceController(GtkWindow* window,
                              FlView* view,
                              FlBinaryMessenger* messenger);
  ~WaylandHdrSurfaceController();

  WaylandHdrSurfaceController(const WaylandHdrSurfaceController&) = delete;
  WaylandHdrSurfaceController& operator=(const WaylandHdrSurfaceController&) =
      delete;

  // Full synchronous teardown safe to call from `shutdown`, `dispose`, and
  // destructor.
  void Shutdown();

 private:
  static void OnMethodCall(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data);
  static void OnWindowDestroy(GtkWidget* widget, gpointer user_data);
  void HandleMethodCall(FlMethodCall* method_call);

  FlValue* QueryHdrCapability();
  FlValue* Attach(FlValue* args);
  bool ConfigureHdrOutput(FlValue* args);
  void SetRect(FlValue* args);
  void SetVisible(bool visible);
  void Detach();

  void SetTransparentBackdrop(bool transparent);

  GtkWindow* window_ = nullptr;
  FlView* view_ = nullptr;
  FlMethodChannel* channel_ = nullptr;
  gulong window_destroy_handler_id_ = 0;
  bool shutdown_done_ = false;
  bool transparent_backdrop_active_ = false;

#if defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)
  struct HdrCapability {
    bool is_wayland = false;
    bool supported = false;
    bool active = false;
    double sdr_white_nits = 0.0;
    double max_luminance_nits = 0.0;
    int bit_depth = 0;
  };

  struct ColorManagerCaps {
    bool supports_parametric = false;
    bool supports_set_luminances = false;
    bool supports_display_primaries = false;
    bool supports_scrgb = false;
    bool supports_perceptual = false;
    bool supports_relative = false;
    bool supports_bt2020 = false;
    bool supports_display_p3 = false;
    bool supports_dci_p3 = false;
    bool supports_srgb_prim = false;
    bool supports_pq = false;
    bool supports_hlg = false;
    bool supports_bt1886 = false;
    bool supports_srgb_tf = false;
    bool done = false;
    uint32_t chosen_intent = 0;
    bool has_any_intent = false;
  };

  struct DynamicMpvRenderApi {
    using CreateFn = int (*)(mpv_render_context**, mpv_handle*, void*);
    using SetUpdateCbFn = void (*)(mpv_render_context*, void (*)(void*), void*);
    using UpdateFn = uint64_t (*)(mpv_render_context*);
    using RenderFn = int (*)(mpv_render_context*, void*);
    using ReportSwapFn = void (*)(mpv_render_context*);
    using FreeFn = void (*)(mpv_render_context*);

    void* lib_handle = nullptr;
    bool owns_lib_handle = false;
    CreateFn create = nullptr;
    SetUpdateCbFn set_update_callback = nullptr;
    UpdateFn update = nullptr;
    RenderFn render = nullptr;
    ReportSwapFn report_swap = nullptr;
    FreeFn free_ctx = nullptr;

    bool Load(const std::string& libmpv_path);
    void Unload();
  };

  // GTK signal callbacks (main thread).
  static void OnViewSizeAllocate(GtkWidget* widget,
                                 GtkAllocation* allocation,
                                 gpointer user_data);
  static void OnViewScaleFactorChanged(GObject* object,
                                       GParamSpec* pspec,
                                       gpointer user_data);
  static gboolean OnWindowMapEvent(GtkWidget* widget,
                                   GdkEvent* event,
                                   gpointer user_data);
  static gboolean OnPreferredChangedIdle(gpointer user_data);

  // Wayland feedback listener callbacks (dispatched on GDK main loop).
  static void OnFeedbackPreferredChanged(
      void* data,
      struct wp_color_management_surface_feedback_v1* feedback,
      uint32_t identity);
  static void OnFeedbackPreferredChanged2(
      void* data,
      struct wp_color_management_surface_feedback_v1* feedback,
      uint32_t identity_hi,
      uint32_t identity_lo);

  // libmpv wakeup callback (called from mpv internal thread).
  static void OnMpvRenderUpdate(void* ctx);

  HdrCapability ProbeCapability() const;
  bool QueryPreferredInfoOnSurface(
      struct wl_display* wl_dpy,
      struct wp_color_manager_v1* cm,
      bool supports_parametric,
      struct wl_surface* surface,
      bool* hdr_active,
      double* max_luminance_nits,
      double* sdr_white_nits) const;
  bool ApplyColorDescription(bool enabled,
                             const std::string& primaries,
                             const std::string& transfer,
                             double max_luminance_nits,
                             uint32_t max_cll,
                             uint32_t max_fall);
  void SyncSurfaceGeometryFromView();
  void CheckParentSurfaceReplaced();
  void RecreateSubsurfaceForParent(struct wl_surface* new_parent,
                                   uint32_t new_parent_id);
  void CreateFeedbackForParent(struct wl_surface* parent_surface);
  void EmitCapabilityChanged(const HdrCapability& cap);

  // Dedicated GL render thread entry point and helpers.
  void RenderThreadMain(mpv_handle* handle,
                        int initial_width,
                        int initial_height,
                        int initial_scale,
                        uint32_t compositor_version,
                        bool* init_ok,
                        int* out_bit_depth,
                        std::mutex* init_mutex,
                        std::condition_variable* init_cv,
                        bool* init_done);

  void DisconnectGtkSignals();
  void TeardownWaylandObjects();

  bool attached_ = false;
  DynamicMpvRenderApi mpv_api_;

  struct wl_display* wl_display_ = nullptr;
  struct wl_event_queue* cm_queue_ = nullptr;
  struct wl_registry* registry_ = nullptr;
  struct wl_compositor* compositor_ = nullptr;
  struct wl_subcompositor* subcompositor_ = nullptr;
  struct wp_color_manager_v1* color_manager_ = nullptr;
  uint32_t cm_version_ = 0;
  ColorManagerCaps cm_caps_;

  struct wl_surface* parent_surface_ = nullptr;
  uint32_t parent_surface_id_ = 0;
  struct wl_surface* video_surface_ = nullptr;
  struct wl_subsurface* video_subsurface_ = nullptr;
  struct wp_color_management_surface_v1* color_surface_ = nullptr;
  struct wp_color_management_surface_feedback_v1* color_surface_feedback_ =
      nullptr;
  struct wl_egl_window* egl_window_ = nullptr;

  gulong size_allocate_handler_id_ = 0;
  gulong scale_factor_handler_id_ = 0;
  gulong map_event_handler_id_ = 0;
  guint preferred_changed_idle_id_ = 0;

  bool has_custom_rect_ = false;
  int custom_left_px_ = 0;
  int custom_top_px_ = 0;
  int custom_width_px_ = 1;
  int custom_height_px_ = 1;
  int bit_depth_ = 0;
  HdrCapability last_capability_;

  // GL render thread synchronization.
  std::thread render_thread_;
  std::mutex render_mutex_;
  std::condition_variable render_cv_;
  bool stop_requested_ = false;
  bool render_armed_ = false;
  bool render_requested_ = false;
  bool force_redraw_ = false;
  bool pending_resize_ = false;
  int pending_width_ = 1;
  int pending_height_ = 1;
  int pending_scale_ = 1;
  bool visible_ = true;
  bool visibility_dirty_ = false;

  mpv_render_context* render_context_ = nullptr;
#endif  // defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)
};

#endif  // RUNNER_WAYLAND_HDR_SURFACE_CONTROLLER_H_
