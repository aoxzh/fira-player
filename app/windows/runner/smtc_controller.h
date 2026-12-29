#ifndef RUNNER_SMTC_CONTROLLER_H_
#define RUNNER_SMTC_CONTROLLER_H_

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

// Native Windows System Media Transport Controls (SMTC) controller using
// standard Windows SDK WinRT/COM/WRL headers (zero NuGet dependencies,
// compatible with /W4 /WX and _HAS_EXCEPTIONS=0).
class SmtcController {
 public:
  struct ActionEvent {
    std::string type;
    std::optional<int64_t> position_ms;
    std::optional<int64_t> offset_ms;
  };

  struct SessionParams {
    std::string title;
    std::string subtitle;
    std::string artwork_path;
    int64_t duration_ms = 0;
    bool is_playing = true;
    int64_t position_ms = 0;
    double speed = 1.0;
    bool can_skip_next = false;
    bool can_skip_prev = false;
  };

  struct PlaybackStateParams {
    bool is_playing = false;
    int64_t position_ms = 0;
    double speed = 1.0;
    bool can_skip_next = false;
    bool can_skip_prev = false;
    std::optional<int64_t> duration_ms;
    std::optional<std::string> title;
    std::optional<std::string> subtitle;
    std::optional<std::string> artwork_path;
  };

  SmtcController(HWND hwnd, UINT notify_message);
  ~SmtcController();

  SmtcController(const SmtcController&) = delete;
  SmtcController& operator=(const SmtcController&) = delete;

  // Initializes WinRT SMTC for the target HWND. Returns false and degrades
  // silently if WinRT/SMTC is unavailable in the host environment.
  bool Initialize();

  // Starts or refreshes a media session on Windows 10/11 SMTC flyout.
  bool StartSession(const SessionParams& params);

  // Updates playback status, transport buttons, timeline, and optional metadata.
  bool UpdatePlaybackState(const PlaybackStateParams& params);

  // Clears and disables SMTC cleanly when playback ends.
  bool StopSession();

  // Detaches WinRT callbacks and releases COM objects. Safe to call multiple times.
  void Shutdown();

  // Drains queued SMTC button/seek events on the Win32 UI thread.
  std::vector<ActionEvent> DrainPendingEvents();

 private:
  struct SharedCallbackState {
    std::mutex mutex;
    std::atomic<bool> alive{true};
    HWND hwnd = nullptr;
    UINT notify_message = 0;
    std::vector<ActionEvent> pending_events;
  };

  struct Impl;

  void PushMetadata(const std::string& title,
                    const std::string& subtitle,
                    const std::string& artwork_path,
                    bool update_thumbnail);
  void PushPlaybackState(bool is_playing,
                         int64_t position_ms,
                         double speed,
                         bool can_skip_next,
                         bool can_skip_prev);
  void PushTimeline(int64_t position_ms, int64_t duration_ms);

  HWND hwnd_ = nullptr;
  UINT notify_message_ = 0;
  bool initialized_ = false;
  bool ro_initialized_ = false;
  int64_t cached_duration_ms_ = 0;
  std::string cached_title_ = "Fira Player";
  std::string cached_subtitle_;
  std::string cached_artwork_path_;
  std::shared_ptr<SharedCallbackState> shared_state_;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_SMTC_CONTROLLER_H_
