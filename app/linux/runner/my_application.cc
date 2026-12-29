#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "desktop_platform_linux.h"
#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  gchar* initial_deep_link;
  DesktopPlatformLinux* desktop_platform;
  FlMethodChannel* hdr_channel;
  FlMethodChannel* file_drop_channel;
  FlMethodChannel* deep_link_channel;
};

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

// Handle "dev.fira.player/native_hdr_surface": GTK3 FlView renders into an opaque
// GtkGLArea, so Linux safely reports supported=false and keeps libmpv texture mode
// with full libplacebo HDR tone-mapping without obscuring Flutter OSD overlays.
static void hdr_surface_method_call_cb(FlMethodChannel* channel,
                                       FlMethodCall* method_call,
                                       gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "attach") == 0) {
    g_autoptr(FlValue) result = fl_value_new_map();
    fl_value_set_string_take(result, "supported", fl_value_new_bool(FALSE));
    fl_value_set_string_take(result, "backend", fl_value_new_string("libmpv"));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (strcmp(method, "detach") == 0 ||
             strcmp(method, "setRect") == 0 ||
             strcmp(method, "setVisible") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(TRUE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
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
  gtk_window_set_default_size(window, 1280, 720);
  GdkGeometry min_geom{};
  min_geom.min_width = 960;
  min_geom.min_height = 620;
  gtk_window_set_geometry_hints(window, nullptr, &min_geom, GDK_HINT_MIN_SIZE);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "Fira Player");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  if (self->hdr_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->hdr_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->hdr_channel);
  }
  g_autoptr(FlStandardMethodCodec) hdr_codec = fl_standard_method_codec_new();
  self->hdr_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "dev.fira.player/native_hdr_surface", FL_METHOD_CODEC(hdr_codec));
  fl_method_channel_set_method_call_handler(
      self->hdr_channel, hdr_surface_method_call_cb, nullptr, nullptr);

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
  if (self->hdr_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->hdr_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->hdr_channel);
  }
  if (self->deep_link_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->deep_link_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->deep_link_channel);
  }
  g_clear_pointer(&self->initial_deep_link, g_free);
  g_clear_object(&self->file_drop_channel);
  if (self->desktop_platform != nullptr) {
    self->desktop_platform->Shutdown();
    delete self->desktop_platform;
    self->desktop_platform = nullptr;
  }

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->hdr_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->hdr_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->hdr_channel);
  }
  if (self->deep_link_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->deep_link_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->deep_link_channel);
  }
  g_clear_pointer(&self->initial_deep_link, g_free);
  g_clear_object(&self->file_drop_channel);
  if (self->desktop_platform != nullptr) {
    self->desktop_platform->Shutdown();
    delete self->desktop_platform;
    self->desktop_platform = nullptr;
  }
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
