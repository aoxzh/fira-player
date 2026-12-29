#ifndef RUNNER_DESKTOP_PLATFORM_LINUX_H_
#define RUNNER_DESKTOP_PLATFORM_LINUX_H_

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <gtk/gtk.h>

#include <cstdint>
#include <string>
#include <vector>

// Native Linux Desktop Platform Parity controller:
// 1. MPRIS2 D-Bus media controls (org.mpris.MediaPlayer2 &
//    org.mpris.MediaPlayer2.Player on org.mpris.MediaPlayer2.FiraPlayer) via
//    GLib/GDBus, cleanly unexported on shutdown.
// 2. Aspect-locked frameless always-on-top Desktop PiP mini-window using GTK3
//    keep-above, undecorated mode, and GDK_HINT_ASPECT with full restore.
// 3. Session D-Bus screen wakelock (org.freedesktop.ScreenSaver with fallback
//    to org.gnome.SessionManager) via GDBusConnection.
// 4. X11 XRandR Auto Frame-Rate (AFR) via runtime-loaded libXrandr.so.2 with
//    guaranteed original-mode restore on exit/shutdown.
//
// Strictly C++14 compliant and warning-free under -Wall -Werror.
class DesktopPlatformLinux {
 public:
  DesktopPlatformLinux(GtkWindow* window, FlBinaryMessenger* messenger);
  ~DesktopPlatformLinux();

  DesktopPlatformLinux(const DesktopPlatformLinux&) = delete;
  DesktopPlatformLinux& operator=(const DesktopPlatformLinux&) = delete;

  // Cleanly exits PiP and unexports MPRIS2 D-Bus interfaces/name.
  void Shutdown();

 private:
  static void OnMethodCall(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data);

  static gboolean OnButtonPressEvent(GtkWidget* widget,
                                     GdkEventButton* event,
                                     gpointer user_data);

  static void OnBusAcquired(GDBusConnection* connection,
                            const gchar* name,
                            gpointer user_data);

  static void OnRootMethodCall(GDBusConnection* connection,
                               const gchar* sender,
                               const gchar* object_path,
                               const gchar* interface_name,
                               const gchar* method_name,
                               GVariant* parameters,
                               GDBusMethodInvocation* invocation,
                               gpointer user_data);

  static GVariant* OnRootGetProperty(GDBusConnection* connection,
                                     const gchar* sender,
                                     const gchar* object_path,
                                     const gchar* interface_name,
                                     const gchar* property_name,
                                     GError** error,
                                     gpointer user_data);

  static void OnPlayerMethodCall(GDBusConnection* connection,
                                 const gchar* sender,
                                 const gchar* object_path,
                                 const gchar* interface_name,
                                 const gchar* method_name,
                                 GVariant* parameters,
                                 GDBusMethodInvocation* invocation,
                                 gpointer user_data);

  static GVariant* OnPlayerGetProperty(GDBusConnection* connection,
                                       const gchar* sender,
                                       const gchar* object_path,
                                       const gchar* interface_name,
                                       const gchar* property_name,
                                       GError** error,
                                       gpointer user_data);

  void HandleMethodCall(FlMethodCall* method_call);
  void RegisterMprisOnBus(GDBusConnection* connection);
  void UnexportMpris();
  void EmitMprisPropertiesChanged();
  void EmitMprisSeeked(int64_t position_ms);
  int64_t CurrentEstimatedPositionMs() const;
  GVariant* BuildMetadataVariant() const;
  const char* PlaybackStatusString() const;

  void EmitMediaAction(const char* type,
                       bool has_position_ms,
                       int64_t position_ms,
                       bool has_offset_ms,
                       int64_t offset_ms);

  bool StartMediaSession(FlValue* args);
  bool UpdateMediaSession(FlValue* args);
  bool StopMediaSession();

  bool EnterDesktopPip(double aspect_ratio);
  bool ExitDesktopPip();
  bool StartWindowDrag();

  bool SetKeepScreenOn(bool keep_on);
  FlValue* SetAutoFrameRate(double fps);
  bool RestoreDisplayMode();

  enum class WakelockBackend {
    kNone,
    kFreedesktopScreenSaver,
    kGnomeSessionManager,
  };

  GtkWindow* window_ = nullptr;
  FlMethodChannel* channel_ = nullptr;
  bool shutdown_done_ = false;

  // Screen wakelock state (org.freedesktop.ScreenSaver / org.gnome.SessionManager).
  WakelockBackend wakelock_backend_ = WakelockBackend::kNone;
  guint32 wakelock_cookie_ = 0;

  // Runtime-loaded XRandR library & saved X11 display mode for AFR restore.
  void* xrandr_lib_ = nullptr;
  bool has_saved_xrandr_mode_ = false;
  unsigned long saved_xrandr_crtc_ = 0;
  unsigned long saved_xrandr_mode_ = 0;
  int saved_xrandr_x_ = 0;
  int saved_xrandr_y_ = 0;
  unsigned short saved_xrandr_rotation_ = 1;
  double saved_xrandr_hz_ = 0.0;
  std::vector<unsigned long> saved_xrandr_outputs_;

  // GDBus / MPRIS2 state.
  GDBusNodeInfo* introspection_data_ = nullptr;
  GDBusConnection* bus_connection_ = nullptr;
  guint bus_owner_id_ = 0;
  guint root_registration_id_ = 0;
  guint player_registration_id_ = 0;

  // Cached media session state exported over MPRIS2.
  bool session_active_ = false;
  bool is_playing_ = false;
  std::string title_ = "Fira Player";
  std::string subtitle_;
  std::string artwork_url_;
  int64_t duration_ms_ = 0;
  int64_t position_ms_ = 0;
  gint64 last_position_monotonic_us_ = 0;
  double speed_ = 1.0;
  double volume_ = 1.0;
  bool can_seek_ = false;
  bool explicit_can_seek_ = false;
  bool can_skip_next_ = false;
  bool can_skip_prev_ = false;

  // Cached pointer button press for Wayland/X11 move-drag timestamp safety.
  gulong button_press_handler_id_ = 0;
  bool has_cached_button_press_ = false;
  guint32 last_button_press_time_ = 0;
  gint last_button_press_x_root_ = 0;
  gint last_button_press_y_root_ = 0;
  gint last_button_press_button_ = 1;

  // Saved window state for Desktop PiP restoration.
  bool pip_active_ = false;
  bool has_saved_position_ = false;
  gint saved_x_ = 0;
  gint saved_y_ = 0;
  gint saved_w_ = 1280;
  gint saved_h_ = 720;
  gboolean saved_decorated_ = TRUE;
  bool saved_maximized_ = false;
  bool saved_fullscreen_ = false;
};

#endif  // RUNNER_DESKTOP_PLATFORM_LINUX_H_
