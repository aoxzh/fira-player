cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES C CXX)

# Optional Wayland HDR10 (`wp_color_management_v1` + `wl_egl_window`) support.
# Compiled conditionally so X11-only Linux environments keep building cleanly.
pkg_check_modules(WAYLAND_HDR QUIET IMPORTED_TARGET wayland-client wayland-egl)
pkg_check_modules(EPOXY_HDR QUIET IMPORTED_TARGET epoxy)
pkg_check_modules(EGL_HDR QUIET IMPORTED_TARGET egl)

set(RUNNER_SOURCES
  "desktop_platform_linux.cc"
  "main.cc"
  "my_application.cc"
  "wayland_hdr_surface_controller.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

if(WAYLAND_HDR_FOUND AND (EPOXY_HDR_FOUND OR EGL_HDR_FOUND))
  list(APPEND RUNNER_SOURCES
    "protocols/color-management-v1-client-protocol.c"
  )
endif()

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} ${RUNNER_SOURCES})

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
target_link_libraries(${BINARY_NAME} PRIVATE ${CMAKE_DL_LIBS})

if(WAYLAND_HDR_FOUND AND (EPOXY_HDR_FOUND OR EGL_HDR_FOUND))
  target_compile_definitions(${BINARY_NAME} PRIVATE FIRA_HAS_WAYLAND_EGL=1)
  target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::WAYLAND_HDR)
  if(EPOXY_HDR_FOUND)
    target_compile_definitions(${BINARY_NAME} PRIVATE FIRA_HAS_EPOXY=1)
    target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::EPOXY_HDR)
  else()
    target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::EGL_HDR)
  endif()
endif()

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
