#include "desktop_platform_linux.h"

#include <dlfcn.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <limits>

#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#if defined(__has_include)
#if __has_include(<X11/extensions/Xrandr.h>)
#include <X11/extensions/Xrandr.h>
#define FIRA_HAS_SYSTEM_XRANDR_HEADER 1
#endif
#endif
#ifndef FIRA_HAS_SYSTEM_XRANDR_HEADER
// Minimal stable XRandR 1.2 C ABI definitions for building without libxrandr-dev.
typedef XID RROutput;
typedef XID RRCrtc;
typedef XID RRMode;
typedef unsigned short Rotation;
typedef unsigned long XRRModeFlags;

#define RR_Interlace 0x00000010
#define RR_DoubleScan 0x00000020
#define RRSetConfigSuccess 0

typedef struct _XRRModeInfo {
  RRMode id;
  unsigned int width;
  unsigned int height;
  unsigned long dotClock;
  unsigned int hSyncStart;
  unsigned int hSyncEnd;
  unsigned int hTotal;
  unsigned int hSkew;
  unsigned int vSyncStart;
  unsigned int vSyncEnd;
  unsigned int vTotal;
  char* name;
  unsigned int nameLength;
  XRRModeFlags modeFlags;
} XRRModeInfo;

typedef struct _XRRScreenResources {
  Time timestamp;
  Time configTimestamp;
  int ncrtc;
  RRCrtc* crtcs;
  int noutput;
  RROutput* outputs;
  int nmode;
  XRRModeInfo* modes;
} XRRScreenResources;

typedef struct _XRRCrtcInfo {
  Time timestamp;
  int x, y;
  unsigned int width, height;
  RRMode mode;
  int noutput;
  RROutput* outputs;
  Rotation rotation;
  int npossible;
  RROutput* possible;
} XRRCrtcInfo;

typedef struct _XRROutputInfo {
  Time timestamp;
  RRCrtc crtc;
  char* name;
  int nameLen;
  unsigned long mm_width;
  unsigned long mm_height;
  unsigned short connection;
  unsigned short subpixel_order;
  int ncrtc;
  RRCrtc* crtcs;
  int nclone;
  RROutput* clones;
  int nmode;
  int npreferred;
  RRMode* modes;
} XRROutputInfo;
#endif  // FIRA_HAS_SYSTEM_XRANDR_HEADER
#endif  // GDK_WINDOWING_X11

namespace {

const gchar kMprisBusName[] = "org.mpris.MediaPlayer2.FiraPlayer";
const gchar kMprisObjectPath[] = "/org/mpris/MediaPlayer2";
const gchar kMprisPlayerInterface[] = "org.mpris.MediaPlayer2.Player";

const gchar kMprisIntrospectionXml[] =
    "<node>"
    "  <interface name='org.mpris.MediaPlayer2'>"
    "    <method name='Raise'/>"
    "    <method name='Quit'/>"
    "    <property name='CanQuit' type='b' access='read'/>"
    "    <property name='CanRaise' type='b' access='read'/>"
    "    <property name='HasTrackList' type='b' access='read'/>"
    "    <property name='Identity' type='s' access='read'/>"
    "    <property name='DesktopEntry' type='s' access='read'/>"
    "    <property name='SupportedUriSchemes' type='as' access='read'/>"
    "    <property name='SupportedMimeTypes' type='as' access='read'/>"
    "  </interface>"
    "  <interface name='org.mpris.MediaPlayer2.Player'>"
    "    <method name='Next'/>"
    "    <method name='Previous'/>"
    "    <method name='Pause'/>"
    "    <method name='PlayPause'/>"
    "    <method name='Stop'/>"
    "    <method name='Play'/>"
    "    <method name='Seek'>"
    "      <arg direction='in' name='Offset' type='x'/>"
    "    </method>"
    "    <method name='SetPosition'>"
    "      <arg direction='in' name='TrackId' type='o'/>"
    "      <arg direction='in' name='Position' type='x'/>"
    "    </method>"
    "    <signal name='Seeked'>"
    "      <arg name='Position' type='x'/>"
    "    </signal>"
    "    <property name='PlaybackStatus' type='s' access='read'/>"
    "    <property name='Rate' type='d' access='read'/>"
    "    <property name='Metadata' type='a{sv}' access='read'/>"
    "    <property name='Volume' type='d' access='read'/>"
    "    <property name='Position' type='x' access='read'/>"
    "    <property name='MinimumRate' type='d' access='read'/>"
    "    <property name='MaximumRate' type='d' access='read'/>"
    "    <property name='CanGoNext' type='b' access='read'/>"
    "    <property name='CanGoPrevious' type='b' access='read'/>"
    "    <property name='CanPlay' type='b' access='read'/>"
    "    <property name='CanPause' type='b' access='read'/>"
    "    <property name='CanSeek' type='b' access='read'/>"
    "    <property name='CanControl' type='b' access='read'/>"
    "  </interface>"
    "</node>";

double ClampRatio(double ratio) {
  if (!std::isfinite(ratio) || ratio <= 0.0) {
    return 16.0 / 9.0;
  }
  if (ratio < 0.5) return 0.5;
  if (ratio > 3.0) return 3.0;
  return ratio;
}

bool GetMapString(FlValue* map, const char* key, std::string* out) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  FlValue* val = fl_value_lookup_string(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_STRING) {
    *out = fl_value_get_string(val);
    return true;
  }
  return false;
}

bool GetMapBool(FlValue* map, const char* key, bool* out) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  FlValue* val = fl_value_lookup_string(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_BOOL) {
    *out = fl_value_get_bool(val) != FALSE;
    return true;
  }
  return false;
}

bool GetMapInt64(FlValue* map, const char* key, int64_t* out) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  FlValue* val = fl_value_lookup_string(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_INT) {
    *out = fl_value_get_int(val);
    return true;
  }
  return false;
}

bool GetMapDouble(FlValue* map, const char* key, double* out) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  FlValue* val = fl_value_lookup_string(map, key);
  if (val == nullptr) return false;
  if (fl_value_get_type(val) == FL_VALUE_TYPE_FLOAT) {
    *out = fl_value_get_float(val);
    return true;
  }
  if (fl_value_get_type(val) == FL_VALUE_TYPE_INT) {
    *out = static_cast<double>(fl_value_get_int(val));
    return true;
  }
  return false;
}

bool IsWaylandDisplay(GdkDisplay* display) {
  if (display == nullptr) return false;
  const char* type_name = G_OBJECT_TYPE_NAME(display);
  return type_name != nullptr && std::strstr(type_name, "Wayland") != nullptr;
}

FlValue* MakeAfrResult(bool matched,
                       double applied_hz,
                       double original_hz,
                       const char* strategy) {
  FlValue* result = fl_value_new_map();
  fl_value_set_string_take(result, "matched",
                           fl_value_new_bool(matched ? TRUE : FALSE));
  fl_value_set_string_take(result, "appliedHz", fl_value_new_float(applied_hz));
  fl_value_set_string_take(result, "originalHz",
                           fl_value_new_float(original_hz));
  fl_value_set_string_take(result, "strategy", fl_value_new_string(strategy));
  return result;
}

#ifdef GDK_WINDOWING_X11
template <typename T>
bool LoadSymbol(void* handle, const char* name, T* out) {
  if (handle == nullptr || out == nullptr) return false;
  void* sym = dlsym(handle, name);
  if (sym == nullptr) return false;
  std::memcpy(out, &sym, sizeof(*out));
  return true;
}

struct XRandrApi {
  using QueryExtensionFn = Bool (*)(Display*, int*, int*);
  using GetScreenResourcesFn = XRRScreenResources* (*)(Display*, Window);
  using FreeScreenResourcesFn = void (*)(XRRScreenResources*);
  using GetCrtcInfoFn = XRRCrtcInfo* (*)(Display*, XRRScreenResources*, RRCrtc);
  using FreeCrtcInfoFn = void (*)(XRRCrtcInfo*);
  using GetOutputInfoFn = XRROutputInfo* (*)(Display*, XRRScreenResources*,
                                             RROutput);
  using FreeOutputInfoFn = void (*)(XRROutputInfo*);
  using GetOutputPrimaryFn = RROutput (*)(Display*, Window);
  using SetCrtcConfigFn = Status (*)(Display*, XRRScreenResources*, RRCrtc,
                                     Time, int, int, RRMode, Rotation,
                                     RROutput*, int);

  QueryExtensionFn query_extension = nullptr;
  GetScreenResourcesFn get_screen_resources_current = nullptr;
  GetScreenResourcesFn get_screen_resources = nullptr;
  FreeScreenResourcesFn free_screen_resources = nullptr;
  GetCrtcInfoFn get_crtc_info = nullptr;
  FreeCrtcInfoFn free_crtc_info = nullptr;
  GetOutputInfoFn get_output_info = nullptr;
  FreeOutputInfoFn free_output_info = nullptr;
  GetOutputPrimaryFn get_output_primary = nullptr;
  SetCrtcConfigFn set_crtc_config = nullptr;

  bool Load(void* handle) {
    if (handle == nullptr) return false;
    const bool ok_core =
        LoadSymbol(handle, "XRRQueryExtension", &query_extension) &&
        LoadSymbol(handle, "XRRGetScreenResources", &get_screen_resources) &&
        LoadSymbol(handle, "XRRFreeScreenResources", &free_screen_resources) &&
        LoadSymbol(handle, "XRRGetCrtcInfo", &get_crtc_info) &&
        LoadSymbol(handle, "XRRFreeCrtcInfo", &free_crtc_info) &&
        LoadSymbol(handle, "XRRGetOutputInfo", &get_output_info) &&
        LoadSymbol(handle, "XRRFreeOutputInfo", &free_output_info) &&
        LoadSymbol(handle, "XRRSetCrtcConfig", &set_crtc_config);
    if (!ok_core) return false;
    // Optional XRandR 1.3+ entry points.
    LoadSymbol(handle, "XRRGetScreenResourcesCurrent",
               &get_screen_resources_current);
    LoadSymbol(handle, "XRRGetOutputPrimary", &get_output_primary);
    return true;
  }

  XRRScreenResources* FetchResources(Display* dpy, Window root) const {
    if (get_screen_resources_current != nullptr) {
      return get_screen_resources_current(dpy, root);
    }
    return get_screen_resources(dpy, root);
  }
};

double ComputeXrandrModeRefreshHz(const XRRModeInfo& mode) {
  if (mode.dotClock == 0 || mode.hTotal == 0 || mode.vTotal == 0) {
    return 0.0;
  }
  double vtotal = static_cast<double>(mode.vTotal);
  if ((mode.modeFlags & RR_DoubleScan) != 0) {
    vtotal *= 2.0;
  }
  if ((mode.modeFlags & RR_Interlace) != 0) {
    vtotal /= 2.0;
  }
  const double denom = static_cast<double>(mode.hTotal) * vtotal;
  if (denom <= 0.0) return 0.0;
  const double hz = static_cast<double>(mode.dotClock) / denom;
  return std::isfinite(hz) ? hz : 0.0;
}

const XRRModeInfo* FindXrandrModeById(const XRRScreenResources* resources,
                                      RRMode mode_id) {
  if (resources == nullptr || resources->modes == nullptr || mode_id == 0) {
    return nullptr;
  }
  for (int i = 0; i < resources->nmode; ++i) {
    if (resources->modes[i].id == mode_id) {
      return &resources->modes[i];
    }
  }
  return nullptr;
}
#endif  // GDK_WINDOWING_X11

std::string NormalizeMprisArtUrl(const std::string& raw) {
  const auto first = raw.find_first_not_of(" \t\r\n");
  if (first == std::string::npos) return std::string();
  const auto last = raw.find_last_not_of(" \t\r\n");
  const std::string trimmed = raw.substr(first, last - first + 1);
  if (trimmed.compare(0, 7, "http://") == 0 ||
      trimmed.compare(0, 8, "https://") == 0 ||
      trimmed.compare(0, 7, "file://") == 0) {
    return trimmed;
  }
  if (!trimmed.empty() && trimmed[0] == '/') {
    g_autofree gchar* uri =
        g_filename_to_uri(trimmed.c_str(), nullptr, nullptr);
    if (uri != nullptr) {
      return std::string(uri);
    }
  }
  return std::string();
}

}  // namespace

DesktopPlatformLinux::DesktopPlatformLinux(GtkWindow* window,
                                           FlBinaryMessenger* messenger)
    : window_(window) {
  if (window_ != nullptr) {
    button_press_handler_id_ = g_signal_connect(
        GTK_WIDGET(window_), "button-press-event",
        G_CALLBACK(&DesktopPlatformLinux::OnButtonPressEvent), this);
  }
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ = fl_method_channel_new(messenger, "dev.fira.player/desktop_platform",
                                   FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel_, &DesktopPlatformLinux::OnMethodCall, this, nullptr);

  g_autoptr(GError) error = nullptr;
  introspection_data_ =
      g_dbus_node_info_new_for_xml(kMprisIntrospectionXml, &error);
  if (introspection_data_ != nullptr) {
    bus_owner_id_ = g_bus_own_name(G_BUS_TYPE_SESSION, kMprisBusName,
                                   G_BUS_NAME_OWNER_FLAGS_NONE,
                                   &DesktopPlatformLinux::OnBusAcquired,
                                   nullptr, nullptr, this, nullptr);
  }
}

DesktopPlatformLinux::~DesktopPlatformLinux() {
  Shutdown();
}

void DesktopPlatformLinux::Shutdown() {
  if (shutdown_done_) return;
  shutdown_done_ = true;

  SetKeepScreenOn(false);
  RestoreDisplayMode();
  ExitDesktopPip();
  UnexportMpris();

  if (xrandr_lib_ != nullptr) {
    dlclose(xrandr_lib_);
    xrandr_lib_ = nullptr;
  }

  if (window_ != nullptr && button_press_handler_id_ != 0) {
    g_signal_handler_disconnect(GTK_WIDGET(window_), button_press_handler_id_);
    button_press_handler_id_ = 0;
  }

  if (channel_ != nullptr) {
    fl_method_channel_set_method_call_handler(channel_, nullptr, nullptr,
                                              nullptr);
    g_clear_object(&channel_);
  }
  window_ = nullptr;
}

gboolean DesktopPlatformLinux::OnButtonPressEvent(GtkWidget* /*widget*/,
                                                  GdkEventButton* event,
                                                  gpointer user_data) {
  auto* self = static_cast<DesktopPlatformLinux*>(user_data);
  if (self != nullptr && event != nullptr) {
    self->last_button_press_time_ = event->time;
    self->last_button_press_x_root_ = static_cast<gint>(event->x_root);
    self->last_button_press_y_root_ = static_cast<gint>(event->y_root);
    self->last_button_press_button_ = static_cast<gint>(event->button);
    self->has_cached_button_press_ = true;
  }
  return FALSE;
}

void DesktopPlatformLinux::OnMethodCall(FlMethodChannel* /*channel*/,
                                        FlMethodCall* method_call,
                                        gpointer user_data) {
  auto* self = static_cast<DesktopPlatformLinux*>(user_data);
  if (self != nullptr) {
    self->HandleMethodCall(method_call);
  }
}

void DesktopPlatformLinux::HandleMethodCall(FlMethodCall* method_call) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "setAutoFrameRate") == 0) {
    double fps = 0.0;
    GetMapDouble(args, "fps", &fps);
    g_autoptr(FlValue) result = SetAutoFrameRate(fps);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "restoreDisplayMode") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(RestoreDisplayMode() ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "setKeepScreenOn") == 0) {
    bool keep_on = false;
    GetMapBool(args, "keepOn", &keep_on);
    g_autoptr(FlValue) result =
        fl_value_new_bool(SetKeepScreenOn(keep_on) ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "startMediaSession") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(StartMediaSession(args));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "updateMediaSession") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(UpdateMediaSession(args));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "stopMediaSession") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(StopMediaSession());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "enterDesktopPip") == 0) {
    double ratio = 16.0 / 9.0;
    GetMapDouble(args, "aspectRatio", &ratio);
    g_autoptr(FlValue) result = fl_value_new_bool(EnterDesktopPip(ratio));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "exitDesktopPip") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(ExitDesktopPip());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "isDesktopPipActive") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(pip_active_ ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "startWindowDrag") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(StartWindowDrag());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

void DesktopPlatformLinux::OnBusAcquired(GDBusConnection* connection,
                                         const gchar* /*name*/,
                                         gpointer user_data) {
  auto* self = static_cast<DesktopPlatformLinux*>(user_data);
  if (self != nullptr && !self->shutdown_done_) {
    self->RegisterMprisOnBus(connection);
  }
}

void DesktopPlatformLinux::RegisterMprisOnBus(GDBusConnection* connection) {
  if (connection == nullptr || introspection_data_ == nullptr) return;
  if (bus_connection_ != nullptr) {
    g_clear_object(&bus_connection_);
  }
  bus_connection_ = G_DBUS_CONNECTION(g_object_ref(connection));

  GDBusInterfaceVTable root_vtable{};
  root_vtable.method_call = &DesktopPlatformLinux::OnRootMethodCall;
  root_vtable.get_property = &DesktopPlatformLinux::OnRootGetProperty;
  root_vtable.set_property = nullptr;

  GDBusInterfaceVTable player_vtable{};
  player_vtable.method_call = &DesktopPlatformLinux::OnPlayerMethodCall;
  player_vtable.get_property = &DesktopPlatformLinux::OnPlayerGetProperty;
  player_vtable.set_property = nullptr;

  if (introspection_data_->interfaces != nullptr &&
      introspection_data_->interfaces[0] != nullptr) {
    root_registration_id_ = g_dbus_connection_register_object(
        bus_connection_, kMprisObjectPath, introspection_data_->interfaces[0],
        &root_vtable, this, nullptr, nullptr);
  }
  if (introspection_data_->interfaces != nullptr &&
      introspection_data_->interfaces[0] != nullptr &&
      introspection_data_->interfaces[1] != nullptr) {
    player_registration_id_ = g_dbus_connection_register_object(
        bus_connection_, kMprisObjectPath, introspection_data_->interfaces[1],
        &player_vtable, this, nullptr, nullptr);
  }
}

void DesktopPlatformLinux::UnexportMpris() {
  if (bus_connection_ != nullptr) {
    if (player_registration_id_ != 0) {
      g_dbus_connection_unregister_object(bus_connection_,
                                          player_registration_id_);
      player_registration_id_ = 0;
    }
    if (root_registration_id_ != 0) {
      g_dbus_connection_unregister_object(bus_connection_,
                                          root_registration_id_);
      root_registration_id_ = 0;
    }
    g_clear_object(&bus_connection_);
  }
  if (bus_owner_id_ != 0) {
    g_bus_unown_name(bus_owner_id_);
    bus_owner_id_ = 0;
  }
  if (introspection_data_ != nullptr) {
    g_dbus_node_info_unref(introspection_data_);
    introspection_data_ = nullptr;
  }
}

void DesktopPlatformLinux::OnRootMethodCall(
    GDBusConnection* /*connection*/,
    const gchar* /*sender*/,
    const gchar* /*object_path*/,
    const gchar* /*interface_name*/,
    const gchar* method_name,
    GVariant* /*parameters*/,
    GDBusMethodInvocation* invocation,
    gpointer user_data) {
  auto* self = static_cast<DesktopPlatformLinux*>(user_data);
  if (self != nullptr && !self->shutdown_done_) {
    if (std::strcmp(method_name, "Raise") == 0) {
      if (self->window_ != nullptr) {
        gtk_window_present(self->window_);
      }
    } else if (std::strcmp(method_name, "Quit") == 0) {
      self->EmitMediaAction("stop", false, 0, false, 0);
      if (self->window_ != nullptr) {
        GtkApplication* app = gtk_window_get_application(self->window_);
        if (app != nullptr) {
          g_application_quit(G_APPLICATION(app));
        } else {
          gtk_window_close(self->window_);
        }
      }
    }
  }
  g_dbus_method_invocation_return_value(invocation, nullptr);
}

GVariant* DesktopPlatformLinux::OnRootGetProperty(
    GDBusConnection* /*connection*/,
    const gchar* /*sender*/,
    const gchar* /*object_path*/,
    const gchar* /*interface_name*/,
    const gchar* property_name,
    GError** /*error*/,
    gpointer /*user_data*/) {
  if (std::strcmp(property_name, "CanQuit") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  if (std::strcmp(property_name, "CanRaise") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  if (std::strcmp(property_name, "HasTrackList") == 0) {
    return g_variant_new_boolean(FALSE);
  }
  if (std::strcmp(property_name, "Identity") == 0) {
    return g_variant_new_string("Fira Player");
  }
  if (std::strcmp(property_name, "DesktopEntry") == 0) {
    return g_variant_new_string("fira_player");
  }
  if (std::strcmp(property_name, "SupportedUriSchemes") == 0) {
    const gchar* schemes[] = {"file", "http", "https", nullptr};
    return g_variant_new_strv(schemes, -1);
  }
  if (std::strcmp(property_name, "SupportedMimeTypes") == 0) {
    const gchar* mimes[] = {"video/mp4", "video/x-matroska", "video/webm",
                            nullptr};
    return g_variant_new_strv(mimes, -1);
  }
  return nullptr;
}

void DesktopPlatformLinux::OnPlayerMethodCall(
    GDBusConnection* /*connection*/,
    const gchar* /*sender*/,
    const gchar* /*object_path*/,
    const gchar* /*interface_name*/,
    const gchar* method_name,
    GVariant* parameters,
    GDBusMethodInvocation* invocation,
    gpointer user_data) {
  auto* self = static_cast<DesktopPlatformLinux*>(user_data);
  if (self != nullptr && !self->shutdown_done_) {
    if (std::strcmp(method_name, "Play") == 0) {
      self->EmitMediaAction("play", false, 0, false, 0);
    } else if (std::strcmp(method_name, "Pause") == 0) {
      self->EmitMediaAction("pause", false, 0, false, 0);
    } else if (std::strcmp(method_name, "PlayPause") == 0) {
      self->EmitMediaAction("togglePlayPause", false, 0, false, 0);
    } else if (std::strcmp(method_name, "Stop") == 0) {
      self->EmitMediaAction("stop", false, 0, false, 0);
    } else if (std::strcmp(method_name, "Next") == 0) {
      self->EmitMediaAction("next", false, 0, false, 0);
    } else if (std::strcmp(method_name, "Previous") == 0) {
      self->EmitMediaAction("previous", false, 0, false, 0);
    } else if (std::strcmp(method_name, "Seek") == 0 && parameters != nullptr) {
      if (self->can_seek_) {
        gint64 offset_us = 0;
        g_variant_get(parameters, "(x)", &offset_us);
        const int64_t offset_ms = offset_us / 1000;
        int64_t target_ms = self->CurrentEstimatedPositionMs() + offset_ms;
        if (target_ms < 0) target_ms = 0;
        if (self->duration_ms_ > 0 && target_ms > self->duration_ms_) {
          target_ms = self->duration_ms_;
        }
        self->position_ms_ = target_ms;
        self->last_position_monotonic_us_ = g_get_monotonic_time();
        self->EmitMprisSeeked(target_ms);
        self->EmitMediaAction("seekRelative", false, 0, true, offset_ms);
      }
    } else if (std::strcmp(method_name, "SetPosition") == 0 &&
               parameters != nullptr) {
      if (self->can_seek_) {
        const gchar* track_id = nullptr;
        gint64 pos_us = 0;
        g_variant_get(parameters, "(&ox)", &track_id, &pos_us);
        (void)track_id;
        int64_t pos_ms = pos_us > 0 ? (pos_us / 1000) : 0;
        if (self->duration_ms_ > 0 && pos_ms > self->duration_ms_) {
          pos_ms = self->duration_ms_;
        }
        self->position_ms_ = pos_ms;
        self->last_position_monotonic_us_ = g_get_monotonic_time();
        self->EmitMprisSeeked(pos_ms);
        self->EmitMediaAction("seekTo", true, pos_ms, false, 0);
      }
    }
  }
  g_dbus_method_invocation_return_value(invocation, nullptr);
}

GVariant* DesktopPlatformLinux::OnPlayerGetProperty(
    GDBusConnection* /*connection*/,
    const gchar* /*sender*/,
    const gchar* /*object_path*/,
    const gchar* /*interface_name*/,
    const gchar* property_name,
    GError** /*error*/,
    gpointer user_data) {
  auto* self = static_cast<DesktopPlatformLinux*>(user_data);
  if (self == nullptr) return nullptr;

  if (std::strcmp(property_name, "PlaybackStatus") == 0) {
    return g_variant_new_string(self->PlaybackStatusString());
  }
  if (std::strcmp(property_name, "Rate") == 0) {
    return g_variant_new_double(self->speed_);
  }
  if (std::strcmp(property_name, "Metadata") == 0) {
    return self->BuildMetadataVariant();
  }
  if (std::strcmp(property_name, "Volume") == 0) {
    return g_variant_new_double(self->volume_);
  }
  if (std::strcmp(property_name, "Position") == 0) {
    const int64_t est_ms = self->CurrentEstimatedPositionMs();
    const gint64 pos_us = est_ms > 0 ? (est_ms * 1000) : 0;
    return g_variant_new_int64(pos_us);
  }
  if (std::strcmp(property_name, "MinimumRate") == 0) {
    return g_variant_new_double(0.25);
  }
  if (std::strcmp(property_name, "MaximumRate") == 0) {
    return g_variant_new_double(4.0);
  }
  if (std::strcmp(property_name, "CanGoNext") == 0) {
    return g_variant_new_boolean(self->can_skip_next_ ? TRUE : FALSE);
  }
  if (std::strcmp(property_name, "CanGoPrevious") == 0) {
    return g_variant_new_boolean(self->can_skip_prev_ ? TRUE : FALSE);
  }
  if (std::strcmp(property_name, "CanSeek") == 0) {
    return g_variant_new_boolean(self->can_seek_ ? TRUE : FALSE);
  }
  if (std::strcmp(property_name, "CanPlay") == 0 ||
      std::strcmp(property_name, "CanPause") == 0 ||
      std::strcmp(property_name, "CanControl") == 0) {
    return g_variant_new_boolean(TRUE);
  }
  return nullptr;
}

const char* DesktopPlatformLinux::PlaybackStatusString() const {
  if (!session_active_) return "Stopped";
  return is_playing_ ? "Playing" : "Paused";
}

GVariant* DesktopPlatformLinux::BuildMetadataVariant() const {
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(
      &builder, "{sv}", "mpris:trackid",
      g_variant_new_object_path("/org/mpris/MediaPlayer2/Track/1"));
  if (duration_ms_ > 0) {
    g_variant_builder_add(&builder, "{sv}", "mpris:length",
                          g_variant_new_int64(static_cast<gint64>(duration_ms_ * 1000)));
  }
  g_variant_builder_add(&builder, "{sv}", "xesam:title",
                        g_variant_new_string(title_.c_str()));
  if (!artwork_url_.empty()) {
    g_variant_builder_add(&builder, "{sv}", "mpris:artUrl",
                          g_variant_new_string(artwork_url_.c_str()));
  }
  if (!subtitle_.empty()) {
    GVariantBuilder artist_builder;
    g_variant_builder_init(&artist_builder, G_VARIANT_TYPE("as"));
    g_variant_builder_add(&artist_builder, "s", subtitle_.c_str());
    g_variant_builder_add(&builder, "{sv}", "xesam:artist",
                          g_variant_builder_end(&artist_builder));
  }
  return g_variant_builder_end(&builder);
}

void DesktopPlatformLinux::EmitMprisPropertiesChanged() {
  if (bus_connection_ == nullptr || player_registration_id_ == 0) return;

  GVariantBuilder changed;
  g_variant_builder_init(&changed, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&changed, "{sv}", "PlaybackStatus",
                        g_variant_new_string(PlaybackStatusString()));
  g_variant_builder_add(&changed, "{sv}", "Rate",
                        g_variant_new_double(speed_));
  g_variant_builder_add(&changed, "{sv}", "Volume",
                        g_variant_new_double(volume_));
  g_variant_builder_add(&changed, "{sv}", "Metadata", BuildMetadataVariant());
  g_variant_builder_add(&changed, "{sv}", "CanSeek",
                        g_variant_new_boolean(can_seek_ ? TRUE : FALSE));
  g_variant_builder_add(&changed, "{sv}", "CanGoNext",
                        g_variant_new_boolean(can_skip_next_ ? TRUE : FALSE));
  g_variant_builder_add(&changed, "{sv}", "CanGoPrevious",
                        g_variant_new_boolean(can_skip_prev_ ? TRUE : FALSE));

  GVariantBuilder invalidated;
  g_variant_builder_init(&invalidated, G_VARIANT_TYPE("as"));

  g_dbus_connection_emit_signal(
      bus_connection_, nullptr, kMprisObjectPath,
      "org.freedesktop.DBus.Properties", "PropertiesChanged",
      g_variant_new("(sa{sv}as)", kMprisPlayerInterface, &changed,
                    &invalidated),
      nullptr);
}

void DesktopPlatformLinux::EmitMprisSeeked(int64_t position_ms) {
  if (bus_connection_ == nullptr || player_registration_id_ == 0) return;
  const gint64 pos_us = position_ms > 0 ? (position_ms * 1000) : 0;
  g_dbus_connection_emit_signal(
      bus_connection_, nullptr, kMprisObjectPath, kMprisPlayerInterface,
      "Seeked", g_variant_new("(x)", pos_us), nullptr);
}

int64_t DesktopPlatformLinux::CurrentEstimatedPositionMs() const {
  int64_t pos = position_ms_ > 0 ? position_ms_ : 0;
  if (session_active_ && is_playing_ && last_position_monotonic_us_ > 0) {
    const gint64 now_us = g_get_monotonic_time();
    if (now_us > last_position_monotonic_us_) {
      const double elapsed_ms =
          static_cast<double>(now_us - last_position_monotonic_us_) / 1000.0;
      const double rate =
          (std::isfinite(speed_) && speed_ > 0.0) ? speed_ : 1.0;
      pos += static_cast<int64_t>(elapsed_ms * rate);
    }
  }
  if (duration_ms_ > 0 && pos > duration_ms_) {
    pos = duration_ms_;
  }
  return pos < 0 ? 0 : pos;
}

void DesktopPlatformLinux::EmitMediaAction(const char* type,
                                           bool has_position_ms,
                                           int64_t position_ms,
                                           bool has_offset_ms,
                                           int64_t offset_ms) {
  if (channel_ == nullptr || shutdown_done_) return;
  g_autoptr(FlValue) payload = fl_value_new_map();
  fl_value_set_string_take(payload, "type", fl_value_new_string(type));
  if (has_position_ms) {
    fl_value_set_string_take(payload, "positionMs",
                             fl_value_new_int(position_ms));
  }
  if (has_offset_ms) {
    fl_value_set_string_take(payload, "offsetMs", fl_value_new_int(offset_ms));
  }
  fl_method_channel_invoke_method(channel_, "onMediaAction", payload, nullptr,
                                  nullptr, nullptr);
}

bool DesktopPlatformLinux::StartMediaSession(FlValue* args) {
  std::string t;
  if (GetMapString(args, "title", &t) && !t.empty()) {
    title_ = t;
  } else {
    title_ = "Fira Player";
  }
  subtitle_.clear();
  GetMapString(args, "subtitle", &subtitle_);
  artwork_url_.clear();
  std::string art;
  if (GetMapString(args, "artworkUrl", &art) ||
      GetMapString(args, "artworkPath", &art)) {
    artwork_url_ = NormalizeMprisArtUrl(art);
  }
  duration_ms_ = 0;
  GetMapInt64(args, "durationMs", &duration_ms_);
  position_ms_ = 0;
  GetMapInt64(args, "positionMs", &position_ms_);
  if (position_ms_ < 0) position_ms_ = 0;
  last_position_monotonic_us_ = g_get_monotonic_time();
  is_playing_ = true;
  GetMapBool(args, "isPlaying", &is_playing_);
  double spd = 1.0;
  if (GetMapDouble(args, "speed", &spd) && std::isfinite(spd) && spd > 0.0) {
    speed_ = spd;
  } else {
    speed_ = 1.0;
  }
  double vol = 1.0;
  if (GetMapDouble(args, "volume", &vol) && std::isfinite(vol)) {
    volume_ = std::max(0.0, std::min(2.0, vol));
  }
  bool explicit_seek = false;
  if (GetMapBool(args, "canSeek", &explicit_seek)) {
    explicit_can_seek_ = true;
    can_seek_ = explicit_seek;
  } else {
    explicit_can_seek_ = false;
    can_seek_ = duration_ms_ > 0;
  }
  can_skip_next_ = false;
  GetMapBool(args, "canSkipNext", &can_skip_next_);
  can_skip_prev_ = false;
  GetMapBool(args, "canSkipPrev", &can_skip_prev_);
  session_active_ = true;

  EmitMprisPropertiesChanged();
  return true;
}

bool DesktopPlatformLinux::UpdateMediaSession(FlValue* args) {
  const bool was_active = session_active_;
  const int64_t expected_pos_ms = CurrentEstimatedPositionMs();

  std::string t;
  if (GetMapString(args, "title", &t) && !t.empty()) {
    title_ = t;
  }
  std::string sub;
  if (GetMapString(args, "subtitle", &sub)) {
    subtitle_ = sub;
  }
  std::string art;
  if (GetMapString(args, "artworkUrl", &art) ||
      GetMapString(args, "artworkPath", &art)) {
    artwork_url_ = NormalizeMprisArtUrl(art);
  }
  int64_t dur = 0;
  if (GetMapInt64(args, "durationMs", &dur)) {
    duration_ms_ = dur;
    if (!explicit_can_seek_) {
      can_seek_ = duration_ms_ > 0;
    }
  }
  bool explicit_seek = false;
  if (GetMapBool(args, "canSeek", &explicit_seek)) {
    explicit_can_seek_ = true;
    can_seek_ = explicit_seek;
  }
  double vol = 1.0;
  if (GetMapDouble(args, "volume", &vol) && std::isfinite(vol)) {
    volume_ = std::max(0.0, std::min(2.0, vol));
  }
  int64_t new_pos_ms = position_ms_;
  const bool has_new_pos = GetMapInt64(args, "positionMs", &new_pos_ms);
  if (has_new_pos) {
    position_ms_ = new_pos_ms < 0 ? 0 : new_pos_ms;
    last_position_monotonic_us_ = g_get_monotonic_time();
  }
  GetMapBool(args, "isPlaying", &is_playing_);
  double spd = 1.0;
  if (GetMapDouble(args, "speed", &spd) && std::isfinite(spd) && spd > 0.0) {
    speed_ = spd;
  }
  GetMapBool(args, "canSkipNext", &can_skip_next_);
  GetMapBool(args, "canSkipPrev", &can_skip_prev_);
  session_active_ = true;

  EmitMprisPropertiesChanged();
  if (was_active && has_new_pos && can_seek_ &&
      std::llabs(position_ms_ - expected_pos_ms) >= 2000) {
    EmitMprisSeeked(position_ms_);
  }
  return true;
}

bool DesktopPlatformLinux::StopMediaSession() {
  session_active_ = false;
  is_playing_ = false;
  position_ms_ = 0;
  last_position_monotonic_us_ = 0;
  can_seek_ = false;
  explicit_can_seek_ = false;
  artwork_url_.clear();
  EmitMprisPropertiesChanged();
  return true;
}

bool DesktopPlatformLinux::EnterDesktopPip(double aspect_ratio) {
  if (window_ == nullptr) return false;
  const double ratio = ClampRatio(aspect_ratio);
  GdkDisplay* display = gdk_display_get_default();
  const bool is_wayland = IsWaylandDisplay(display);

  if (!pip_active_) {
    GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window_));
    const GdkWindowState state =
        gdk_win != nullptr ? gdk_window_get_state(gdk_win)
                           : static_cast<GdkWindowState>(0);
    saved_fullscreen_ = (state & GDK_WINDOW_STATE_FULLSCREEN) != 0;
    saved_maximized_ = (state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
    if (saved_fullscreen_) {
      gtk_window_unfullscreen(window_);
    }
    if (saved_maximized_) {
      gtk_window_unmaximize(window_);
    }
    has_saved_position_ = !is_wayland;
    if (!is_wayland) {
      gtk_window_get_position(window_, &saved_x_, &saved_y_);
    }
    gtk_window_get_size(window_, &saved_w_, &saved_h_);
    saved_decorated_ = gtk_window_get_decorated(window_);
  }

  pip_active_ = true;
  gtk_window_set_decorated(window_, FALSE);
  if (!is_wayland) {
    gtk_window_set_keep_above(window_, TRUE);
  }

  GdkGeometry geom{};
  geom.min_aspect = ratio;
  geom.max_aspect = ratio;
  geom.min_width = 240;
  geom.min_height = std::max<gint>(120, static_cast<gint>(240.0 / ratio + 0.5));
  gtk_window_set_geometry_hints(
      window_, nullptr, &geom,
      static_cast<GdkWindowHints>(GDK_HINT_ASPECT | GDK_HINT_MIN_SIZE));

  const gint target_w = 480;
  const gint target_h =
      std::max<gint>(160, static_cast<gint>(target_w / ratio + 0.5));
  gtk_window_resize(window_, target_w, target_h);

  if (!is_wayland) {
    GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window_));
    if (display != nullptr && gdk_win != nullptr) {
      GdkMonitor* monitor = gdk_display_get_monitor_at_window(display, gdk_win);
      if (monitor != nullptr) {
        GdkRectangle work{};
        gdk_monitor_get_workarea(monitor, &work);
        const gint mx = work.x + work.width - target_w - 24;
        const gint my = work.y + work.height - target_h - 24;
        gtk_window_move(window_, mx, my);
      }
    }
  }
  return true;
}

bool DesktopPlatformLinux::ExitDesktopPip() {
  if (!pip_active_) return true;
  pip_active_ = false;
  if (window_ == nullptr) return false;
  const bool is_wayland = IsWaylandDisplay(gdk_display_get_default());

  GdkGeometry min_geom{};
  min_geom.min_width = 960;
  min_geom.min_height = 620;
  gtk_window_set_geometry_hints(window_, nullptr, &min_geom, GDK_HINT_MIN_SIZE);
  if (!is_wayland) {
    gtk_window_set_keep_above(window_, FALSE);
  }
  gtk_window_set_decorated(window_, saved_decorated_);
  if (saved_w_ > 0 && saved_h_ > 0) {
    gtk_window_resize(window_, saved_w_, saved_h_);
  }
  if (!is_wayland && has_saved_position_) {
    gtk_window_move(window_, saved_x_, saved_y_);
  }
  has_saved_position_ = false;
  if (saved_fullscreen_) {
    gtk_window_fullscreen(window_);
  } else if (saved_maximized_) {
    gtk_window_maximize(window_);
  }
  saved_fullscreen_ = false;
  saved_maximized_ = false;
  return true;
}

bool DesktopPlatformLinux::StartWindowDrag() {
  if (!pip_active_ || window_ == nullptr) return false;
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) return false;
  const bool is_wayland = IsWaylandDisplay(display);
  GdkSeat* seat = gdk_display_get_default_seat(display);
  if (seat == nullptr) return false;
  GdkDevice* pointer = gdk_seat_get_pointer(seat);
  if (pointer == nullptr) return false;

  guint32 event_time = gtk_get_current_event_time();
  gint button = 1;
  gint root_x = 0;
  gint root_y = 0;

  if (event_time == GDK_CURRENT_TIME && has_cached_button_press_) {
    event_time = last_button_press_time_;
    button = last_button_press_button_;
    root_x = last_button_press_x_root_;
    root_y = last_button_press_y_root_;
  } else {
    gdk_device_get_position(pointer, nullptr, &root_x, &root_y);
  }

  // On Wayland, xdg_toplevel_move requires a real pointer button-press serial
  // and rejects GDK_CURRENT_TIME (0); fail gracefully when no real event exists.
  if (is_wayland && event_time == GDK_CURRENT_TIME) {
    return false;
  }

  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window_));
  if (gdk_win != nullptr) {
    gdk_window_begin_move_drag_for_device(gdk_win, pointer, button, root_x,
                                          root_y, event_time);
  } else {
    gtk_window_begin_move_drag(window_, button, root_x, root_y, event_time);
  }
  return true;
}

bool DesktopPlatformLinux::SetKeepScreenOn(bool keep_on) {
  if (!keep_on) {
    if (wakelock_backend_ == WakelockBackend::kNone) {
      return true;
    }
    const WakelockBackend backend = wakelock_backend_;
    const guint32 cookie = wakelock_cookie_;
    wakelock_backend_ = WakelockBackend::kNone;
    wakelock_cookie_ = 0;

    g_autoptr(GDBusConnection) conn = nullptr;
    if (bus_connection_ != nullptr) {
      conn = G_DBUS_CONNECTION(g_object_ref(bus_connection_));
    } else {
      conn = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    }
    if (conn == nullptr) {
      return true;
    }

    if (backend == WakelockBackend::kFreedesktopScreenSaver) {
      g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
          conn, "org.freedesktop.ScreenSaver", "/org/freedesktop/ScreenSaver",
          "org.freedesktop.ScreenSaver", "UnInhibit",
          g_variant_new("(u)", cookie), nullptr, G_DBUS_CALL_FLAGS_NONE, 2000,
          nullptr, nullptr);
      (void)reply;
    } else if (backend == WakelockBackend::kGnomeSessionManager) {
      g_autoptr(GError) err = nullptr;
      g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
          conn, "org.gnome.SessionManager", "/org/gnome/SessionManager",
          "org.gnome.SessionManager", "Uninhibit",
          g_variant_new("(u)", cookie), nullptr, G_DBUS_CALL_FLAGS_NONE, 2000,
          nullptr, &err);
      if (reply == nullptr && err != nullptr) {
        g_clear_error(&err);
        g_autoptr(GVariant) fallback_reply = g_dbus_connection_call_sync(
            conn, "org.gnome.SessionManager", "/org/gnome/SessionManager",
            "org.gnome.SessionManager", "UnInhibit",
            g_variant_new("(u)", cookie), nullptr, G_DBUS_CALL_FLAGS_NONE, 2000,
            nullptr, nullptr);
        (void)fallback_reply;
      }
    }
    return true;
  }

  if (wakelock_backend_ != WakelockBackend::kNone) {
    return true;
  }

  g_autoptr(GDBusConnection) conn = nullptr;
  if (bus_connection_ != nullptr) {
    conn = G_DBUS_CONNECTION(g_object_ref(bus_connection_));
  } else {
    conn = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  }
  if (conn == nullptr) {
    return false;
  }

  {
    g_autoptr(GError) err = nullptr;
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        conn, "org.freedesktop.ScreenSaver", "/org/freedesktop/ScreenSaver",
        "org.freedesktop.ScreenSaver", "Inhibit",
        g_variant_new("(ss)", "Fira Player", "Video playback"),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, &err);
    if (reply != nullptr) {
      guint32 cookie = 0;
      g_variant_get(reply, "(u)", &cookie);
      wakelock_cookie_ = cookie;
      wakelock_backend_ = WakelockBackend::kFreedesktopScreenSaver;
      return true;
    }
  }

  {
    g_autoptr(GError) err = nullptr;
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        conn, "org.gnome.SessionManager", "/org/gnome/SessionManager",
        "org.gnome.SessionManager", "Inhibit",
        g_variant_new("(susu)", "Fira Player", static_cast<guint32>(0),
                      "Video playback", static_cast<guint32>(8)),
        G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, &err);
    if (reply != nullptr) {
      guint32 cookie = 0;
      g_variant_get(reply, "(u)", &cookie);
      wakelock_cookie_ = cookie;
      wakelock_backend_ = WakelockBackend::kGnomeSessionManager;
      return true;
    }
  }

  return false;
}

FlValue* DesktopPlatformLinux::SetAutoFrameRate(double fps) {
  GdkDisplay* display = gdk_display_get_default();
  if (IsWaylandDisplay(display)) {
    return MakeAfrResult(false, 0.0, 0.0, "wayland_unsupported");
  }
  if (!std::isfinite(fps) || fps < 10.0 || fps > 240.0) {
    return MakeAfrResult(false, 0.0, 0.0, "invalid_fps");
  }

#ifndef GDK_WINDOWING_X11
  return MakeAfrResult(false, 0.0, 0.0, "x11_unavailable");
#else
  if (display == nullptr || !GDK_IS_X11_DISPLAY(display)) {
    return MakeAfrResult(false, 0.0, 0.0, "x11_unavailable");
  }

  if (xrandr_lib_ == nullptr) {
    xrandr_lib_ = dlopen("libXrandr.so.2", RTLD_LAZY | RTLD_LOCAL);
  }
  XRandrApi api;
  if (!api.Load(xrandr_lib_)) {
    return MakeAfrResult(false, 0.0, 0.0, "xrandr_unavailable");
  }

  Display* xdisplay = gdk_x11_display_get_xdisplay(display);
  if (xdisplay == nullptr) {
    return MakeAfrResult(false, 0.0, 0.0, "x11_unavailable");
  }

  int event_base = 0;
  int error_base = 0;
  if (!api.query_extension(xdisplay, &event_base, &error_base)) {
    return MakeAfrResult(false, 0.0, 0.0, "xrandr_unavailable");
  }

  Window root = DefaultRootWindow(xdisplay);
  XRRScreenResources* resources = api.FetchResources(xdisplay, root);
  if (resources == nullptr) {
    return MakeAfrResult(false, 0.0, 0.0, "modes_unavailable");
  }

  int center_x = 0;
  int center_y = 0;
  bool has_center = false;
  if (window_ != nullptr) {
    gint win_x = 0;
    gint win_y = 0;
    gint win_w = 0;
    gint win_h = 0;
    gtk_window_get_position(window_, &win_x, &win_y);
    gtk_window_get_size(window_, &win_w, &win_h);
    GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window_));
    gint scale = 1;
    if (gdk_win != nullptr) {
      scale = std::max<gint>(1, gdk_window_get_scale_factor(gdk_win));
    }
    center_x = (win_x + win_w / 2) * scale;
    center_y = (win_y + win_h / 2) * scale;
    has_center = true;
  }

  RROutput primary_output = 0;
  if (api.get_output_primary != nullptr) {
    primary_output = api.get_output_primary(xdisplay, root);
  }

  RRCrtc target_crtc = 0;
  RRCrtc primary_crtc = 0;
  RRCrtc first_active_crtc = 0;
  for (int i = 0; i < resources->ncrtc; ++i) {
    RRCrtc crtc = resources->crtcs[i];
    XRRCrtcInfo* info = api.get_crtc_info(xdisplay, resources, crtc);
    if (info == nullptr) continue;
    const bool active =
        info->mode != 0 && info->noutput > 0 && info->width > 0 && info->height > 0;
    if (active) {
      if (first_active_crtc == 0) {
        first_active_crtc = crtc;
      }
      if (primary_output != 0 && primary_crtc == 0) {
        for (int j = 0; j < info->noutput; ++j) {
          if (info->outputs[j] == primary_output) {
            primary_crtc = crtc;
            break;
          }
        }
      }
      if (has_center && target_crtc == 0) {
        if (center_x >= info->x &&
            center_x < info->x + static_cast<int>(info->width) &&
            center_y >= info->y &&
            center_y < info->y + static_cast<int>(info->height)) {
          target_crtc = crtc;
        }
      }
    }
    api.free_crtc_info(info);
    if (target_crtc != 0) break;
  }

  if (target_crtc == 0) {
    target_crtc = primary_crtc != 0 ? primary_crtc : first_active_crtc;
  }
  if (target_crtc == 0) {
    api.free_screen_resources(resources);
    return MakeAfrResult(false, 0.0, 0.0, "display_mode_unavailable");
  }

  if (has_saved_xrandr_mode_ && saved_xrandr_crtc_ != target_crtc) {
    api.free_screen_resources(resources);
    RestoreDisplayMode();
    resources = api.FetchResources(xdisplay, root);
    if (resources == nullptr) {
      return MakeAfrResult(false, 0.0, 0.0, "modes_unavailable");
    }
  }

  XRRCrtcInfo* crtc_info = api.get_crtc_info(xdisplay, resources, target_crtc);
  if (crtc_info == nullptr || crtc_info->mode == 0 || crtc_info->noutput <= 0) {
    if (crtc_info != nullptr) api.free_crtc_info(crtc_info);
    api.free_screen_resources(resources);
    return MakeAfrResult(false, 0.0, 0.0, "display_mode_unavailable");
  }

  const XRRModeInfo* current_mode =
      FindXrandrModeById(resources, crtc_info->mode);
  const double current_hz =
      current_mode != nullptr ? ComputeXrandrModeRefreshHz(*current_mode) : 0.0;
  const double original_hz =
      has_saved_xrandr_mode_ ? saved_xrandr_hz_ : current_hz;
  const unsigned int target_width =
      current_mode != nullptr ? current_mode->width : crtc_info->width;
  const unsigned int target_height =
      current_mode != nullptr ? current_mode->height : crtc_info->height;

  // Collect modes supported by every output driven by this CRTC.
  std::vector<RRMode> candidate_mode_ids;
  bool first_output_loaded = false;
  for (int i = 0; i < crtc_info->noutput; ++i) {
    XRROutputInfo* out_info =
        api.get_output_info(xdisplay, resources, crtc_info->outputs[i]);
    if (out_info == nullptr) continue;
    if (!first_output_loaded) {
      first_output_loaded = true;
      if (out_info->modes != nullptr && out_info->nmode > 0) {
        candidate_mode_ids.assign(out_info->modes,
                                  out_info->modes + out_info->nmode);
      }
    } else if (out_info->modes == nullptr || out_info->nmode <= 0) {
      candidate_mode_ids.clear();
    } else {
      std::vector<RRMode> intersected;
      for (RRMode mode_id : candidate_mode_ids) {
        for (int m = 0; m < out_info->nmode; ++m) {
          if (out_info->modes[m] == mode_id) {
            intersected.push_back(mode_id);
            break;
          }
        }
      }
      candidate_mode_ids.swap(intersected);
    }
    api.free_output_info(out_info);
  }

  RRMode best_mode_id = 0;
  double best_hz = 0.0;
  bool best_precise = false;
  int best_multiple = std::numeric_limits<int>::max();
  double best_rel_error = std::numeric_limits<double>::max();

  for (RRMode mode_id : candidate_mode_ids) {
    const XRRModeInfo* mode = FindXrandrModeById(resources, mode_id);
    if (mode == nullptr) continue;
    if (mode->width != target_width || mode->height != target_height) continue;
    const double hz = ComputeXrandrModeRefreshHz(*mode);
    if (!std::isfinite(hz) || hz < 15.0 || hz > 480.0 || hz < fps * 0.99) {
      continue;
    }
    const int multiple = static_cast<int>(std::lround(hz / fps));
    if (multiple < 1 || multiple > 8) continue;
    const double expected = static_cast<double>(multiple) * fps;
    const double rel_error = std::fabs(hz - expected) / expected;
    if (rel_error > 0.005) continue;

    const bool is_precise = rel_error <= 0.0005;
    bool is_better = false;
    if (best_mode_id == 0) {
      is_better = true;
    } else if (is_precise != best_precise) {
      is_better = is_precise;
    } else if (multiple != best_multiple) {
      is_better = multiple < best_multiple;
    } else {
      is_better = rel_error < best_rel_error;
    }

    if (is_better) {
      best_mode_id = mode_id;
      best_hz = hz;
      best_precise = is_precise;
      best_multiple = multiple;
      best_rel_error = rel_error;
    }
  }

  if (best_mode_id == 0) {
    api.free_crtc_info(crtc_info);
    api.free_screen_resources(resources);
    return MakeAfrResult(false, 0.0, original_hz, "no_matching_mode");
  }

  if (best_mode_id == crtc_info->mode ||
      (current_hz > 0.0 && std::fabs(best_hz - current_hz) < 0.05)) {
    api.free_crtc_info(crtc_info);
    api.free_screen_resources(resources);
    return MakeAfrResult(true, best_hz, original_hz, "already_matched");
  }

  const bool newly_saved = !has_saved_xrandr_mode_;
  if (newly_saved) {
    saved_xrandr_crtc_ = static_cast<unsigned long>(target_crtc);
    saved_xrandr_mode_ = static_cast<unsigned long>(crtc_info->mode);
    saved_xrandr_x_ = crtc_info->x;
    saved_xrandr_y_ = crtc_info->y;
    saved_xrandr_rotation_ = static_cast<unsigned short>(crtc_info->rotation);
    saved_xrandr_hz_ = current_hz;
    saved_xrandr_outputs_.clear();
    saved_xrandr_outputs_.reserve(static_cast<size_t>(crtc_info->noutput));
    for (int i = 0; i < crtc_info->noutput; ++i) {
      saved_xrandr_outputs_.push_back(
          static_cast<unsigned long>(crtc_info->outputs[i]));
    }
    has_saved_xrandr_mode_ = true;
  }

  const Status status = api.set_crtc_config(
      xdisplay, resources, target_crtc, CurrentTime, crtc_info->x, crtc_info->y,
      best_mode_id, crtc_info->rotation, crtc_info->outputs,
      crtc_info->noutput);

  api.free_crtc_info(crtc_info);
  api.free_screen_resources(resources);

  if (status != RRSetConfigSuccess) {
    if (newly_saved) {
      has_saved_xrandr_mode_ = false;
      saved_xrandr_outputs_.clear();
    }
    return MakeAfrResult(false, 0.0, original_hz, "xrandr_set_failed");
  }

  return MakeAfrResult(true, best_hz, original_hz, "linux_xrandr");
#endif  // GDK_WINDOWING_X11
}

bool DesktopPlatformLinux::RestoreDisplayMode() {
  if (!has_saved_xrandr_mode_) {
    return true;
  }
  const unsigned long crtc = saved_xrandr_crtc_;
  const unsigned long mode = saved_xrandr_mode_;
  const int x = saved_xrandr_x_;
  const int y = saved_xrandr_y_;
  const unsigned short rotation = saved_xrandr_rotation_;
  std::vector<unsigned long> outputs_copy = saved_xrandr_outputs_;

  has_saved_xrandr_mode_ = false;
  saved_xrandr_crtc_ = 0;
  saved_xrandr_mode_ = 0;
  saved_xrandr_x_ = 0;
  saved_xrandr_y_ = 0;
  saved_xrandr_rotation_ = 1;
  saved_xrandr_hz_ = 0.0;
  saved_xrandr_outputs_.clear();

#ifndef GDK_WINDOWING_X11
  (void)crtc;
  (void)mode;
  (void)x;
  (void)y;
  (void)rotation;
  (void)outputs_copy;
  return false;
#else
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr || IsWaylandDisplay(display) ||
      !GDK_IS_X11_DISPLAY(display)) {
    return false;
  }
  if (xrandr_lib_ == nullptr) {
    xrandr_lib_ = dlopen("libXrandr.so.2", RTLD_LAZY | RTLD_LOCAL);
  }
  XRandrApi api;
  if (!api.Load(xrandr_lib_)) {
    return false;
  }
  Display* xdisplay = gdk_x11_display_get_xdisplay(display);
  if (xdisplay == nullptr) {
    return false;
  }
  Window root = DefaultRootWindow(xdisplay);
  XRRScreenResources* resources = api.FetchResources(xdisplay, root);
  if (resources == nullptr) {
    return false;
  }

  std::vector<RROutput> rr_outputs;
  rr_outputs.reserve(outputs_copy.size());
  for (unsigned long out_id : outputs_copy) {
    rr_outputs.push_back(static_cast<RROutput>(out_id));
  }

  const Status status = api.set_crtc_config(
      xdisplay, resources, static_cast<RRCrtc>(crtc), CurrentTime, x, y,
      static_cast<RRMode>(mode), static_cast<Rotation>(rotation),
      rr_outputs.empty() ? nullptr : rr_outputs.data(),
      static_cast<int>(rr_outputs.size()));
  api.free_screen_resources(resources);
  return status == RRSetConfigSuccess;
#endif  // GDK_WINDOWING_X11
}
