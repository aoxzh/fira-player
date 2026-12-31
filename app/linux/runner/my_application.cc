#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "desktop_platform_linux.h"
#include "flutter/generated_plugin_registrant.h"
#include "wayland_hdr_surface_controller.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  gchar* initial_deep_link;
  GtkWindow* window;
  FlView* view;
  DesktopPlatformLinux* desktop_platform;
  WaylandHdrSurfaceController* wayland_hdr;
  GtkCssProvider* hdr_css_provider;
  GtkCssProvider* window_css_provider;
  FlMethodChannel* file_drop_channel;
  FlMethodChannel* deep_link_channel;
  FlMethodChannel* window_channel;
  gboolean integrated_chrome;
  gboolean compact_window;
};

static gboolean is_tiling_desktop_token(const gchar* token) {
  static const char* const kTilingWms[] = {
      "i3",         "sway",     "hyprland", "bspwm",      "dwm",
      "awesome",    "river",    "qtile",    "xmonad",     "herbstluftwm",
      "leftwm",     "niri",     "ratpoison", "spectrwm",
  };
  for (gsize i = 0; i < G_N_ELEMENTS(kTilingWms); ++i) {
    if (g_strcmp0(token, kTilingWms[i]) == 0) {
      return TRUE;
    }
  }
  return FALSE;
}

static gboolean env_is_truthy(const gchar* value) {
  if (value == nullptr) {
    return FALSE;
  }
  g_autofree gchar* trimmed = g_strdup(value);
  g_strstrip(trimmed);
  return g_ascii_strcasecmp(trimmed, "1") == 0 ||
         g_ascii_strcasecmp(trimmed, "true") == 0 ||
         g_ascii_strcasecmp(trimmed, "yes") == 0;
}

static gboolean env_is_falsy(const gchar* value) {
  if (value == nullptr) {
    return FALSE;
  }
  g_autofree gchar* trimmed = g_strdup(value);
  g_strstrip(trimmed);
  return g_ascii_strcasecmp(trimmed, "0") == 0 ||
         g_ascii_strcasecmp(trimmed, "false") == 0 ||
         g_ascii_strcasecmp(trimmed, "no") == 0;
}

// Decides whether to hide the native GTK titlebar in favor of Fira Player's
// integrated Flutter CSD chrome. Mirrors `shouldUseLinuxIntegratedChrome()` in
// `app/lib/src/platform/linux_window_chrome.dart`.
static gboolean should_use_integrated_chrome() {
  if (env_is_truthy(g_getenv("FIRA_NATIVE_TITLEBAR"))) {
    return FALSE;
  }
  const gchar* csd_override = g_getenv("FIRA_LINUX_CSD");
  if (env_is_falsy(csd_override)) {
    return FALSE;
  }
  if (env_is_truthy(csd_override)) {
    return TRUE;
  }

  static const char* const kTilingEnvVars[] = {
      "SWAYSOCK",
      "HYPRLAND_INSTANCE_SIGNATURE",
      "I3SOCK",
  };
  for (gsize i = 0; i < G_N_ELEMENTS(kTilingEnvVars); ++i) {
    const gchar* v = g_getenv(kTilingEnvVars[i]);
    if (v != nullptr && v[0] != '\0') {
      return FALSE;
    }
  }

  static const char* const kDesktopEnvVars[] = {
      "XDG_CURRENT_DESKTOP",
      "XDG_SESSION_DESKTOP",
      "DESKTOP_SESSION",
  };
  for (gsize i = 0; i < G_N_ELEMENTS(kDesktopEnvVars); ++i) {
    const gchar* raw = g_getenv(kDesktopEnvVars[i]);
    if (raw == nullptr || raw[0] == '\0') {
      continue;
    }
    gchar** parts = g_strsplit(raw, ":", -1);
    gboolean is_tiling = FALSE;
    for (int j = 0; parts != nullptr && parts[j] != nullptr; ++j) {
      g_autofree gchar* lowered = g_ascii_strdown(parts[j], -1);
      g_strstrip(lowered);
      if (is_tiling_desktop_token(lowered)) {
        is_tiling = TRUE;
        break;
      }
    }
    g_strfreev(parts);
    if (is_tiling) {
      return FALSE;
    }
  }
  return TRUE;
}

static gboolean is_hdr_transparent_active(MyApplication* self) {
  if (self->window != nullptr &&
      gtk_style_context_has_class(
          gtk_widget_get_style_context(GTK_WIDGET(self->window)),
          "fira-hdr-transparent")) {
    return TRUE;
  }
  if (self->view != nullptr &&
      gtk_style_context_has_class(
          gtk_widget_get_style_context(GTK_WIDGET(self->view)),
          "fira-hdr-transparent")) {
    return TRUE;
  }
  return FALSE;
}

static void apply_window_min_size(MyApplication* self, gboolean compact) {
  if (self->window == nullptr) {
    return;
  }
  self->compact_window = compact;
  GdkGeometry min_geom{};
  min_geom.min_width = compact ? 200 : 960;
  min_geom.min_height = compact ? 72 : 620;
  gtk_window_set_geometry_hints(self->window, nullptr, &min_geom,
                                GDK_HINT_MIN_SIZE);
}

// Updates GTK dark theme preference and window background while strictly
// preserving Wayland HDR `.fira-hdr-transparent` window transparency.
static void apply_window_appearance(MyApplication* self, gboolean dark) {
  GtkSettings* settings = gtk_settings_get_default();
  if (settings != nullptr) {
    g_object_set(G_OBJECT(settings), "gtk-application-prefer-dark-theme",
                 dark ? TRUE : FALSE, nullptr);
  }

  const gchar* bg_hex = dark ? "#07070A" : "#FAF8F5";
  if (self->view != nullptr && !is_hdr_transparent_active(self)) {
    GdkRGBA background_color;
    gdk_rgba_parse(&background_color, bg_hex);
    fl_view_set_background_color(self->view, &background_color);
  }

  if (self->window != nullptr) {
    if (self->window_css_provider == nullptr) {
      self->window_css_provider = gtk_css_provider_new();
      gtk_style_context_add_provider(
          gtk_widget_get_style_context(GTK_WIDGET(self->window)),
          GTK_STYLE_PROVIDER(self->window_css_provider),
          GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    }
    g_autofree gchar* css = g_strdup_printf(
        "window:not(.fira-hdr-transparent) { background-color: %s; }", bg_hex);
    gtk_css_provider_load_from_data(self->window_css_provider, css, -1,
                                    nullptr);
  }
}

static void clear_window_resources(MyApplication* self) {
  if (self->wayland_hdr != nullptr) {
    self->wayland_hdr->Shutdown();
    delete self->wayland_hdr;
    self->wayland_hdr = nullptr;
  }
  g_clear_object(&self->hdr_css_provider);
  g_clear_object(&self->window_css_provider);
  if (self->deep_link_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->deep_link_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->deep_link_channel);
  }
  if (self->window_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->window_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->window_channel);
  }
  g_clear_object(&self->file_drop_channel);
  if (self->desktop_platform != nullptr) {
    self->desktop_platform->Shutdown();
    delete self->desktop_platform;
    self->desktop_platform = nullptr;
  }
  self->view = nullptr;
  self->window = nullptr;
}

static void on_window_destroy(GtkWidget* /*widget*/, gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  clear_window_resources(self);
}

static void window_method_call_cb(FlMethodChannel* /*channel*/,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  auto* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "setWindowTitle") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_STRING) {
      const gchar* title = fl_value_get_string(args);
      if (title != nullptr && title[0] != '\0' && self->window != nullptr) {
        gtk_window_set_title(self->window, title);
      }
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "setDarkCaption") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      apply_window_appearance(self, fl_value_get_bool(args) ? TRUE : FALSE);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "isIntegratedChrome") == 0) {
    g_autoptr(FlValue) result =
        fl_value_new_bool(self->integrated_chrome != FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "setCompactWindow") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      apply_window_min_size(self, fl_value_get_bool(args) ? TRUE : FALSE);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "closeWindow") == 0) {
    if (self->window != nullptr) {
      gtk_window_close(self->window);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when files or URIs are dragged and dropped onto the Linux GTK window.
static void on_drag_data_received(GtkWidget* widget,
                                  GdkDragContext* context,
                                  gint x,
                                  gint y,
                                  GtkSelectionData* selection_data,
                                  guint info,
                                  guint time,
                                  gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  gboolean success = FALSE;
  if (selection_data != nullptr && self->file_drop_channel != nullptr) {
    gchar** uris = gtk_selection_data_get_uris(selection_data);
    if (uris != nullptr) {
      g_autoptr(FlValue) list = fl_value_new_list();
      for (gchar** p = uris; *p != nullptr; ++p) {
        if (**p == '\0') continue;
        g_autofree gchar* local_path =
            g_filename_from_uri(*p, nullptr, nullptr);
        if (local_path != nullptr && *local_path != '\0') {
          fl_value_append_take(list, fl_value_new_string(local_path));
        } else {
          fl_value_append_take(list, fl_value_new_string(*p));
        }
      }
      if (fl_value_get_length(list) > 0) {
        fl_method_channel_invoke_method(self->file_drop_channel,
                                        "onFilesDropped", list, nullptr,
                                        nullptr, nullptr);
        success = TRUE;
      }
      g_strfreev(uris);
    }
  }
  gtk_drag_finish(context, success, FALSE, time);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void deep_link_method_call_cb(FlMethodChannel* channel,
                                     FlMethodCall* method_call,
                                     gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "getInitialDeepLink") == 0) {
    g_autoptr(FlValue) result =
        (self->initial_deep_link != nullptr && *self->initial_deep_link != '\0')
            ? fl_value_new_string(self->initial_deep_link)
            : fl_value_new_null();
    g_clear_pointer(&self->initial_deep_link, g_free);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  g_signal_connect(window, "destroy", G_CALLBACK(on_window_destroy), self);
  gtk_window_set_default_size(window, 1280, 720);
  apply_window_min_size(self, FALSE);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "Fira Player");
  self->integrated_chrome = should_use_integrated_chrome();
  if (self->integrated_chrome) {
    gtk_window_set_decorated(window, FALSE);
  }

  // Enable RGBA visual before realization so the window can become transparent
  // when Wayland HDR10 subsurface playback is active beneath Flutter's UI.
  GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
  if (screen != nullptr) {
    GdkVisual* rgba_visual = gdk_screen_get_rgba_visual(screen);
    if (rgba_visual != nullptr && gdk_screen_is_composited(screen)) {
      gtk_widget_set_visual(GTK_WIDGET(window), rgba_visual);
    }
    if (self->hdr_css_provider == nullptr) {
      self->hdr_css_provider = gtk_css_provider_new();
      gtk_css_provider_load_from_data(
          self->hdr_css_provider,
          "window.fira-hdr-transparent, .fira-hdr-transparent {"
          " background-color: transparent; }",
          -1, nullptr);
      gtk_style_context_add_provider_for_screen(
          screen, GTK_STYLE_PROVIDER(self->hdr_css_provider),
          GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    }
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  self->view = view;
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  apply_window_appearance(self, TRUE);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  if (self->wayland_hdr != nullptr) {
    self->wayland_hdr->Shutdown();
    delete self->wayland_hdr;
    self->wayland_hdr = nullptr;
  }
  self->wayland_hdr = new WaylandHdrSurfaceController(
      window, view, fl_engine_get_binary_messenger(fl_view_get_engine(view)));

  g_clear_object(&self->file_drop_channel);
  g_autoptr(FlStandardMethodCodec) drop_codec = fl_standard_method_codec_new();
  self->file_drop_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.fira.player/file_drop", FL_METHOD_CODEC(drop_codec));

  if (self->deep_link_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->deep_link_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->deep_link_channel);
  }
  g_autoptr(FlStandardMethodCodec) deep_link_codec =
      fl_standard_method_codec_new();
  self->deep_link_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.fira.player/deep_link", FL_METHOD_CODEC(deep_link_codec));
  fl_method_channel_set_method_call_handler(
      self->deep_link_channel, deep_link_method_call_cb, self, nullptr);

  if (self->window_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->window_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->window_channel);
  }
  g_autoptr(FlStandardMethodCodec) window_codec =
      fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.fira.player/window", FL_METHOD_CODEC(window_codec));
  fl_method_channel_set_method_call_handler(
      self->window_channel, window_method_call_cb, self, nullptr);

  static GtkTargetEntry drop_targets[] = {
      {const_cast<gchar*>("text/uri-list"), 0, 0},
  };
  gtk_drag_dest_set(GTK_WIDGET(view), GTK_DEST_DEFAULT_ALL, drop_targets,
                    G_N_ELEMENTS(drop_targets), GDK_ACTION_COPY);
  g_signal_connect(GTK_WIDGET(view), "drag-data-received",
                   G_CALLBACK(on_drag_data_received), self);

  if (self->desktop_platform != nullptr) {
    delete self->desktop_platform;
    self->desktop_platform = nullptr;
  }
  self->desktop_platform = new DesktopPlatformLinux(
      window, fl_engine_get_binary_messenger(fl_view_get_engine(view)));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name and normalize any
  // file:// CLI launch arguments so desktop "Open With" works seamlessly.
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_pointer(&self->initial_deep_link, g_free);
  if (*arguments != nullptr && (*arguments)[0] != nullptr) {
    GPtrArray* forwarded = g_ptr_array_new();
    for (gchar** arg = *arguments + 1; *arg != nullptr; ++arg) {
      if (**arg == '\0') continue;
      if (g_ascii_strncasecmp(*arg, "fira://", 7) == 0) {
        if (self->initial_deep_link == nullptr) {
          self->initial_deep_link = g_strdup(*arg);
        }
        continue;
      }
      if (g_str_has_prefix(*arg, "file://")) {
        gchar* local_path = g_filename_from_uri(*arg, nullptr, nullptr);
        if (local_path != nullptr && *local_path != '\0') {
          g_ptr_array_add(forwarded, local_path);
          continue;
        }
        g_free(local_path);
      }
      g_ptr_array_add(forwarded, g_strdup(*arg));
    }
    g_ptr_array_add(forwarded, nullptr);
    self->dart_entrypoint_arguments =
        reinterpret_cast<gchar**>(g_ptr_array_free(forwarded, FALSE));
  }

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  clear_window_resources(self);
  g_clear_pointer(&self->initial_deep_link, g_free);

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  clear_window_resources(self);
  g_clear_pointer(&self->initial_deep_link, g_free);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
