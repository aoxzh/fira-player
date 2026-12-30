#include "wayland_hdr_surface_controller.h"

#include <algorithm>
#include <cmath>
#include <cstring>

#if defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)
#include <dlfcn.h>
#include <unistd.h>

#include <gdk/gdkwayland.h>
#include <wayland-client.h>
#include <wayland-egl.h>

#if defined(FIRA_HAS_EPOXY)
#include <epoxy/egl.h>
#else
#include <EGL/egl.h>
#include <EGL/eglext.h>
#endif

extern "C" {
#include "protocols/color-management-v1-client-protocol.h"
}
#endif  // defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)

namespace {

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

FlValue* MakeX11UnsupportedCapabilityMap() {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "supported", fl_value_new_bool(FALSE));
  fl_value_set_string_take(map, "active", fl_value_new_bool(FALSE));
  fl_value_set_string_take(map, "acmActive", fl_value_new_bool(FALSE));
  fl_value_set_string_take(map, "sdrWhiteNits", fl_value_new_float(0.0));
  fl_value_set_string_take(map, "maxLuminanceNits", fl_value_new_float(0.0));
  fl_value_set_string_take(map, "backend", fl_value_new_string("x11"));
  fl_value_set_string_take(map, "renderMode", fl_value_new_string("none"));
  return map;
}

FlValue* MakeUnsupportedAttachMap(const char* backend,
                                  const char* render_mode) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "supported", fl_value_new_bool(FALSE));
  fl_value_set_string_take(map, "wid", fl_value_new_int(0));
  fl_value_set_string_take(map, "backend", fl_value_new_string(backend));
  fl_value_set_string_take(map, "renderMode", fl_value_new_string(render_mode));
  fl_value_set_string_take(map, "bitDepth", fl_value_new_int(0));
  fl_value_set_string_take(map, "hdrDisplayActive", fl_value_new_bool(FALSE));
  fl_value_set_string_take(map, "hdrSupported", fl_value_new_bool(FALSE));
  fl_value_set_string_take(map, "acmActive", fl_value_new_bool(FALSE));
  fl_value_set_string_take(map, "sdrWhiteNits", fl_value_new_float(0.0));
  fl_value_set_string_take(map, "maxLuminanceNits", fl_value_new_float(0.0));
  fl_value_set_string_take(map, "isQualcommAdreno", fl_value_new_bool(FALSE));
  return map;
}

#if defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)

bool GetMapString(FlValue* map, const char* key, std::string* out) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  FlValue* val = fl_value_lookup_string(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_STRING) {
    const gchar* s = fl_value_get_string(val);
    *out = (s != nullptr) ? std::string(s) : std::string();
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

// Verified Khronos EGL extension constants from <EGL/egl.h> & <EGL/eglext.h>.
#ifndef EGL_PLATFORM_WAYLAND_KHR
#define EGL_PLATFORM_WAYLAND_KHR 0x31D8
#endif
#ifndef EGL_PLATFORM_WAYLAND_EXT
#define EGL_PLATFORM_WAYLAND_EXT 0x31D8
#endif
#ifndef EGL_COLOR_COMPONENT_TYPE_EXT
#define EGL_COLOR_COMPONENT_TYPE_EXT 0x3339
#endif
#ifndef EGL_COLOR_COMPONENT_TYPE_FIXED_EXT
#define EGL_COLOR_COMPONENT_TYPE_FIXED_EXT 0x333A
#endif
#ifndef EGL_COLOR_COMPONENT_TYPE_FLOAT_EXT
#define EGL_COLOR_COMPONENT_TYPE_FLOAT_EXT 0x333B
#endif
#ifndef EGL_CONTEXT_MAJOR_VERSION_KHR
#define EGL_CONTEXT_MAJOR_VERSION_KHR 0x3098
#endif
#ifndef EGL_CONTEXT_MINOR_VERSION_KHR
#define EGL_CONTEXT_MINOR_VERSION_KHR 0x30FB
#endif
#ifndef EGL_CONTEXT_OPENGL_PROFILE_MASK_KHR
#define EGL_CONTEXT_OPENGL_PROFILE_MASK_KHR 0x30FD
#endif
#ifndef EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT_KHR
#define EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT_KHR 0x00000001
#endif
#ifndef EGL_OPENGL_ES3_BIT_KHR
#define EGL_OPENGL_ES3_BIT_KHR 0x00000040
#endif

// Verified upstream mpv/include/mpv/render.h & mpv/include/mpv/render_gl.h ABI.
enum FiraMpvRenderParamType {
  FIRA_MPV_RENDER_PARAM_INVALID = 0,
  FIRA_MPV_RENDER_PARAM_API_TYPE = 1,
  FIRA_MPV_RENDER_PARAM_OPENGL_INIT_PARAMS = 2,
  FIRA_MPV_RENDER_PARAM_OPENGL_FBO = 3,
  FIRA_MPV_RENDER_PARAM_FLIP_Y = 4,
  FIRA_MPV_RENDER_PARAM_DEPTH = 5,
  FIRA_MPV_RENDER_PARAM_ICC_PROFILE = 6,
  FIRA_MPV_RENDER_PARAM_AMBIENT_LIGHT = 7,
  FIRA_MPV_RENDER_PARAM_X11_DISPLAY = 8,
  FIRA_MPV_RENDER_PARAM_WL_DISPLAY = 9,
  FIRA_MPV_RENDER_PARAM_ADVANCED_CONTROL = 10,
  FIRA_MPV_RENDER_PARAM_NEXT_FRAME_INFO = 11,
  FIRA_MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME = 12,
  FIRA_MPV_RENDER_PARAM_SKIP_RENDERING = 13,
  FIRA_MPV_RENDER_PARAM_DRM_DISPLAY = 14,
  FIRA_MPV_RENDER_PARAM_DRM_DRAW_SURFACE_SIZE = 15,
  FIRA_MPV_RENDER_PARAM_DRM_DISPLAY_V2 = 16,
  FIRA_MPV_RENDER_PARAM_SW_SIZE = 17,
  FIRA_MPV_RENDER_PARAM_SW_FORMAT = 18,
  FIRA_MPV_RENDER_PARAM_SW_STRIDE = 19,
  FIRA_MPV_RENDER_PARAM_SW_POINTER = 20,
  FIRA_MPV_RENDER_PARAM_D3D11_INIT_PARAMS = 21,
  FIRA_MPV_RENDER_PARAM_D3D11_FBO = 22,
  FIRA_MPV_RENDER_PARAM_RENDERER = 23,
};

constexpr uint64_t kFiraMpvRenderUpdateFrame = 1ULL << 0;
constexpr double kWaylandMinLumFactor = 10000.0;
constexpr uint32_t kHdrReferenceWhiteNits = 203u;
constexpr uint32_t kHdrPqMaxNits = 10000u;

struct FiraMpvRenderParam {
  FiraMpvRenderParamType type;
  void* data;
};

struct FiraMpvOpenglInitParams {
  void* (*get_proc_address)(void* ctx, const char* name);
  void* get_proc_address_ctx;
};

struct FiraMpvOpenglFbo {
  int fbo;
  int w;
  int h;
  int internal_format;
};

template <typename T>
bool LoadDynamicSymbol(void* handle, const char* name, T* out) {
  if (out == nullptr) return false;
  void* sym = dlsym(handle, name);
  if (sym == nullptr) return false;
  std::memcpy(out, &sym, sizeof(*out));
  return true;
}

int AlignDimensionToScale(int dim, int scale) {
  const int s = (scale > 1) ? scale : 1;
  const int clamped = (std::max)(dim, s);
  const int rem = clamped % s;
  return (rem == 0) ? clamped : (clamped + (s - rem));
}

bool HasEglExtension(EGLDisplay display, const char* ext) {
  const char* exts = eglQueryString(display, EGL_EXTENSIONS);
  if (exts == nullptr || ext == nullptr || *ext == '\0') {
    return false;
  }
  const size_t ext_len = std::strlen(ext);
  const char* p = exts;
  while ((p = std::strstr(p, ext)) != nullptr) {
    const bool start_ok = (p == exts) || (p[-1] == ' ');
    const char end_ch = p[ext_len];
    const bool end_ok = (end_ch == '\0') || (end_ch == ' ');
    if (start_ok && end_ok) {
      return true;
    }
    p += ext_len;
  }
  return false;
}

void* MpvEglGetProcAddress(void* /*ctx*/, const char* name) {
  if (name == nullptr) return nullptr;
  void* p = reinterpret_cast<void*>(eglGetProcAddress(name));
#if defined(__GLIBC__)
  if (p == nullptr) {
    p = dlsym(RTLD_DEFAULT, name);
  }
#endif
  return p;
}

// Obtains the Wayland EGLDisplay shared with GDK/Flutter.
// IMPORTANT: Never call eglTerminate() on this display!
EGLDisplay AcquireWaylandEglDisplay(struct wl_display* wl_dpy) {
  if (wl_dpy == nullptr) return EGL_NO_DISPLAY;

  EGLDisplay egl_dpy = EGL_NO_DISPLAY;
  if (HasEglExtension(EGL_NO_DISPLAY, "EGL_EXT_platform_base") &&
      (HasEglExtension(EGL_NO_DISPLAY, "EGL_EXT_platform_wayland") ||
       HasEglExtension(EGL_NO_DISPLAY, "EGL_KHR_platform_wayland"))) {
    using GetPlatformDisplayExtFn =
        EGLDisplay (*)(EGLenum, void*, const EGLint*);
    GetPlatformDisplayExtFn get_platform_display_ext = nullptr;
    void* sym =
        reinterpret_cast<void*>(eglGetProcAddress("eglGetPlatformDisplayEXT"));
    if (sym != nullptr) {
      std::memcpy(&get_platform_display_ext, &sym,
                  sizeof(get_platform_display_ext));
      egl_dpy = get_platform_display_ext(EGL_PLATFORM_WAYLAND_EXT, wl_dpy,
                                         nullptr);
    }
  }
  if (egl_dpy == EGL_NO_DISPLAY) {
    egl_dpy = eglGetDisplay(reinterpret_cast<EGLNativeDisplayType>(wl_dpy));
  }
  if (egl_dpy == EGL_NO_DISPLAY) {
    return EGL_NO_DISPLAY;
  }
  if (eglQueryString(egl_dpy, EGL_VERSION) == nullptr) {
    EGLint major = 0;
    EGLint minor = 0;
    if (!eglInitialize(egl_dpy, &major, &minor)) {
      return EGL_NO_DISPLAY;
    }
  }
  return egl_dpy;
}

bool PickHighBitDepthEglConfig(EGLDisplay egl_dpy,
                               EGLint renderable_type,
                               bool want_float,
                               EGLConfig* out_config,
                               int* out_bit_depth) {
  if (egl_dpy == EGL_NO_DISPLAY || out_config == nullptr ||
      out_bit_depth == nullptr) {
    return false;
  }
  const bool has_float_ext =
      HasEglExtension(egl_dpy, "EGL_EXT_pixel_format_float");
  if (want_float && !has_float_ext) {
    return false;
  }

  const EGLint target_rgb = want_float ? 16 : 10;
  const EGLint alpha_candidates[2] = {want_float ? 16 : 2, 0};

  for (int a_idx = 0; a_idx < 2; ++a_idx) {
    std::vector<EGLint> attribs;
    attribs.push_back(EGL_SURFACE_TYPE);
    attribs.push_back(EGL_WINDOW_BIT);
    attribs.push_back(EGL_RENDERABLE_TYPE);
    attribs.push_back(renderable_type);
    attribs.push_back(EGL_RED_SIZE);
    attribs.push_back(target_rgb);
    attribs.push_back(EGL_GREEN_SIZE);
    attribs.push_back(target_rgb);
    attribs.push_back(EGL_BLUE_SIZE);
    attribs.push_back(target_rgb);
    attribs.push_back(EGL_ALPHA_SIZE);
    attribs.push_back(alpha_candidates[a_idx]);
    if (has_float_ext) {
      attribs.push_back(EGL_COLOR_COMPONENT_TYPE_EXT);
      attribs.push_back(want_float ? EGL_COLOR_COMPONENT_TYPE_FLOAT_EXT
                                   : EGL_COLOR_COMPONENT_TYPE_FIXED_EXT);
    }
    attribs.push_back(EGL_NONE);

    EGLint num_configs = 0;
    if (!eglChooseConfig(egl_dpy, attribs.data(), nullptr, 0, &num_configs) ||
        num_configs <= 0) {
      continue;
    }

    std::vector<EGLConfig> configs(static_cast<size_t>(num_configs));
    if (!eglChooseConfig(egl_dpy, attribs.data(), configs.data(), num_configs,
                         &num_configs) ||
        num_configs <= 0) {
      continue;
    }

    for (EGLint i = 0; i < num_configs; ++i) {
      EGLint r = 0;
      EGLint g = 0;
      EGLint b = 0;
      eglGetConfigAttrib(egl_dpy, configs[static_cast<size_t>(i)], EGL_RED_SIZE,
                         &r);
      eglGetConfigAttrib(egl_dpy, configs[static_cast<size_t>(i)],
                         EGL_GREEN_SIZE, &g);
      eglGetConfigAttrib(egl_dpy, configs[static_cast<size_t>(i)],
                         EGL_BLUE_SIZE, &b);
      if (r >= target_rgb && g >= target_rgb && b >= target_rgb) {
        if (has_float_ext) {
          EGLint comp_type = EGL_COLOR_COMPONENT_TYPE_FIXED_EXT;
          eglGetConfigAttrib(egl_dpy, configs[static_cast<size_t>(i)],
                             EGL_COLOR_COMPONENT_TYPE_EXT, &comp_type);
          const bool is_float_cfg =
              (comp_type == EGL_COLOR_COMPONENT_TYPE_FLOAT_EXT);
          if (is_float_cfg != want_float) {
            continue;
          }
        }
        *out_config = configs[static_cast<size_t>(i)];
        *out_bit_depth = want_float ? 16 : 10;
        return true;
      }
    }
  }
  return false;
}

bool HasAnyHighBitDepthEglConfig(EGLDisplay egl_dpy, int* out_bit_depth) {
  EGLConfig cfg = nullptr;
  int depth = 0;
  // Prefer 10-bit fixed (direct scanout friendly), then 16-bit float fallback;
  // prefer Desktop GL first, then GLES3 / GLES2.
  const EGLint apis[3] = {EGL_OPENGL_BIT, EGL_OPENGL_ES3_BIT_KHR,
                          EGL_OPENGL_ES2_BIT};
  for (int i = 0; i < 3; ++i) {
    if (PickHighBitDepthEglConfig(egl_dpy, apis[i], false, &cfg, &depth)) {
      if (out_bit_depth != nullptr) *out_bit_depth = depth;
      return true;
    }
    if (PickHighBitDepthEglConfig(egl_dpy, apis[i], true, &cfg, &depth)) {
      if (out_bit_depth != nullptr) *out_bit_depth = depth;
      return true;
    }
  }
  return false;
}

bool CreateHighBitDepthEglContext(EGLDisplay egl_dpy,
                                  EGLConfig* out_config,
                                  EGLContext* out_context,
                                  EGLenum* out_api,
                                  int* out_bit_depth) {
  const bool has_create_ctx =
      HasEglExtension(egl_dpy, "EGL_KHR_create_context") ||
      (eglQueryString(egl_dpy, EGL_VERSION) != nullptr &&
       std::strstr(eglQueryString(egl_dpy, EGL_VERSION), "1.5") != nullptr);

  // 1. Desktop OpenGL core profile (4.6 -> 3.2) for full libplacebo gpu-next
  //    compute shaders (matching media_kit_video/linux/video_output.cc).
  if (has_create_ctx) {
    for (int want_float = 0; want_float <= 1; ++want_float) {
      EGLConfig cfg = nullptr;
      int depth = 0;
      if (!PickHighBitDepthEglConfig(egl_dpy, EGL_OPENGL_BIT, want_float != 0,
                                     &cfg, &depth)) {
        continue;
      }
      if (!eglBindAPI(EGL_OPENGL_API)) {
        continue;
      }
      static const EGLint kGlVersions[][2] = {
          {4, 6}, {4, 5}, {4, 4}, {4, 3}, {4, 2}, {4, 1}, {4, 0}, {3, 3},
          {3, 2},
      };
      for (size_t i = 0; i < sizeof(kGlVersions) / sizeof(kGlVersions[0]);
           ++i) {
        const EGLint ctx_attribs[] = {
            EGL_CONTEXT_MAJOR_VERSION_KHR,
            kGlVersions[i][0],
            EGL_CONTEXT_MINOR_VERSION_KHR,
            kGlVersions[i][1],
            EGL_CONTEXT_OPENGL_PROFILE_MASK_KHR,
            EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT_KHR,
            EGL_NONE,
        };
        EGLContext ctx =
            eglCreateContext(egl_dpy, cfg, EGL_NO_CONTEXT, ctx_attribs);
        if (ctx != EGL_NO_CONTEXT) {
          *out_config = cfg;
          *out_context = ctx;
          *out_api = EGL_OPENGL_API;
          *out_bit_depth = depth;
          return true;
        }
      }
    }
  }

  // 2. OpenGL ES 3 / ES 2 fallback.
  if (eglBindAPI(EGL_OPENGL_ES_API)) {
    struct GlesCandidate {
      EGLint version;
      EGLint renderable_type;
    };
    const GlesCandidate candidates[2] = {
        {3, EGL_OPENGL_ES3_BIT_KHR},
        {2, EGL_OPENGL_ES2_BIT},
    };
    for (int c = 0; c < 2; ++c) {
      if (candidates[c].version > 2 && !has_create_ctx) continue;
      for (int want_float = 0; want_float <= 1; ++want_float) {
        EGLConfig cfg = nullptr;
        int depth = 0;
        if (!PickHighBitDepthEglConfig(egl_dpy, candidates[c].renderable_type,
                                       want_float != 0, &cfg, &depth)) {
          continue;
        }
        const EGLint ctx_attribs[] = {
            EGL_CONTEXT_CLIENT_VERSION,
            candidates[c].version,
            EGL_NONE,
        };
        EGLContext ctx =
            eglCreateContext(egl_dpy, cfg, EGL_NO_CONTEXT, ctx_attribs);
        if (ctx != EGL_NO_CONTEXT) {
          *out_config = cfg;
          *out_context = ctx;
          *out_api = EGL_OPENGL_ES_API;
          *out_bit_depth = depth;
          return true;
        }
      }
    }
  }
  return false;
}

// --- Wayland registry & color-management listener helpers ---

struct RegistryBindState {
  struct wl_compositor* compositor = nullptr;
  struct wl_subcompositor* subcompositor = nullptr;
  struct wp_color_manager_v1* color_manager = nullptr;
  uint32_t cm_version = 0;
};

void OnRegistryGlobal(void* data,
                      struct wl_registry* registry,
                      uint32_t id,
                      const char* interface,
                      uint32_t version) {
  auto* state = static_cast<RegistryBindState*>(data);
  if (state == nullptr || interface == nullptr) return;
  if (std::strcmp(interface, wl_compositor_interface.name) == 0 &&
      state->compositor == nullptr) {
    const uint32_t bind_ver = (std::min)(version, 4u);
    state->compositor = static_cast<struct wl_compositor*>(
        wl_registry_bind(registry, id, &wl_compositor_interface, bind_ver));
  } else if (std::strcmp(interface, wl_subcompositor_interface.name) == 0 &&
             state->subcompositor == nullptr) {
    state->subcompositor = static_cast<struct wl_subcompositor*>(
        wl_registry_bind(registry, id, &wl_subcompositor_interface, 1u));
  } else if (std::strcmp(interface, wp_color_manager_v1_interface.name) == 0 &&
             state->color_manager == nullptr) {
    const uint32_t bind_ver = (std::min)(version, 2u);
    state->color_manager = static_cast<struct wp_color_manager_v1*>(
        wl_registry_bind(registry, id, &wp_color_manager_v1_interface,
                         bind_ver));
    state->cm_version = bind_ver;
  }
}

void OnRegistryGlobalRemove(void* /*data*/,
                            struct wl_registry* /*registry*/,
                            uint32_t /*name*/) {}

const struct wl_registry_listener kRegistryListener = {
    OnRegistryGlobal,
    OnRegistryGlobalRemove,
};

struct ColorManagerCapsCollector {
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
  uint32_t chosen_intent = WP_COLOR_MANAGER_V1_RENDER_INTENT_PERCEPTUAL;
  bool has_any_intent = false;
};

void OnCmSupportedIntent(void* data,
                         struct wp_color_manager_v1* /*cm*/,
                         uint32_t render_intent) {
  auto* caps = static_cast<ColorManagerCapsCollector*>(data);
  if (caps == nullptr) return;
  if (!caps->has_any_intent) {
    caps->chosen_intent = render_intent;
    caps->has_any_intent = true;
  }
  if (render_intent == WP_COLOR_MANAGER_V1_RENDER_INTENT_PERCEPTUAL) {
    caps->supports_perceptual = true;
    caps->chosen_intent = WP_COLOR_MANAGER_V1_RENDER_INTENT_PERCEPTUAL;
  } else if (render_intent == WP_COLOR_MANAGER_V1_RENDER_INTENT_RELATIVE) {
    caps->supports_relative = true;
    if (!caps->supports_perceptual) {
      caps->chosen_intent = WP_COLOR_MANAGER_V1_RENDER_INTENT_RELATIVE;
    }
  }
}

void OnCmSupportedFeature(void* data,
                          struct wp_color_manager_v1* /*cm*/,
                          uint32_t feature) {
  auto* caps = static_cast<ColorManagerCapsCollector*>(data);
  if (caps == nullptr) return;
  switch (feature) {
    case WP_COLOR_MANAGER_V1_FEATURE_PARAMETRIC:
      caps->supports_parametric = true;
      break;
    case WP_COLOR_MANAGER_V1_FEATURE_SET_LUMINANCES:
      caps->supports_set_luminances = true;
      break;
    case WP_COLOR_MANAGER_V1_FEATURE_SET_MASTERING_DISPLAY_PRIMARIES:
      caps->supports_display_primaries = true;
      break;
    case WP_COLOR_MANAGER_V1_FEATURE_WINDOWS_SCRGB:
      caps->supports_scrgb = true;
      break;
    default:
      break;
  }
}

void OnCmSupportedTfNamed(void* data,
                          struct wp_color_manager_v1* /*cm*/,
                          uint32_t tf) {
  auto* caps = static_cast<ColorManagerCapsCollector*>(data);
  if (caps == nullptr) return;
  switch (tf) {
    case WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_ST2084_PQ:
      caps->supports_pq = true;
      break;
    case WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_HLG:
      caps->supports_hlg = true;
      break;
    case WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_BT1886:
      caps->supports_bt1886 = true;
      break;
    case WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_SRGB:
    case WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_COMPOUND_POWER_2_4:
      caps->supports_srgb_tf = true;
      break;
    default:
      break;
  }
}

void OnCmSupportedPrimariesNamed(void* data,
                                 struct wp_color_manager_v1* /*cm*/,
                                 uint32_t primaries) {
  auto* caps = static_cast<ColorManagerCapsCollector*>(data);
  if (caps == nullptr) return;
  switch (primaries) {
    case WP_COLOR_MANAGER_V1_PRIMARIES_BT2020:
      caps->supports_bt2020 = true;
      break;
    case WP_COLOR_MANAGER_V1_PRIMARIES_DISPLAY_P3:
      caps->supports_display_p3 = true;
      break;
    case WP_COLOR_MANAGER_V1_PRIMARIES_DCI_P3:
      caps->supports_dci_p3 = true;
      break;
    case WP_COLOR_MANAGER_V1_PRIMARIES_SRGB:
      caps->supports_srgb_prim = true;
      break;
    default:
      break;
  }
}

void OnCmDone(void* data, struct wp_color_manager_v1* /*cm*/) {
  auto* caps = static_cast<ColorManagerCapsCollector*>(data);
  if (caps != nullptr) {
    caps->done = true;
  }
}

// Field order verified from generated color-management-v1-client-protocol.h:
// supported_intent, supported_feature, supported_tf_named,
// supported_primaries_named, done
const struct wp_color_manager_v1_listener kColorManagerListener = {
    OnCmSupportedIntent,
    OnCmSupportedFeature,
    OnCmSupportedTfNamed,
    OnCmSupportedPrimariesNamed,
    OnCmDone,
};

struct ImageDescriptionWaitState {
  bool done = false;
  bool ready = false;
  bool failed = false;
};

void OnImageDescFailed(void* data,
                       struct wp_image_description_v1* /*desc*/,
                       uint32_t /*cause*/,
                       const char* /*msg*/) {
  auto* st = static_cast<ImageDescriptionWaitState*>(data);
  if (st != nullptr) {
    st->failed = true;
    st->done = true;
  }
}

void OnImageDescReady(void* data,
                      struct wp_image_description_v1* /*desc*/,
                      uint32_t /*identity*/) {
  auto* st = static_cast<ImageDescriptionWaitState*>(data);
  if (st != nullptr) {
    st->ready = true;
    st->done = true;
  }
}

void OnImageDescReady2(void* data,
                       struct wp_image_description_v1* /*desc*/,
                       uint32_t /*identity_hi*/,
                       uint32_t /*identity_lo*/) {
  auto* st = static_cast<ImageDescriptionWaitState*>(data);
  if (st != nullptr) {
    st->ready = true;
    st->done = true;
  }
}

// Field order verified from generated color-management-v1-client-protocol.h:
// failed, ready, ready2
const struct wp_image_description_v1_listener kImageDescListener = {
    OnImageDescFailed,
    OnImageDescReady,
    OnImageDescReady2,
};

bool WaitImageDescriptionReady(struct wl_display* wl_dpy,
                               struct wl_event_queue* queue,
                               struct wp_image_description_v1* desc) {
  if (wl_dpy == nullptr || queue == nullptr || desc == nullptr) {
    return false;
  }
  ImageDescriptionWaitState state;
  wp_image_description_v1_add_listener(desc, &kImageDescListener, &state);
  while (!state.done) {
    if (wl_display_dispatch_queue(wl_dpy, queue) < 0) {
      return false;
    }
  }
  return state.ready && !state.failed;
}

struct ImageDescriptionInfoCollector {
  bool done = false;
  uint32_t tf_named = 0;
  double min_luma = 0.0;
  double max_luma = 0.0;
  double ref_luma = 0.0;
  double target_min_luma = 0.0;
  double target_max_luma = 0.0;
};

void OnInfoDone(void* data, struct wp_image_description_info_v1* info) {
  auto* st = static_cast<ImageDescriptionInfoCollector*>(data);
  if (st != nullptr) {
    st->done = true;
  }
  if (info != nullptr) {
    wp_image_description_info_v1_destroy(info);
  }
}

void OnInfoIccFile(void* /*data*/,
                   struct wp_image_description_info_v1* /*info*/,
                   int32_t icc_fd,
                   uint32_t /*icc_size*/) {
  // Client owns the received fd; always close to avoid fd leaks.
  if (icc_fd >= 0) {
    ::close(icc_fd);
  }
}

void OnInfoPrimaries(void* /*data*/,
                     struct wp_image_description_info_v1* /*info*/,
                     int32_t /*r_x*/,
                     int32_t /*r_y*/,
                     int32_t /*g_x*/,
                     int32_t /*g_y*/,
                     int32_t /*b_x*/,
                     int32_t /*b_y*/,
                     int32_t /*w_x*/,
                     int32_t /*w_y*/) {}

void OnInfoPrimariesNamed(void* /*data*/,
                          struct wp_image_description_info_v1* /*info*/,
                          uint32_t /*primaries*/) {}

void OnInfoTfPower(void* /*data*/,
                   struct wp_image_description_info_v1* /*info*/,
                   uint32_t /*eexp*/) {}

void OnInfoTfNamed(void* data,
                   struct wp_image_description_info_v1* /*info*/,
                   uint32_t tf) {
  auto* st = static_cast<ImageDescriptionInfoCollector*>(data);
  if (st != nullptr) {
    st->tf_named = tf;
  }
}

void OnInfoLuminances(void* data,
                      struct wp_image_description_info_v1* /*info*/,
                      uint32_t min_lum,
                      uint32_t max_lum,
                      uint32_t reference_lum) {
  auto* st = static_cast<ImageDescriptionInfoCollector*>(data);
  if (st != nullptr) {
    st->min_luma = static_cast<double>(min_lum) / kWaylandMinLumFactor;
    st->max_luma = static_cast<double>(max_lum);
    st->ref_luma = static_cast<double>(reference_lum);
  }
}

void OnInfoTargetPrimaries(void* /*data*/,
                           struct wp_image_description_info_v1* /*info*/,
                           int32_t /*r_x*/,
                           int32_t /*r_y*/,
                           int32_t /*g_x*/,
                           int32_t /*g_y*/,
                           int32_t /*b_x*/,
                           int32_t /*b_y*/,
                           int32_t /*w_x*/,
                           int32_t /*w_y*/) {}

void OnInfoTargetLuminance(void* data,
                           struct wp_image_description_info_v1* /*info*/,
                           uint32_t min_lum,
                           uint32_t max_lum) {
  auto* st = static_cast<ImageDescriptionInfoCollector*>(data);
  if (st != nullptr) {
    st->target_min_luma = static_cast<double>(min_lum) / kWaylandMinLumFactor;
    st->target_max_luma = static_cast<double>(max_lum);
  }
}

void OnInfoTargetMaxCll(void* /*data*/,
                        struct wp_image_description_info_v1* /*info*/,
                        uint32_t /*max_cll*/) {}

void OnInfoTargetMaxFall(void* /*data*/,
                         struct wp_image_description_info_v1* /*info*/,
                         uint32_t /*max_fall*/) {}

// Field order verified from generated color-management-v1-client-protocol.h:
// done, icc_file, primaries, primaries_named, tf_power, tf_named, luminances,
// target_primaries, target_luminance, target_max_cll, target_max_fall
const struct wp_image_description_info_v1_listener kImageDescInfoListener = {
    OnInfoDone,
    OnInfoIccFile,
    OnInfoPrimaries,
    OnInfoPrimariesNamed,
    OnInfoTfPower,
    OnInfoTfNamed,
    OnInfoLuminances,
    OnInfoTargetPrimaries,
    OnInfoTargetLuminance,
    OnInfoTargetMaxCll,
    OnInfoTargetMaxFall,
};

#endif  // defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)

}  // namespace

WaylandHdrSurfaceController::WaylandHdrSurfaceController(
    GtkWindow* window,
    FlView* view,
    FlBinaryMessenger* messenger)
    : window_(window), view_(view) {
  if (window_ != nullptr) {
    window_destroy_handler_id_ = g_signal_connect(
        GTK_WIDGET(window_), "destroy",
        G_CALLBACK(&WaylandHdrSurfaceController::OnWindowDestroy), this);
  }
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ =
      fl_method_channel_new(messenger, "dev.fira.player/native_hdr_surface",
                            FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel_, &WaylandHdrSurfaceController::OnMethodCall, this, nullptr);
}

WaylandHdrSurfaceController::~WaylandHdrSurfaceController() {
  Shutdown();
}

void WaylandHdrSurfaceController::OnWindowDestroy(GtkWidget* /*widget*/,
                                                  gpointer user_data) {
  auto* self = static_cast<WaylandHdrSurfaceController*>(user_data);
  if (self == nullptr) return;

  // GTK is already destroying `window_` and its child `view_`. Clear raw
  // pointers and signal IDs BEFORE Detach() so teardown never touches freed
  // widgets while still joining the GL render thread and releasing Wayland
  // resources cleanly.
  self->window_destroy_handler_id_ = 0;
#if defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)
  self->size_allocate_handler_id_ = 0;
  self->scale_factor_handler_id_ = 0;
  self->map_event_handler_id_ = 0;
#endif
  self->window_ = nullptr;
  self->view_ = nullptr;
  self->Detach();
}

void WaylandHdrSurfaceController::Shutdown() {
  if (shutdown_done_) return;
  shutdown_done_ = true;

  if (window_ != nullptr && window_destroy_handler_id_ != 0) {
    g_signal_handler_disconnect(GTK_WIDGET(window_),
                                window_destroy_handler_id_);
    window_destroy_handler_id_ = 0;
  }

  Detach();

  if (channel_ != nullptr) {
    fl_method_channel_set_method_call_handler(channel_, nullptr, nullptr,
                                              nullptr);
    g_clear_object(&channel_);
  }
  window_ = nullptr;
  view_ = nullptr;
}

void WaylandHdrSurfaceController::SetTransparentBackdrop(bool transparent) {
  if (transparent_backdrop_active_ == transparent) {
    return;
  }
  transparent_backdrop_active_ = transparent;

  if (view_ != nullptr) {
    GdkRGBA bg;
    if (transparent) {
      bg.red = 0.0;
      bg.green = 0.0;
      bg.blue = 0.0;
      bg.alpha = 0.0;
    } else {
      bg.red = 0.0;
      bg.green = 0.0;
      bg.blue = 0.0;
      bg.alpha = 1.0;
    }
    fl_view_set_background_color(view_, &bg);
    GtkStyleContext* view_ctx = gtk_widget_get_style_context(GTK_WIDGET(view_));
    if (view_ctx != nullptr) {
      if (transparent) {
        gtk_style_context_add_class(view_ctx, "fira-hdr-transparent");
      } else {
        gtk_style_context_remove_class(view_ctx, "fira-hdr-transparent");
      }
    }
  }

  if (window_ != nullptr) {
    GtkStyleContext* win_ctx =
        gtk_widget_get_style_context(GTK_WIDGET(window_));
    if (win_ctx != nullptr) {
      if (transparent) {
        gtk_style_context_add_class(win_ctx, "fira-hdr-transparent");
      } else {
        gtk_style_context_remove_class(win_ctx, "fira-hdr-transparent");
      }
    }
  }
}

void WaylandHdrSurfaceController::OnMethodCall(FlMethodChannel* /*channel*/,
                                               FlMethodCall* method_call,
                                               gpointer user_data) {
  auto* self = static_cast<WaylandHdrSurfaceController*>(user_data);
  if (self != nullptr) {
    self->HandleMethodCall(method_call);
  }
}

void WaylandHdrSurfaceController::HandleMethodCall(FlMethodCall* method_call) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "queryHdrCapability") == 0) {
    g_autoptr(FlValue) result = QueryHdrCapability();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "attach") == 0) {
    g_autoptr(FlValue) result = Attach(args);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "configureHdrOutput") == 0) {
    const bool ok = ConfigureHdrOutput(args);
    g_autoptr(FlValue) result = fl_value_new_bool(ok ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "setRect") == 0) {
    SetRect(args);
    g_autoptr(FlValue) result = fl_value_new_bool(TRUE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "setInsets") == 0 ||
             std::strcmp(method, "clearInsets") == 0) {
    // Transparent Flutter FlViewRendererSubsurface composites directly on top
    // of the video subsurface, so edge insets are safe no-ops.
    g_autoptr(FlValue) result = fl_value_new_bool(TRUE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "setVisible") == 0) {
    bool visible = true;
    GetMapBool(args, "visible", &visible);
    SetVisible(visible);
    g_autoptr(FlValue) result = fl_value_new_bool(TRUE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "detach") == 0) {
    Detach();
    g_autoptr(FlValue) result = fl_value_new_bool(TRUE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

#if !defined(GDK_WINDOWING_WAYLAND) || !defined(FIRA_HAS_WAYLAND_EGL)

FlValue* WaylandHdrSurfaceController::QueryHdrCapability() {
  return MakeX11UnsupportedCapabilityMap();
}

FlValue* WaylandHdrSurfaceController::Attach(FlValue* /*args*/) {
  return MakeUnsupportedAttachMap("x11", "none");
}

bool WaylandHdrSurfaceController::ConfigureHdrOutput(FlValue* /*args*/) {
  return false;
}

void WaylandHdrSurfaceController::SetRect(FlValue* /*args*/) {}

void WaylandHdrSurfaceController::SetVisible(bool /*visible*/) {}

void WaylandHdrSurfaceController::Detach() {
  SetTransparentBackdrop(false);
}

#else  // defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)

bool WaylandHdrSurfaceController::DynamicMpvRenderApi::Load(
    const std::string& libmpv_path) {
  Unload();

  void* handle = nullptr;
  bool owns = false;
  if (!libmpv_path.empty()) {
    handle = dlopen(libmpv_path.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (handle != nullptr) {
      owns = true;
    }
  }
  if (handle == nullptr) {
    // Fallback to already-loaded symbols in current process (e.g. loaded by
    // media_kit).
    handle = RTLD_DEFAULT;
    owns = false;
  }

  const bool ok =
      LoadDynamicSymbol(handle, "mpv_render_context_create", &create) &&
      LoadDynamicSymbol(handle, "mpv_render_context_set_update_callback",
                        &set_update_callback) &&
      LoadDynamicSymbol(handle, "mpv_render_context_update", &update) &&
      LoadDynamicSymbol(handle, "mpv_render_context_render", &render) &&
      LoadDynamicSymbol(handle, "mpv_render_context_free", &free_ctx);
  if (!ok) {
    if (owns && handle != nullptr) {
      dlclose(handle);
    }
    create = nullptr;
    set_update_callback = nullptr;
    update = nullptr;
    render = nullptr;
    report_swap = nullptr;
    free_ctx = nullptr;
    return false;
  }

  LoadDynamicSymbol(handle, "mpv_render_context_report_swap", &report_swap);
  lib_handle = handle;
  owns_lib_handle = owns;
  return true;
}

void WaylandHdrSurfaceController::DynamicMpvRenderApi::Unload() {
  if (owns_lib_handle && lib_handle != nullptr) {
    dlclose(lib_handle);
  }
  lib_handle = nullptr;
  owns_lib_handle = false;
  create = nullptr;
  set_update_callback = nullptr;
  update = nullptr;
  render = nullptr;
  report_swap = nullptr;
  free_ctx = nullptr;
}

bool WaylandHdrSurfaceController::QueryPreferredInfoOnSurface(
    struct wl_display* wl_dpy,
    struct wp_color_manager_v1* cm,
    bool supports_parametric,
    struct wl_surface* surface,
    bool* hdr_active,
    double* max_luminance_nits,
    double* sdr_white_nits) const {
  *hdr_active = false;
  *max_luminance_nits = 0.0;
  *sdr_white_nits = 0.0;
  if (wl_dpy == nullptr || cm == nullptr || surface == nullptr) {
    return false;
  }

  struct wl_event_queue* temp_queue = wl_display_create_queue(wl_dpy);
  if (temp_queue == nullptr) {
    return false;
  }

  auto* cm_wrapper = static_cast<struct wp_color_manager_v1*>(
      wl_proxy_create_wrapper(cm));
  if (cm_wrapper == nullptr) {
    wl_event_queue_destroy(temp_queue);
    return false;
  }
  wl_proxy_set_queue(reinterpret_cast<struct wl_proxy*>(cm_wrapper),
                     temp_queue);

  struct wp_color_management_surface_feedback_v1* feedback =
      wp_color_manager_v1_get_surface_feedback(cm_wrapper, surface);
  wl_proxy_wrapper_destroy(cm_wrapper);
  if (feedback == nullptr) {
    wl_event_queue_destroy(temp_queue);
    return false;
  }

  struct wp_image_description_v1* img_desc =
      supports_parametric
          ? wp_color_management_surface_feedback_v1_get_preferred_parametric(
                feedback)
          : wp_color_management_surface_feedback_v1_get_preferred(feedback);
  if (img_desc == nullptr) {
    wp_color_management_surface_feedback_v1_destroy(feedback);
    wl_event_queue_destroy(temp_queue);
    return false;
  }

  bool ok = false;
  if (WaitImageDescriptionReady(wl_dpy, temp_queue, img_desc)) {
    struct wp_image_description_info_v1* info =
        wp_image_description_v1_get_information(img_desc);
    if (info != nullptr) {
      ImageDescriptionInfoCollector collector;
      wp_image_description_info_v1_add_listener(info, &kImageDescInfoListener,
                                                &collector);
      while (!collector.done) {
        if (wl_display_dispatch_queue(wl_dpy, temp_queue) < 0) {
          break;
        }
      }
      if (!collector.done) {
        wp_image_description_info_v1_destroy(info);
      } else {
        ok = true;
        const double ref_lum =
            (std::isfinite(collector.ref_luma) && collector.ref_luma > 0.0)
                ? collector.ref_luma
                : 0.0;
        const double max_lum =
            (std::isfinite(collector.target_max_luma) &&
             collector.target_max_luma > 0.0)
                ? collector.target_max_luma
                : ((std::isfinite(collector.max_luma) &&
                    collector.max_luma > 0.0)
                       ? collector.max_luma
                       : 0.0);
        const bool is_hdr_tf =
            (collector.tf_named ==
             WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_ST2084_PQ) ||
            (collector.tf_named == WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_HLG) ||
            (collector.tf_named ==
             WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_EXT_LINEAR);
        const bool has_hdr_headroom =
            (max_lum > 0.0 && ref_lum > 0.0 && max_lum > ref_lum * 1.1);
        *hdr_active = is_hdr_tf || has_hdr_headroom;
        *max_luminance_nits = max_lum;
        *sdr_white_nits = ref_lum;
      }
    }
  }

  wp_image_description_v1_destroy(img_desc);
  wp_color_management_surface_feedback_v1_destroy(feedback);
  wl_display_flush(wl_dpy);
  wl_event_queue_destroy(temp_queue);
  return ok;
}

WaylandHdrSurfaceController::HdrCapability
WaylandHdrSurfaceController::ProbeCapability() const {
  HdrCapability cap;
  GdkDisplay* gdk_display =
      (window_ != nullptr) ? gtk_widget_get_display(GTK_WIDGET(window_))
                           : gdk_display_get_default();
  if (gdk_display == nullptr || !GDK_IS_WAYLAND_DISPLAY(gdk_display)) {
    cap.is_wayland = false;
    return cap;
  }
  cap.is_wayland = true;

  struct wl_display* wl_dpy = gdk_wayland_display_get_wl_display(gdk_display);
  if (wl_dpy == nullptr) {
    return cap;
  }

  struct wl_event_queue* probe_queue = wl_display_create_queue(wl_dpy);
  if (probe_queue == nullptr) {
    return cap;
  }

  auto* dpy_wrapper =
      static_cast<struct wl_display*>(wl_proxy_create_wrapper(wl_dpy));
  if (dpy_wrapper == nullptr) {
    wl_event_queue_destroy(probe_queue);
    return cap;
  }
  wl_proxy_set_queue(reinterpret_cast<struct wl_proxy*>(dpy_wrapper),
                     probe_queue);

  struct wl_registry* registry = wl_display_get_registry(dpy_wrapper);
  wl_proxy_wrapper_destroy(dpy_wrapper);
  if (registry == nullptr) {
    wl_event_queue_destroy(probe_queue);
    return cap;
  }

  RegistryBindState bind_state;
  wl_registry_add_listener(registry, &kRegistryListener, &bind_state);
  wl_display_roundtrip_queue(wl_dpy, probe_queue);

  if (bind_state.compositor != nullptr && bind_state.subcompositor != nullptr &&
      bind_state.color_manager != nullptr) {
    ColorManagerCapsCollector caps;
    wp_color_manager_v1_add_listener(bind_state.color_manager,
                                     &kColorManagerListener, &caps);
    wl_display_roundtrip_queue(wl_dpy, probe_queue);

    const bool has_required_cm = caps.supports_parametric &&
                                 caps.supports_bt2020 && caps.supports_pq &&
                                 caps.has_any_intent;
    if (has_required_cm) {
      EGLDisplay egl_dpy = AcquireWaylandEglDisplay(wl_dpy);
      int probed_depth = 0;
      if (egl_dpy != EGL_NO_DISPLAY &&
          HasAnyHighBitDepthEglConfig(egl_dpy, &probed_depth)) {
        cap.supported = true;
        cap.bit_depth = probed_depth;
      }
    }

    if (window_ != nullptr) {
      GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window_));
      struct wl_surface* parent_surf =
          (gdk_win != nullptr && GDK_IS_WAYLAND_WINDOW(gdk_win))
              ? gdk_wayland_window_get_wl_surface(gdk_win)
              : nullptr;
      if (parent_surf != nullptr) {
        bool hdr_active = false;
        double max_nits = 0.0;
        double sdr_nits = 0.0;
        if (QueryPreferredInfoOnSurface(wl_dpy, bind_state.color_manager,
                                        caps.supports_parametric, parent_surf,
                                        &hdr_active, &max_nits, &sdr_nits)) {
          cap.active = cap.supported && hdr_active;
          cap.max_luminance_nits = max_nits;
          cap.sdr_white_nits = sdr_nits;
        }
      }
    }
  }

  if (bind_state.color_manager != nullptr) {
    wp_color_manager_v1_destroy(bind_state.color_manager);
  }
  if (bind_state.subcompositor != nullptr) {
    wl_subcompositor_destroy(bind_state.subcompositor);
  }
  if (bind_state.compositor != nullptr) {
    wl_compositor_destroy(bind_state.compositor);
  }
  wl_registry_destroy(registry);
  wl_display_flush(wl_dpy);
  wl_event_queue_destroy(probe_queue);
  return cap;
}

FlValue* WaylandHdrSurfaceController::QueryHdrCapability() {
  const HdrCapability cap = ProbeCapability();
  last_capability_ = cap;
  if (!cap.is_wayland) {
    return MakeX11UnsupportedCapabilityMap();
  }
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "supported",
                           fl_value_new_bool(cap.supported ? TRUE : FALSE));
  fl_value_set_string_take(map, "active",
                           fl_value_new_bool(cap.active ? TRUE : FALSE));
  fl_value_set_string_take(map, "acmActive", fl_value_new_bool(FALSE));
  fl_value_set_string_take(map, "sdrWhiteNits",
                           fl_value_new_float(cap.sdr_white_nits));
  fl_value_set_string_take(map, "maxLuminanceNits",
                           fl_value_new_float(cap.max_luminance_nits));
  fl_value_set_string_take(map, "backend",
                           fl_value_new_string("wayland_cm_egl"));
  fl_value_set_string_take(
      map, "renderMode",
      fl_value_new_string(cap.supported ? "render_api" : "none"));
  fl_value_set_string_take(map, "protocol",
                           fl_value_new_string("wp_color_management_v1"));
  return map;
}

void WaylandHdrSurfaceController::OnFeedbackPreferredChanged(
    void* data,
    struct wp_color_management_surface_feedback_v1* /*feedback*/,
    uint32_t identity) {
  OnFeedbackPreferredChanged2(data, nullptr, 0, identity);
}

void WaylandHdrSurfaceController::OnFeedbackPreferredChanged2(
    void* data,
    struct wp_color_management_surface_feedback_v1* /*feedback*/,
    uint32_t /*identity_hi*/,
    uint32_t /*identity_lo*/) {
  auto* self = static_cast<WaylandHdrSurfaceController*>(data);
  if (self == nullptr || self->shutdown_done_ || !self->attached_) {
    return;
  }
  // Defer querying preferred info out of GDK's Wayland dispatch callback.
  if (self->preferred_changed_idle_id_ == 0) {
    self->preferred_changed_idle_id_ =
        g_idle_add(&WaylandHdrSurfaceController::OnPreferredChangedIdle, self);
  }
}

gboolean WaylandHdrSurfaceController::OnPreferredChangedIdle(
    gpointer user_data) {
  auto* self = static_cast<WaylandHdrSurfaceController*>(user_data);
  if (self == nullptr) {
    return G_SOURCE_REMOVE;
  }
  self->preferred_changed_idle_id_ = 0;
  if (self->shutdown_done_ || !self->attached_) {
    return G_SOURCE_REMOVE;
  }

  HdrCapability updated = self->last_capability_;
  updated.is_wayland = true;
  updated.supported = true;
  bool hdr_active = false;
  double max_nits = 0.0;
  double sdr_nits = 0.0;
  if (self->QueryPreferredInfoOnSurface(
          self->wl_display_, self->color_manager_,
          self->cm_caps_.supports_parametric, self->parent_surface_,
          &hdr_active, &max_nits, &sdr_nits)) {
    updated.active = hdr_active;
    updated.max_luminance_nits = max_nits;
    updated.sdr_white_nits = sdr_nits;
    self->last_capability_ = updated;
    self->EmitCapabilityChanged(updated);
  }
  return G_SOURCE_REMOVE;
}

void WaylandHdrSurfaceController::EmitCapabilityChanged(
    const HdrCapability& cap) {
  if (channel_ == nullptr || shutdown_done_) return;
  g_autoptr(FlValue) payload = fl_value_new_map();
  fl_value_set_string_take(payload, "supported",
                           fl_value_new_bool(cap.supported ? TRUE : FALSE));
  fl_value_set_string_take(payload, "active",
                           fl_value_new_bool(cap.active ? TRUE : FALSE));
  fl_value_set_string_take(payload, "acmActive", fl_value_new_bool(FALSE));
  fl_value_set_string_take(payload, "sdrWhiteNits",
                           fl_value_new_float(cap.sdr_white_nits));
  fl_value_set_string_take(payload, "maxLuminanceNits",
                           fl_value_new_float(cap.max_luminance_nits));
  fl_value_set_string_take(payload, "backend",
                           fl_value_new_string("wayland_cm_egl"));
  fl_value_set_string_take(
      payload, "renderMode",
      fl_value_new_string(cap.supported ? "render_api" : "none"));
  fl_value_set_string_take(payload, "protocol",
                           fl_value_new_string("wp_color_management_v1"));
  fl_method_channel_invoke_method(channel_, "onHdrCapabilityChanged", payload,
                                  nullptr, nullptr, nullptr);
}

void WaylandHdrSurfaceController::CreateFeedbackForParent(
    struct wl_surface* parent_surface) {
  if (color_surface_feedback_ != nullptr) {
    wp_color_management_surface_feedback_v1_destroy(color_surface_feedback_);
    color_surface_feedback_ = nullptr;
  }
  if (color_manager_ == nullptr || parent_surface == nullptr) {
    return;
  }

  // Place feedback proxy on GDK's default event queue (nullptr) so GTK's main
  // loop delivers `preferred_changed` / `preferred_changed2` asynchronously.
  auto* cm_wrapper = static_cast<struct wp_color_manager_v1*>(
      wl_proxy_create_wrapper(color_manager_));
  if (cm_wrapper == nullptr) return;
  wl_proxy_set_queue(reinterpret_cast<struct wl_proxy*>(cm_wrapper), nullptr);

  color_surface_feedback_ =
      wp_color_manager_v1_get_surface_feedback(cm_wrapper, parent_surface);
  wl_proxy_wrapper_destroy(cm_wrapper);
  if (color_surface_feedback_ == nullptr) return;

  // Field order verified from generated color-management-v1-client-protocol.h:
  // preferred_changed, preferred_changed2
  static const struct wp_color_management_surface_feedback_v1_listener
      kFeedbackListener = {
          &WaylandHdrSurfaceController::OnFeedbackPreferredChanged,
          &WaylandHdrSurfaceController::OnFeedbackPreferredChanged2,
      };
  wp_color_management_surface_feedback_v1_add_listener(
      color_surface_feedback_, &kFeedbackListener, this);
}

void WaylandHdrSurfaceController::OnMpvRenderUpdate(void* ctx) {
  auto* self = static_cast<WaylandHdrSurfaceController*>(ctx);
  if (self == nullptr) return;
  {
    std::lock_guard<std::mutex> lock(self->render_mutex_);
    if (self->stop_requested_) return;
    self->render_requested_ = true;
  }
  self->render_cv_.notify_one();
}

void WaylandHdrSurfaceController::RenderThreadMain(
    mpv_handle* handle,
    int initial_width,
    int initial_height,
    int initial_scale,
    uint32_t compositor_version,
    bool* init_ok,
    int* out_bit_depth,
    std::mutex* init_mutex,
    std::condition_variable* init_cv,
    bool* init_done) {
  EGLDisplay egl_display = AcquireWaylandEglDisplay(wl_display_);
  EGLConfig egl_config = nullptr;
  EGLContext egl_context = EGL_NO_CONTEXT;
  EGLSurface egl_surface = EGL_NO_SURFACE;
  EGLenum egl_api = EGL_OPENGL_API;
  int chosen_depth = 0;

  int cur_scale = (std::max)(initial_scale, 1);
  int cur_w = AlignDimensionToScale(initial_width, cur_scale);
  int cur_h = AlignDimensionToScale(initial_height, cur_scale);

  bool ready = false;
  if (egl_display != EGL_NO_DISPLAY && egl_window_ != nullptr &&
      CreateHighBitDepthEglContext(egl_display, &egl_config, &egl_context,
                                   &egl_api, &chosen_depth)) {
    if (video_surface_ != nullptr && compositor_version >= 3u) {
      wl_surface_set_buffer_scale(video_surface_, cur_scale);
    }
    egl_surface = eglCreateWindowSurface(
        egl_display, egl_config,
        reinterpret_cast<EGLNativeWindowType>(egl_window_), nullptr);
    if (egl_surface != EGL_NO_SURFACE) {
      eglBindAPI(egl_api);
      if (eglMakeCurrent(egl_display, egl_surface, egl_surface, egl_context)) {
        // Non-blocking swap prevents deadlocking the render thread when
        // occluded or minimized on Wayland compositors.
        eglSwapInterval(egl_display, 0);

        using ClearColorFn = void (*)(float, float, float, float);
        using ClearFn = void (*)(unsigned int);
        ClearColorFn clear_color = nullptr;
        ClearFn clear_fn = nullptr;
        void* cc_sym = MpvEglGetProcAddress(nullptr, "glClearColor");
        void* c_sym = MpvEglGetProcAddress(nullptr, "glClear");
        if (cc_sym != nullptr && c_sym != nullptr) {
          std::memcpy(&clear_color, &cc_sym, sizeof(clear_color));
          std::memcpy(&clear_fn, &c_sym, sizeof(clear_fn));
          clear_color(0.0f, 0.0f, 0.0f, 1.0f);
          clear_fn(0x00004000u);  // GL_COLOR_BUFFER_BIT
          eglSwapBuffers(egl_display, egl_surface);
        }

        FiraMpvOpenglInitParams gl_init{};
        gl_init.get_proc_address = &MpvEglGetProcAddress;
        gl_init.get_proc_address_ctx = nullptr;

        char api_name[] = "opengl";
        // Leave MPV_RENDER_PARAM_RENDERER unset so libmpv auto-selects
        // gpu-next (libplacebo) when available and falls back to gpu otherwise.
        FiraMpvRenderParam params[] = {
            {FIRA_MPV_RENDER_PARAM_API_TYPE, api_name},
            {FIRA_MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init},
            {FIRA_MPV_RENDER_PARAM_WL_DISPLAY, wl_display_},
            {FIRA_MPV_RENDER_PARAM_INVALID, nullptr},
        };

        mpv_render_context* rc = nullptr;
        if (mpv_api_.create(&rc, handle, params) == 0 && rc != nullptr) {
          render_context_ = rc;
          ready = true;
        }
      }
    }
  }

  {
    std::lock_guard<std::mutex> lk(*init_mutex);
    *init_ok = ready;
    *out_bit_depth = chosen_depth;
    *init_done = true;
  }
  init_cv->notify_one();

  if (!ready) {
    if (egl_display != EGL_NO_DISPLAY) {
      eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE,
                     EGL_NO_CONTEXT);
      if (egl_surface != EGL_NO_SURFACE) {
        eglDestroySurface(egl_display, egl_surface);
      }
      if (egl_context != EGL_NO_CONTEXT) {
        eglDestroyContext(egl_display, egl_context);
      }
    }
    return;
  }

  bool currently_unmapped = false;

  while (true) {
    bool do_resize = false;
    int next_w = cur_w;
    int next_h = cur_h;
    int next_scale = cur_scale;
    bool force_draw = false;
    bool visible = true;
    bool vis_dirty = false;

    {
      std::unique_lock<std::mutex> lock(render_mutex_);
      render_cv_.wait(lock, [this]() {
        return stop_requested_ ||
               (render_armed_ &&
                (render_requested_ || pending_resize_ || force_redraw_ ||
                 visibility_dirty_));
      });
      if (stop_requested_) {
        break;
      }
      do_resize = pending_resize_;
      next_w = pending_width_;
      next_h = pending_height_;
      next_scale = pending_scale_;
      pending_resize_ = false;
      force_draw = force_redraw_;
      force_redraw_ = false;
      render_requested_ = false;
      visible = visible_;
      vis_dirty = visibility_dirty_;
      visibility_dirty_ = false;
    }

    if (do_resize || next_scale != cur_scale) {
      cur_scale = (std::max)(next_scale, 1);
      cur_w = AlignDimensionToScale(next_w, cur_scale);
      cur_h = AlignDimensionToScale(next_h, cur_scale);
      if (video_surface_ != nullptr && compositor_version >= 3u) {
        wl_surface_set_buffer_scale(video_surface_, cur_scale);
      }
      if (egl_window_ != nullptr) {
        wl_egl_window_resize(egl_window_, cur_w, cur_h, 0, 0);
      }
      force_draw = true;
    }

    if (vis_dirty && !visible && video_surface_ != nullptr) {
      // Unmap video buffer while hidden so subsurface does not linger underneath.
      wl_surface_attach(video_surface_, nullptr, 0, 0);
      wl_surface_commit(video_surface_);
      wl_display_flush(wl_display_);
      currently_unmapped = true;
    }

    if (render_context_ == nullptr) {
      continue;
    }

    const uint64_t flags = mpv_api_.update(render_context_);
    const bool has_frame = (flags & kFiraMpvRenderUpdateFrame) != 0;

    if (!visible) {
      if (has_frame) {
        int skip = 1;
        int block_target = 0;
        FiraMpvRenderParam skip_params[] = {
            {FIRA_MPV_RENDER_PARAM_SKIP_RENDERING, &skip},
            {FIRA_MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &block_target},
            {FIRA_MPV_RENDER_PARAM_INVALID, nullptr},
        };
        mpv_api_.render(render_context_, skip_params);
      }
      continue;
    }

    if (has_frame || force_draw || currently_unmapped) {
      currently_unmapped = false;
      FiraMpvOpenglFbo fbo{};
      fbo.fbo = 0;
      fbo.w = cur_w;
      fbo.h = cur_h;
      fbo.internal_format = 0;
      int flip_y = 1;
      int depth = chosen_depth;

      FiraMpvRenderParam render_params[] = {
          {FIRA_MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
          {FIRA_MPV_RENDER_PARAM_FLIP_Y, &flip_y},
          {FIRA_MPV_RENDER_PARAM_DEPTH, &depth},
          {FIRA_MPV_RENDER_PARAM_INVALID, nullptr},
      };
      mpv_api_.render(render_context_, render_params);
      eglSwapBuffers(egl_display, egl_surface);
    }
  }

  // Release mpv_render_context on the GL thread with EGL context current
  // BEFORE destroying EGL surface/context (never calling eglTerminate).
  eglBindAPI(egl_api);
  eglMakeCurrent(egl_display, egl_surface, egl_surface, egl_context);
  if (render_context_ != nullptr) {
    mpv_api_.set_update_callback(render_context_, nullptr, nullptr);
    mpv_api_.free_ctx(render_context_);
    render_context_ = nullptr;
  }
  eglMakeCurrent(egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  if (egl_surface != EGL_NO_SURFACE) {
    eglDestroySurface(egl_display, egl_surface);
  }
  if (egl_context != EGL_NO_CONTEXT) {
    eglDestroyContext(egl_display, egl_context);
  }
}

bool WaylandHdrSurfaceController::ApplyColorDescription(
    bool enabled,
    const std::string& primaries,
    const std::string& transfer,
    double max_luminance_nits,
    uint32_t max_cll,
    uint32_t max_fall) {
  if (color_surface_ == nullptr || color_manager_ == nullptr ||
      wl_display_ == nullptr || cm_queue_ == nullptr) {
    return false;
  }

  if (!enabled) {
    wp_color_management_surface_v1_unset_image_description(color_surface_);
    wl_display_flush(wl_display_);
    if (attached_) {
      {
        std::lock_guard<std::mutex> lock(render_mutex_);
        force_redraw_ = true;
      }
      render_cv_.notify_one();
    }
    return true;
  }

  if (!cm_caps_.supports_parametric || !cm_caps_.has_any_intent) {
    return false;
  }

  uint32_t wl_prim = WP_COLOR_MANAGER_V1_PRIMARIES_BT2020;
  bool prim_supported = cm_caps_.supports_bt2020;
  if (primaries == "display-p3" || primaries == "p3") {
    if (cm_caps_.supports_display_p3) {
      wl_prim = WP_COLOR_MANAGER_V1_PRIMARIES_DISPLAY_P3;
      prim_supported = true;
    }
  } else if (primaries == "dci-p3") {
    if (cm_caps_.supports_dci_p3) {
      wl_prim = WP_COLOR_MANAGER_V1_PRIMARIES_DCI_P3;
      prim_supported = true;
    }
  } else if (primaries == "bt.709" || primaries == "srgb") {
    if (cm_caps_.supports_srgb_prim) {
      wl_prim = WP_COLOR_MANAGER_V1_PRIMARIES_SRGB;
      prim_supported = true;
    }
  }

  uint32_t wl_tf = WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_ST2084_PQ;
  bool tf_supported = cm_caps_.supports_pq;
  if (transfer == "hlg" || transfer == "arib-std-b67") {
    if (cm_caps_.supports_hlg) {
      wl_tf = WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_HLG;
      tf_supported = true;
    }
  } else if (transfer == "bt.1886" || transfer == "gamma2.2") {
    if (cm_caps_.supports_bt1886) {
      wl_tf = WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_BT1886;
      tf_supported = true;
    }
  }

  if (!prim_supported || !tf_supported) {
    return false;
  }

  struct wp_image_description_creator_params_v1* creator =
      wp_color_manager_v1_create_parametric_creator(color_manager_);
  if (creator == nullptr) {
    return false;
  }

  wp_image_description_creator_params_v1_set_primaries_named(creator, wl_prim);
  wp_image_description_creator_params_v1_set_tf_named(creator, wl_tf);

  if (cm_caps_.supports_set_luminances &&
      wl_tf == WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_ST2084_PQ) {
    wp_image_description_creator_params_v1_set_luminances(
        creator, 0u, kHdrPqMaxNits, kHdrReferenceWhiteNits);
  }

  const bool is_hdr_tf =
      (wl_tf == WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_ST2084_PQ) ||
      (wl_tf == WP_COLOR_MANAGER_V1_TRANSFER_FUNCTION_HLG);
  if (is_hdr_tf) {
    uint32_t max_lum = 0;
    if (std::isfinite(max_luminance_nits) && max_luminance_nits >= 10.0) {
      double clamped = max_luminance_nits;
      if (clamped > 10000.0) clamped = 10000.0;
      max_lum = static_cast<uint32_t>(std::lround(clamped));
    }

    if (cm_caps_.supports_display_primaries && max_lum >= 10u) {
      // 0.005 cd/m^2 * 10000 = 50; strictly < max_lum (in cd/m^2).
      wp_image_description_creator_params_v1_set_mastering_luminance(
          creator, 50u, max_lum);
    }

    // Sanitize MaxCLL / MaxFALL per upstream mpv wayland_common.c rules to
    // avoid compositor rejection or v1 protocol failures.
    uint32_t safe_cll = max_cll;
    uint32_t safe_fall = max_fall;
    const uint32_t lum_ceiling = (max_lum >= 10u) ? max_lum : kHdrPqMaxNits;
    if (cm_version_ == 1u) {
      if (safe_cll > lum_ceiling) safe_cll = 0;
      if (safe_fall > lum_ceiling) safe_fall = 0;
    }
    if (safe_cll > 0u && safe_fall > 0u && safe_fall > safe_cll) {
      safe_cll = 0;
      safe_fall = 0;
    }
    if (safe_cll > 0u) {
      wp_image_description_creator_params_v1_set_max_cll(creator, safe_cll);
    }
    if (safe_fall > 0u) {
      wp_image_description_creator_params_v1_set_max_fall(creator, safe_fall);
    }
  }

  // `create` is a destructor request for `creator`.
  struct wp_image_description_v1* img_desc =
      wp_image_description_creator_params_v1_create(creator);
  if (img_desc == nullptr) {
    return false;
  }

  // Wait on private cm_queue_ for ready/ready2 before set_image_description so
  // a compositor `failed` event never causes a Wayland protocol disconnect.
  const bool ready =
      WaitImageDescriptionReady(wl_display_, cm_queue_, img_desc);
  if (!ready) {
    wp_image_description_v1_destroy(img_desc);
    wl_display_flush(wl_display_);
    return false;
  }

  wp_color_management_surface_v1_set_image_description(
      color_surface_, img_desc, cm_caps_.chosen_intent);
  wp_image_description_v1_destroy(img_desc);
  wl_display_flush(wl_display_);

  if (attached_) {
    {
      std::lock_guard<std::mutex> lock(render_mutex_);
      force_redraw_ = true;
    }
    render_cv_.notify_one();
  }
  return true;
}

FlValue* WaylandHdrSurfaceController::Attach(FlValue* args) {
  Detach();

  GdkDisplay* gdk_display =
      (window_ != nullptr) ? gtk_widget_get_display(GTK_WIDGET(window_))
                           : gdk_display_get_default();
  if (gdk_display == nullptr || !GDK_IS_WAYLAND_DISPLAY(gdk_display)) {
    return MakeUnsupportedAttachMap("x11", "none");
  }

  if (window_ == nullptr || view_ == nullptr) {
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  int64_t raw_handle = 0;
  std::string libmpv_path;
  int64_t arg_w = 1280;
  int64_t arg_h = 720;
  bool hdr_enabled = true;
  GetMapInt64(args, "mpvHandle", &raw_handle);
  GetMapString(args, "libmpvPath", &libmpv_path);
  GetMapInt64(args, "width", &arg_w);
  GetMapInt64(args, "height", &arg_h);
  GetMapBool(args, "hdrEnabled", &hdr_enabled);

  if (raw_handle == 0 || libmpv_path.empty()) {
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  struct wl_display* wl_dpy = gdk_wayland_display_get_wl_display(gdk_display);
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window_));
  struct wl_surface* parent_surf =
      (gdk_win != nullptr && GDK_IS_WAYLAND_WINDOW(gdk_win))
          ? gdk_wayland_window_get_wl_surface(gdk_win)
          : nullptr;
  if (wl_dpy == nullptr || parent_surf == nullptr) {
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  if (!mpv_api_.Load(libmpv_path)) {
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  wl_display_ = wl_dpy;
  cm_queue_ = wl_display_create_queue(wl_display_);
  if (cm_queue_ == nullptr) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  auto* dpy_wrapper =
      static_cast<struct wl_display*>(wl_proxy_create_wrapper(wl_display_));
  if (dpy_wrapper == nullptr) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }
  wl_proxy_set_queue(reinterpret_cast<struct wl_proxy*>(dpy_wrapper),
                     cm_queue_);
  registry_ = wl_display_get_registry(dpy_wrapper);
  wl_proxy_wrapper_destroy(dpy_wrapper);
  if (registry_ == nullptr) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  RegistryBindState bind_state;
  wl_registry_add_listener(registry_, &kRegistryListener, &bind_state);
  wl_display_roundtrip_queue(wl_display_, cm_queue_);

  compositor_ = bind_state.compositor;
  subcompositor_ = bind_state.subcompositor;
  color_manager_ = bind_state.color_manager;
  cm_version_ = bind_state.cm_version;

  if (compositor_ == nullptr || subcompositor_ == nullptr ||
      color_manager_ == nullptr) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  ColorManagerCapsCollector caps_collector;
  wp_color_manager_v1_add_listener(color_manager_, &kColorManagerListener,
                                   &caps_collector);
  wl_display_roundtrip_queue(wl_display_, cm_queue_);

  cm_caps_.supports_parametric = caps_collector.supports_parametric;
  cm_caps_.supports_set_luminances = caps_collector.supports_set_luminances;
  cm_caps_.supports_display_primaries =
      caps_collector.supports_display_primaries;
  cm_caps_.supports_scrgb = caps_collector.supports_scrgb;
  cm_caps_.supports_perceptual = caps_collector.supports_perceptual;
  cm_caps_.supports_relative = caps_collector.supports_relative;
  cm_caps_.supports_bt2020 = caps_collector.supports_bt2020;
  cm_caps_.supports_display_p3 = caps_collector.supports_display_p3;
  cm_caps_.supports_dci_p3 = caps_collector.supports_dci_p3;
  cm_caps_.supports_srgb_prim = caps_collector.supports_srgb_prim;
  cm_caps_.supports_pq = caps_collector.supports_pq;
  cm_caps_.supports_hlg = caps_collector.supports_hlg;
  cm_caps_.supports_bt1886 = caps_collector.supports_bt1886;
  cm_caps_.supports_srgb_tf = caps_collector.supports_srgb_tf;
  cm_caps_.done = caps_collector.done;
  cm_caps_.chosen_intent = caps_collector.chosen_intent;
  cm_caps_.has_any_intent = caps_collector.has_any_intent;

  if (!cm_caps_.supports_parametric || !cm_caps_.supports_bt2020 ||
      !cm_caps_.supports_pq || !cm_caps_.has_any_intent) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  // Create dedicated video wl_surface with empty input region so 100% of
  // pointer/scroll/touch events pass through to Flutter's OSD layer.
  video_surface_ = wl_compositor_create_surface(compositor_);
  if (video_surface_ == nullptr) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }
  struct wl_region* empty_region = wl_compositor_create_region(compositor_);
  if (empty_region != nullptr) {
    wl_surface_set_input_region(video_surface_, empty_region);
    wl_region_destroy(empty_region);
  }

  const gint scale =
      (std::max)(gtk_widget_get_scale_factor(GTK_WIDGET(view_)), 1);
  const uint32_t compositor_version = wl_compositor_get_version(compositor_);

  parent_surface_ = parent_surf;
  parent_surface_id_ =
      wl_proxy_get_id(reinterpret_cast<struct wl_proxy*>(parent_surf));

  video_subsurface_ = wl_subcompositor_get_subsurface(
      subcompositor_, video_surface_, parent_surface_);
  if (video_subsurface_ == nullptr) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }
  wl_subsurface_place_below(video_subsurface_, parent_surface_);
  wl_subsurface_set_desync(video_subsurface_);
  wl_subsurface_set_position(video_subsurface_, 0, 0);

  color_surface_ =
      wp_color_manager_v1_get_surface(color_manager_, video_surface_);
  if (color_surface_ == nullptr) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  // Probe compositor preferred HDR state on parent surface.
  HdrCapability cap;
  cap.is_wayland = true;
  cap.supported = true;
  bool hdr_active = false;
  double max_nits = 0.0;
  double sdr_nits = 0.0;
  if (QueryPreferredInfoOnSurface(wl_display_, color_manager_,
                                  cm_caps_.supports_parametric, parent_surface_,
                                  &hdr_active, &max_nits, &sdr_nits)) {
    cap.active = hdr_active;
    cap.max_luminance_nits = max_nits;
    cap.sdr_white_nits = sdr_nits;
  }

  GtkAllocation alloc{};
  gtk_widget_get_allocation(GTK_WIDGET(view_), &alloc);
  int init_w =
      (alloc.width > 0) ? (alloc.width * scale) : static_cast<int>(arg_w);
  int init_h =
      (alloc.height > 0) ? (alloc.height * scale) : static_cast<int>(arg_h);
  init_w = AlignDimensionToScale(init_w, scale);
  init_h = AlignDimensionToScale(init_h, scale);

  egl_window_ = wl_egl_window_create(video_surface_, init_w, init_h);
  if (egl_window_ == nullptr) {
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  // Reset render thread state before launching thread. Leave `force_redraw_`
  // false so RenderThreadMain sleeps after init until ApplyColorDescription,
  // SyncSurfaceGeometryFromView, and set_update_callback have completed.
  {
    std::lock_guard<std::mutex> lock(render_mutex_);
    stop_requested_ = false;
    render_armed_ = false;
    render_requested_ = false;
    force_redraw_ = false;
    pending_resize_ = false;
    pending_width_ = init_w;
    pending_height_ = init_h;
    pending_scale_ = scale;
    visible_ = true;
    visibility_dirty_ = false;
  }

  std::mutex init_mutex;
  std::condition_variable init_cv;
  bool init_done = false;
  bool init_ok = false;
  int out_bit_depth = 0;

  auto* mpv_ptr =
      reinterpret_cast<mpv_handle*>(static_cast<intptr_t>(raw_handle));
  render_thread_ = std::thread(
      &WaylandHdrSurfaceController::RenderThreadMain, this, mpv_ptr, init_w,
      init_h, scale, compositor_version, &init_ok, &out_bit_depth, &init_mutex,
      &init_cv, &init_done);

  {
    std::unique_lock<std::mutex> lk(init_mutex);
    init_cv.wait(lk, [&init_done]() { return init_done; });
  }

  if (!init_ok || render_context_ == nullptr) {
    if (render_thread_.joinable()) {
      render_thread_.join();
    }
    TeardownWaylandObjects();
    mpv_api_.Unload();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  bit_depth_ = out_bit_depth;
  cap.bit_depth = bit_depth_;
  last_capability_ = cap;

  // Apply initial HDR10 PQ BT.2020 or SDR image description while the render
  // thread is parked (attached_ is still false, so ApplyColorDescription does
  // not wake it prematurely).
  const bool apply_hdr = hdr_enabled && cap.active;
  if (!ApplyColorDescription(apply_hdr, "bt.2020", "pq",
                             cap.max_luminance_nits, 0u, 0u)) {
    Detach();
    return MakeUnsupportedAttachMap("wayland_cm_egl", "render_api");
  }

  CreateFeedbackForParent(parent_surface_);
  // Position subsurface & stage latest geometry without waking render thread
  // until attached_ + set_update_callback are armed.
  SyncSurfaceGeometryFromView();
  SetTransparentBackdrop(true);

  attached_ = true;

  size_allocate_handler_id_ = g_signal_connect(
      GTK_WIDGET(view_), "size-allocate",
      G_CALLBACK(&WaylandHdrSurfaceController::OnViewSizeAllocate), this);
  scale_factor_handler_id_ = g_signal_connect(
      G_OBJECT(view_), "notify::scale-factor",
      G_CALLBACK(&WaylandHdrSurfaceController::OnViewScaleFactorChanged), this);
  map_event_handler_id_ = g_signal_connect(
      GTK_WIDGET(window_), "map-event",
      G_CALLBACK(&WaylandHdrSurfaceController::OnWindowMapEvent), this);

  mpv_api_.set_update_callback(
      render_context_, &WaylandHdrSurfaceController::OnMpvRenderUpdate, this);
  {
    std::lock_guard<std::mutex> lock(render_mutex_);
    render_armed_ = true;
    render_requested_ = true;
    force_redraw_ = true;
  }
  render_cv_.notify_one();

  FlValue* res = fl_value_new_map();
  fl_value_set_string_take(res, "supported", fl_value_new_bool(TRUE));
  fl_value_set_string_take(res, "wid", fl_value_new_int(0));
  fl_value_set_string_take(res, "backend",
                           fl_value_new_string("wayland_cm_egl"));
  fl_value_set_string_take(res, "renderMode",
                           fl_value_new_string("render_api"));
  fl_value_set_string_take(res, "protocol",
                           fl_value_new_string("wp_color_management_v1"));
  fl_value_set_string_take(res, "bitDepth", fl_value_new_int(bit_depth_));
  fl_value_set_string_take(res, "hdrDisplayActive",
                           fl_value_new_bool(cap.active ? TRUE : FALSE));
  fl_value_set_string_take(res, "hdrSupported",
                           fl_value_new_bool(cap.supported ? TRUE : FALSE));
  fl_value_set_string_take(res, "acmActive", fl_value_new_bool(FALSE));
  fl_value_set_string_take(res, "sdrWhiteNits",
                           fl_value_new_float(cap.sdr_white_nits));
  fl_value_set_string_take(res, "maxLuminanceNits",
                           fl_value_new_float(cap.max_luminance_nits));
  fl_value_set_string_take(res, "isQualcommAdreno", fl_value_new_bool(FALSE));
  return res;
}

bool WaylandHdrSurfaceController::ConfigureHdrOutput(FlValue* args) {
  if (!attached_) return false;

  bool enabled = false;
  std::string primaries = "bt.2020";
  std::string transfer = "pq";
  double max_nits = 0.0;
  double max_cll_d = 0.0;
  double max_fall_d = 0.0;
  GetMapBool(args, "enabled", &enabled);
  GetMapString(args, "primaries", &primaries);
  GetMapString(args, "transfer", &transfer);
  GetMapDouble(args, "maxLuminanceNits", &max_nits);
  GetMapDouble(args, "maxCll", &max_cll_d);
  GetMapDouble(args, "maxFall", &max_fall_d);

  // Normalize primaries & transfer to lowercase.
  for (size_t i = 0; i < primaries.size(); ++i) {
    if (primaries[i] >= 'A' && primaries[i] <= 'Z') {
      primaries[i] = static_cast<char>(primaries[i] - 'A' + 'a');
    }
  }
  for (size_t i = 0; i < transfer.size(); ++i) {
    if (transfer[i] >= 'A' && transfer[i] <= 'Z') {
      transfer[i] = static_cast<char>(transfer[i] - 'A' + 'a');
    }
  }

  uint32_t max_cll = 0;
  uint32_t max_fall = 0;
  if (std::isfinite(max_cll_d) && max_cll_d > 0.0 && max_cll_d <= 10000.0) {
    max_cll = static_cast<uint32_t>(std::lround(max_cll_d));
  }
  if (std::isfinite(max_fall_d) && max_fall_d > 0.0 && max_fall_d <= 10000.0) {
    max_fall = static_cast<uint32_t>(std::lround(max_fall_d));
  }

  return ApplyColorDescription(enabled, primaries, transfer, max_nits, max_cll,
                               max_fall);
}

void WaylandHdrSurfaceController::SetRect(FlValue* args) {
  if (!attached_ || view_ == nullptr) return;
  int64_t left = 0;
  int64_t top = 0;
  int64_t width = 1;
  int64_t height = 1;
  GetMapInt64(args, "left", &left);
  GetMapInt64(args, "top", &top);
  GetMapInt64(args, "width", &width);
  GetMapInt64(args, "height", &height);

  has_custom_rect_ = true;
  custom_left_px_ = static_cast<int>((std::max)(left, static_cast<int64_t>(0)));
  custom_top_px_ = static_cast<int>((std::max)(top, static_cast<int64_t>(0)));
  custom_width_px_ =
      static_cast<int>((std::max)(width, static_cast<int64_t>(1)));
  custom_height_px_ =
      static_cast<int>((std::max)(height, static_cast<int64_t>(1)));

  const gint scale =
      (std::max)(gtk_widget_get_scale_factor(GTK_WIDGET(view_)), 1);
  if (video_subsurface_ != nullptr) {
    gint vx = 0;
    gint vy = 0;
    if (window_ != nullptr) {
      gtk_widget_translate_coordinates(GTK_WIDGET(view_), GTK_WIDGET(window_),
                                       0, 0, &vx, &vy);
    }
    wl_subsurface_set_position(video_subsurface_, vx + custom_left_px_ / scale,
                               vy + custom_top_px_ / scale);
    if (parent_surface_ != nullptr) {
      wl_surface_commit(parent_surface_);
    }
    if (wl_display_ != nullptr) {
      wl_display_flush(wl_display_);
    }
  }

  const int aligned_w = AlignDimensionToScale(custom_width_px_, scale);
  const int aligned_h = AlignDimensionToScale(custom_height_px_, scale);
  {
    std::lock_guard<std::mutex> lock(render_mutex_);
    pending_width_ = aligned_w;
    pending_height_ = aligned_h;
    pending_scale_ = scale;
    pending_resize_ = true;
    force_redraw_ = true;
  }
  render_cv_.notify_one();
}

void WaylandHdrSurfaceController::SetVisible(bool visible) {
  if (!attached_) return;
  {
    std::lock_guard<std::mutex> lock(render_mutex_);
    if (visible_ != visible) {
      visible_ = visible;
      visibility_dirty_ = true;
      if (visible) {
        force_redraw_ = true;
      }
    }
  }
  render_cv_.notify_one();
}

void WaylandHdrSurfaceController::SyncSurfaceGeometryFromView() {
  if (view_ == nullptr || window_ == nullptr) return;
  const gint scale =
      (std::max)(gtk_widget_get_scale_factor(GTK_WIDGET(view_)), 1);

  gint vx = 0;
  gint vy = 0;
  gtk_widget_translate_coordinates(GTK_WIDGET(view_), GTK_WIDGET(window_), 0, 0,
                                   &vx, &vy);

  int target_w = 1;
  int target_h = 1;
  if (has_custom_rect_) {
    if (video_subsurface_ != nullptr) {
      wl_subsurface_set_position(video_subsurface_,
                                 vx + custom_left_px_ / scale,
                                 vy + custom_top_px_ / scale);
    }
    target_w = custom_width_px_;
    target_h = custom_height_px_;
  } else {
    GtkAllocation alloc{};
    gtk_widget_get_allocation(GTK_WIDGET(view_), &alloc);
    if (video_subsurface_ != nullptr) {
      wl_subsurface_set_position(video_subsurface_, vx, vy);
    }
    target_w = (std::max)(alloc.width * scale, 1);
    target_h = (std::max)(alloc.height * scale, 1);
  }

  if (parent_surface_ != nullptr) {
    wl_surface_commit(parent_surface_);
  }
  if (wl_display_ != nullptr) {
    wl_display_flush(wl_display_);
  }

  const int aligned_w = AlignDimensionToScale(target_w, scale);
  const int aligned_h = AlignDimensionToScale(target_h, scale);
  {
    std::lock_guard<std::mutex> lock(render_mutex_);
    if (pending_width_ != aligned_w || pending_height_ != aligned_h ||
        pending_scale_ != scale) {
      pending_width_ = aligned_w;
      pending_height_ = aligned_h;
      pending_scale_ = scale;
      pending_resize_ = true;
    }
    if (attached_) {
      force_redraw_ = true;
    }
  }
  if (attached_) {
    render_cv_.notify_one();
  }
}

void WaylandHdrSurfaceController::RecreateSubsurfaceForParent(
    struct wl_surface* new_parent,
    uint32_t new_parent_id) {
  if (video_subsurface_ != nullptr) {
    wl_subsurface_destroy(video_subsurface_);
    video_subsurface_ = nullptr;
  }
  if (color_surface_feedback_ != nullptr) {
    wp_color_management_surface_feedback_v1_destroy(color_surface_feedback_);
    color_surface_feedback_ = nullptr;
  }

  parent_surface_ = new_parent;
  parent_surface_id_ = new_parent_id;
  if (new_parent == nullptr || subcompositor_ == nullptr ||
      video_surface_ == nullptr) {
    return;
  }

  video_subsurface_ = wl_subcompositor_get_subsurface(
      subcompositor_, video_surface_, new_parent);
  if (video_subsurface_ != nullptr) {
    wl_subsurface_place_below(video_subsurface_, new_parent);
    wl_subsurface_set_desync(video_subsurface_);
  }
  CreateFeedbackForParent(new_parent);
  SyncSurfaceGeometryFromView();
}

void WaylandHdrSurfaceController::CheckParentSurfaceReplaced() {
  if (!attached_ || window_ == nullptr) return;
  GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(window_));
  struct wl_surface* current_parent =
      (gdk_win != nullptr && GDK_IS_WAYLAND_WINDOW(gdk_win))
          ? gdk_wayland_window_get_wl_surface(gdk_win)
          : nullptr;
  const uint32_t current_id =
      (current_parent != nullptr)
          ? wl_proxy_get_id(reinterpret_cast<struct wl_proxy*>(current_parent))
          : 0u;
  if (current_parent != parent_surface_ || current_id != parent_surface_id_) {
    RecreateSubsurfaceForParent(current_parent, current_id);
  }
}

void WaylandHdrSurfaceController::OnViewSizeAllocate(
    GtkWidget* /*widget*/,
    GtkAllocation* /*allocation*/,
    gpointer user_data) {
  auto* self = static_cast<WaylandHdrSurfaceController*>(user_data);
  if (self == nullptr || !self->attached_) return;
  self->CheckParentSurfaceReplaced();
  self->SyncSurfaceGeometryFromView();
}

void WaylandHdrSurfaceController::OnViewScaleFactorChanged(
    GObject* /*object*/,
    GParamSpec* /*pspec*/,
    gpointer user_data) {
  auto* self = static_cast<WaylandHdrSurfaceController*>(user_data);
  if (self == nullptr || !self->attached_) return;
  self->SyncSurfaceGeometryFromView();
}

gboolean WaylandHdrSurfaceController::OnWindowMapEvent(GtkWidget* /*widget*/,
                                                       GdkEvent* /*event*/,
                                                       gpointer user_data) {
  auto* self = static_cast<WaylandHdrSurfaceController*>(user_data);
  if (self != nullptr && self->attached_) {
    self->CheckParentSurfaceReplaced();
  }
  return GDK_EVENT_PROPAGATE;
}

void WaylandHdrSurfaceController::DisconnectGtkSignals() {
  if (preferred_changed_idle_id_ != 0) {
    g_source_remove(preferred_changed_idle_id_);
    preferred_changed_idle_id_ = 0;
  }
  if (view_ != nullptr && size_allocate_handler_id_ != 0) {
    g_signal_handler_disconnect(GTK_WIDGET(view_), size_allocate_handler_id_);
    size_allocate_handler_id_ = 0;
  }
  if (view_ != nullptr && scale_factor_handler_id_ != 0) {
    g_signal_handler_disconnect(G_OBJECT(view_), scale_factor_handler_id_);
    scale_factor_handler_id_ = 0;
  }
  if (window_ != nullptr && map_event_handler_id_ != 0) {
    g_signal_handler_disconnect(GTK_WIDGET(window_), map_event_handler_id_);
    map_event_handler_id_ = 0;
  }
}

void WaylandHdrSurfaceController::TeardownWaylandObjects() {
  if (egl_window_ != nullptr) {
    wl_egl_window_destroy(egl_window_);
    egl_window_ = nullptr;
  }
  if (color_surface_ != nullptr) {
    wp_color_management_surface_v1_destroy(color_surface_);
    color_surface_ = nullptr;
  }
  if (color_surface_feedback_ != nullptr) {
    wp_color_management_surface_feedback_v1_destroy(color_surface_feedback_);
    color_surface_feedback_ = nullptr;
  }
  if (video_subsurface_ != nullptr) {
    wl_subsurface_destroy(video_subsurface_);
    video_subsurface_ = nullptr;
  }
  if (video_surface_ != nullptr) {
    wl_surface_destroy(video_surface_);
    video_surface_ = nullptr;
  }
  if (color_manager_ != nullptr) {
    wp_color_manager_v1_destroy(color_manager_);
    color_manager_ = nullptr;
  }
  if (subcompositor_ != nullptr) {
    wl_subcompositor_destroy(subcompositor_);
    subcompositor_ = nullptr;
  }
  if (compositor_ != nullptr) {
    wl_compositor_destroy(compositor_);
    compositor_ = nullptr;
  }
  if (registry_ != nullptr) {
    wl_registry_destroy(registry_);
    registry_ = nullptr;
  }
  if (wl_display_ != nullptr) {
    wl_display_flush(wl_display_);
  }
  if (cm_queue_ != nullptr) {
    wl_event_queue_destroy(cm_queue_);
    cm_queue_ = nullptr;
  }
  wl_display_ = nullptr;
  parent_surface_ = nullptr;
  parent_surface_id_ = 0;
  cm_version_ = 0;
  cm_caps_ = ColorManagerCaps{};
}

void WaylandHdrSurfaceController::Detach() {
  attached_ = false;
  has_custom_rect_ = false;
  bit_depth_ = 0;

  DisconnectGtkSignals();

  if (render_context_ != nullptr && mpv_api_.set_update_callback != nullptr) {
    mpv_api_.set_update_callback(render_context_, nullptr, nullptr);
  }

  if (render_thread_.joinable()) {
    {
      std::lock_guard<std::mutex> lock(render_mutex_);
      stop_requested_ = true;
    }
    render_cv_.notify_one();
    render_thread_.join();
  }

  TeardownWaylandObjects();
  mpv_api_.Unload();
  SetTransparentBackdrop(false);
}

#endif  // defined(GDK_WINDOWING_WAYLAND) && defined(FIRA_HAS_WAYLAND_EGL)
