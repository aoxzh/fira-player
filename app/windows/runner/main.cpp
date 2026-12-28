#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <filesystem>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

std::wstring Utf16FromUtf8(const std::string& utf8_string) {
  if (utf8_string.empty()) {
    return std::wstring();
  }
  const int input_length = static_cast<int>(utf8_string.size());
  const int target_length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(), input_length,
      nullptr, 0);
  if (target_length <= 0) {
    return std::wstring();
  }
  std::wstring utf16_string(static_cast<size_t>(target_length), L'\0');
  const int converted_length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(), input_length,
      utf16_string.data(), target_length);
  if (converted_length <= 0) {
    return std::wstring();
  }
  return utf16_string;
}

// Normalize Windows CLI startup arguments ("Open With" file paths, relative
// paths, and direct URLs) before passing them to Dart `main(List<String> args)`.
std::vector<std::string> NormalizeLaunchArguments(
    std::vector<std::string> raw_args) {
  std::vector<std::string> normalized;
  normalized.reserve(raw_args.size());
  for (auto& arg : raw_args) {
    if (arg.empty()) continue;
    // Keep CLI flags (`--flag`) and URIs (`http://`, `https://`, `fira://`,
    // `file://`, etc.) intact for Dart-side classification.
    if (arg.front() == '-' || arg.find("://") != std::string::npos) {
      normalized.push_back(std::move(arg));
      continue;
    }
    std::wstring wide_arg = Utf16FromUtf8(arg);
    if (!wide_arg.empty()) {
      std::error_code ec;
      std::filesystem::path candidate(wide_arg);
      if (candidate.is_relative() && std::filesystem::exists(candidate, ec)) {
        std::filesystem::path resolved =
            std::filesystem::absolute(candidate, ec);
        if (!ec) {
          normalized.push_back(Utf8FromUtf16(resolved.wstring().c_str()));
          continue;
        }
      }
    }
    normalized.push_back(std::move(arg));
  }
  return normalized;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      NormalizeLaunchArguments(GetCommandLineArguments());

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // Disable Impeller on Windows so Flutter uses Skia instead of allocating
  // persistent OpenGL ES / ANGLE GPU slabs on the first populated frame.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"fira_player", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
