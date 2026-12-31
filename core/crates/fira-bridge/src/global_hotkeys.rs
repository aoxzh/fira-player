// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Cross-platform desktop global hotkeys listener (works while backgrounded or minimized).
//!
//! Default video playback bindings:
//! - Windows / Linux (`Ctrl+Alt+<Key>`):
//!   - `Ctrl+Alt+P`: `play_pause`
//!   - `Ctrl+Alt+Right`: `seek_forward`
//!   - `Ctrl+Alt+Left`: `seek_backward`
//!   - `Ctrl+Alt+N`: `next_episode`
//!   - `Ctrl+Alt+M`: `toggle_mute`
//!   - `Ctrl+Alt+H`: `toggle_window`
//! - macOS: same actions using `Cmd+Option+<Key>`.
//!
//! Platform backends:
//! - Windows: Win32 `RegisterHotKey` via `windows-sys` on a dedicated message-loop thread.
//! - macOS: Carbon `RegisterEventHotKey` + `InstallEventHandler` (signature `b"FIRA"`).
//! - Linux: runtime `dlopen("libX11.so.6")` + Wayland `org.freedesktop.portal.GlobalShortcuts`
//!   via `dlopen("libgio-2.0.so.0")` (zero extra compile-time deps).
//! - Android / iOS / other: clean no-op stub.

use std::collections::{HashSet, VecDeque};
use std::fmt;
use std::sync::{Mutex, OnceLock};

/// Maximum queued fired hotkey actions retained between Dart polls.
const MAX_PENDING_ACTIONS: usize = 32;

/// Global hotkey modifier flags.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash)]
pub struct Modifiers {
    /// Control key (`Ctrl` / `Control`).
    pub ctrl: bool,
    /// Alt / Option key (`Alt` / `Option` / `Opt`).
    pub alt: bool,
    /// Shift key (`Shift`).
    pub shift: bool,
    /// Meta / Command / Super / Win key (`Cmd` / `Meta` / `Super` / `Win`).
    pub meta: bool,
}

impl Modifiers {
    /// Returns `true` when no modifier keys are set.
    pub const fn is_empty(&self) -> bool {
        !self.ctrl && !self.alt && !self.shift && !self.meta
    }
}

/// Primary key component of a global hotkey binding.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum HotkeyKey {
    /// ASCII uppercase letter `'A'..='Z'` or digit `'0'..='9'`.
    Char(char),
    /// Left arrow key.
    Left,
    /// Right arrow key.
    Right,
    /// Up arrow key.
    Up,
    /// Down arrow key.
    Down,
    /// Space bar.
    Space,
    /// Enter / Return key.
    Enter,
    /// Escape key.
    Escape,
    /// Tab key.
    Tab,
    /// Backspace key.
    Backspace,
    /// Delete key.
    Delete,
    /// Home key.
    Home,
    /// End key.
    End,
    /// PageUp key.
    PageUp,
    /// PageDown key.
    PageDown,
    /// Function key `F1`..=`F12`.
    F(u8),
    /// Hardware media play/pause key.
    MediaPlayPause,
    /// Hardware media next track key.
    MediaNext,
    /// Hardware media previous track key.
    MediaPrevious,
    /// Hardware media stop key.
    MediaStop,
}

impl HotkeyKey {
    const fn allows_unmodified(&self) -> bool {
        matches!(
            self,
            Self::F(_)
                | Self::MediaPlayPause
                | Self::MediaNext
                | Self::MediaPrevious
                | Self::MediaStop
        )
    }

    fn canonical_name(self) -> String {
        match self {
            Self::Char(c) => c.to_string(),
            Self::Left => "Left".to_string(),
            Self::Right => "Right".to_string(),
            Self::Up => "Up".to_string(),
            Self::Down => "Down".to_string(),
            Self::Space => "Space".to_string(),
            Self::Enter => "Enter".to_string(),
            Self::Escape => "Escape".to_string(),
            Self::Tab => "Tab".to_string(),
            Self::Backspace => "Backspace".to_string(),
            Self::Delete => "Delete".to_string(),
            Self::Home => "Home".to_string(),
            Self::End => "End".to_string(),
            Self::PageUp => "PageUp".to_string(),
            Self::PageDown => "PageDown".to_string(),
            Self::F(n) => format!("F{n}"),
            Self::MediaPlayPause => "MediaPlayPause".to_string(),
            Self::MediaNext => "MediaNext".to_string(),
            Self::MediaPrevious => "MediaPrevious".to_string(),
            Self::MediaStop => "MediaStop".to_string(),
        }
    }

    fn xdg_keysym_name(self) -> String {
        match self {
            Self::Char(c) => c.to_ascii_lowercase().to_string(),
            Self::Left => "Left".to_string(),
            Self::Right => "Right".to_string(),
            Self::Up => "Up".to_string(),
            Self::Down => "Down".to_string(),
            Self::Space => "space".to_string(),
            Self::Enter => "Return".to_string(),
            Self::Escape => "Escape".to_string(),
            Self::Tab => "Tab".to_string(),
            Self::Backspace => "BackSpace".to_string(),
            Self::Delete => "Delete".to_string(),
            Self::Home => "Home".to_string(),
            Self::End => "End".to_string(),
            Self::PageUp => "Page_Up".to_string(),
            Self::PageDown => "Page_Down".to_string(),
            Self::F(n) => format!("F{n}"),
            Self::MediaPlayPause => "XF86AudioPlay".to_string(),
            Self::MediaNext => "XF86AudioNext".to_string(),
            Self::MediaPrevious => "XF86AudioPrev".to_string(),
            Self::MediaStop => "XF86AudioStop".to_string(),
        }
    }
}

/// Parsed cross-platform hotkey specification.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct ParsedHotkey {
    /// Modifier key flags.
    pub modifiers: Modifiers,
    /// Primary key.
    pub key: HotkeyKey,
}

impl ParsedHotkey {
    /// Format into canonical display syntax (e.g. `Ctrl+Alt+P`, `Cmd+Option+Right`).
    pub fn to_canonical_spec(self) -> String {
        let mut parts = Vec::with_capacity(5);
        if self.modifiers.ctrl {
            parts.push("Ctrl".to_string());
        }
        if self.modifiers.meta {
            parts.push(if cfg!(target_os = "macos") {
                "Cmd".to_string()
            } else {
                "Meta".to_string()
            });
        }
        if self.modifiers.alt {
            parts.push(if cfg!(target_os = "macos") {
                "Option".to_string()
            } else {
                "Alt".to_string()
            });
        }
        if self.modifiers.shift {
            parts.push("Shift".to_string());
        }
        parts.push(self.key.canonical_name());
        parts.join("+")
    }

    /// Format into Wayland `org.freedesktop.portal.GlobalShortcuts` trigger format.
    #[cfg_attr(not(any(target_os = "linux", test)), allow(dead_code))]
    pub fn to_xdg_trigger(self) -> String {
        let mut out = String::new();
        if self.modifiers.ctrl {
            out.push_str("<Control>");
        }
        if self.modifiers.alt {
            out.push_str("<Alt>");
        }
        if self.modifiers.shift {
            out.push_str("<Shift>");
        }
        if self.modifiers.meta {
            out.push_str("<Super>");
        }
        out.push_str(&self.key.xdg_keysym_name());
        out
    }
}

impl fmt::Display for ParsedHotkey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.to_canonical_spec())
    }
}

/// Parse a cross-platform hotkey specification string (e.g. `"Ctrl+Alt+P"` or `"F9"`).
pub fn parse_hotkey_spec(spec: &str) -> Result<ParsedHotkey, String> {
    let trimmed = spec.trim();
    if trimmed.is_empty() {
        return Err("hotkey specification must not be empty".to_string());
    }

    let mut modifiers = Modifiers::default();
    let mut key: Option<HotkeyKey> = None;

    for raw_token in trimmed.split('+') {
        let token = raw_token.trim();
        if token.is_empty() {
            return Err(format!("empty token in hotkey spec '{spec}'"));
        }
        let lower = token.to_ascii_lowercase();
        match lower.as_str() {
            "ctrl" | "control" => modifiers.ctrl = true,
            "alt" | "option" | "opt" => modifiers.alt = true,
            "shift" => modifiers.shift = true,
            "cmd" | "command" | "meta" | "super" | "win" | "logo" => modifiers.meta = true,
            _ => {
                if key.is_some() {
                    return Err(format!(
                        "multiple primary keys specified in hotkey spec '{spec}'"
                    ));
                }
                key = Some(parse_primary_key(&lower, token)?);
            }
        }
    }

    let primary = key.ok_or_else(|| format!("missing primary key in hotkey spec '{spec}'"))?;
    if modifiers.is_empty() && !primary.allows_unmodified() {
        return Err(format!(
            "hotkey spec '{spec}' requires at least one modifier key (e.g. Ctrl, Alt, Cmd, Shift)"
        ));
    }
    Ok(ParsedHotkey {
        modifiers,
        key: primary,
    })
}

fn parse_primary_key(lower: &str, original: &str) -> Result<HotkeyKey, String> {
    if lower.len() == 1 {
        if let Some(ch) = lower.chars().next() {
            if ch.is_ascii_alphabetic() {
                return Ok(HotkeyKey::Char(ch.to_ascii_uppercase()));
            }
            if ch.is_ascii_digit() {
                return Ok(HotkeyKey::Char(ch));
            }
        }
    }

    if let Some(rest) = lower.strip_prefix('f') {
        if let Ok(num) = rest.parse::<u8>() {
            if (1..=12).contains(&num) {
                return Ok(HotkeyKey::F(num));
            }
        }
    }

    match lower {
        "left" | "arrowleft" => Ok(HotkeyKey::Left),
        "right" | "arrowright" => Ok(HotkeyKey::Right),
        "up" | "arrowup" => Ok(HotkeyKey::Up),
        "down" | "arrowdown" => Ok(HotkeyKey::Down),
        "space" | "spacebar" => Ok(HotkeyKey::Space),
        "enter" | "return" => Ok(HotkeyKey::Enter),
        "esc" | "escape" => Ok(HotkeyKey::Escape),
        "tab" => Ok(HotkeyKey::Tab),
        "backspace" | "bs" => Ok(HotkeyKey::Backspace),
        "delete" | "del" => Ok(HotkeyKey::Delete),
        "home" => Ok(HotkeyKey::Home),
        "end" => Ok(HotkeyKey::End),
        "pageup" | "pgup" | "page_up" => Ok(HotkeyKey::PageUp),
        "pagedown" | "pgdn" | "page_down" => Ok(HotkeyKey::PageDown),
        "mediaplaypause" | "audioplay" | "xf86audioplay" => Ok(HotkeyKey::MediaPlayPause),
        "medianext" | "audionext" | "xf86audionext" => Ok(HotkeyKey::MediaNext),
        "mediaprevious" | "mediaprev" | "audioprev" | "xf86audioprev" => {
            Ok(HotkeyKey::MediaPrevious)
        }
        "mediastop" | "audiostop" | "xf86audiostop" => Ok(HotkeyKey::MediaStop),
        _ => Err(format!("unsupported hotkey token '{original}'")),
    }
}

/// Default video playback global hotkey bindings for a platform family.
pub fn default_bindings_for(macos: bool) -> Vec<(String, String)> {
    let prefix = if macos { "Cmd+Option" } else { "Ctrl+Alt" };
    [
        ("play_pause", "P"),
        ("seek_forward", "Right"),
        ("seek_backward", "Left"),
        ("next_episode", "N"),
        ("toggle_mute", "M"),
        ("toggle_window", "H"),
    ]
    .into_iter()
    .map(|(action, key)| (action.to_string(), format!("{prefix}+{key}")))
    .collect()
}

/// Default global hotkey bindings for the current target OS.
pub fn default_bindings() -> Vec<(String, String)> {
    default_bindings_for(cfg!(target_os = "macos"))
}

/// Short English description shown by the Wayland GlobalShortcuts portal.
#[cfg_attr(not(any(target_os = "linux", test)), allow(dead_code))]
pub fn action_description(action: &str) -> &'static str {
    match action {
        "play_pause" => "Play / Pause",
        "seek_forward" => "Seek Forward",
        "seek_backward" => "Seek Backward",
        "next_episode" => "Next Episode",
        "toggle_mute" => "Toggle Mute",
        "toggle_window" => "Show / Hide Window",
        _ => "Fira Player Shortcut",
    }
}

#[derive(Debug, Clone)]
struct StoredBinding {
    action: String,
    spec: String,
    #[cfg_attr(
        not(any(target_os = "windows", target_os = "macos", target_os = "linux", test)),
        allow(dead_code)
    )]
    parsed: ParsedHotkey,
}

fn binding_store() -> &'static Mutex<Option<Vec<StoredBinding>>> {
    static STORE: OnceLock<Mutex<Option<Vec<StoredBinding>>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(None))
}

fn action_queue() -> &'static Mutex<VecDeque<String>> {
    static QUEUE: OnceLock<Mutex<VecDeque<String>>> = OnceLock::new();
    QUEUE.get_or_init(|| Mutex::new(VecDeque::with_capacity(MAX_PENDING_ACTIONS)))
}

#[cfg_attr(
    not(any(target_os = "windows", target_os = "macos", target_os = "linux", test)),
    allow(dead_code)
)]
fn enqueue_action(action: String) {
    let mut queue = action_queue().lock().unwrap_or_else(|e| e.into_inner());
    if queue.len() >= MAX_PENDING_ACTIONS {
        let _ = queue.pop_front();
    }
    queue.push_back(action);
}

/// Drain all queued global hotkey action names (oldest first).
pub fn drain_pending_actions() -> Vec<String> {
    let mut queue = action_queue().lock().unwrap_or_else(|e| e.into_inner());
    queue.drain(..).collect()
}

fn parse_binding_list(bindings: &[(String, String)]) -> Result<Vec<StoredBinding>, String> {
    let mut parsed_list = Vec::with_capacity(bindings.len());
    let mut seen_hotkeys = HashSet::with_capacity(bindings.len());
    let mut seen_actions = HashSet::with_capacity(bindings.len());

    for (action, spec) in bindings {
        let action_trimmed = action.trim();
        if action_trimmed.is_empty() {
            return Err("hotkey action name must not be empty".to_string());
        }
        if !seen_actions.insert(action_trimmed.to_string()) {
            return Err(format!("duplicate hotkey action '{action_trimmed}'"));
        }
        let parsed = parse_hotkey_spec(spec)?;
        if !seen_hotkeys.insert(parsed) {
            return Err(format!(
                "duplicate hotkey '{}' assigned to action '{action_trimmed}'",
                parsed.to_canonical_spec()
            ));
        }
        parsed_list.push(StoredBinding {
            action: action_trimmed.to_string(),
            spec: spec.trim().to_string(),
            parsed,
        });
    }
    Ok(parsed_list)
}

#[cfg_attr(
    not(any(target_os = "windows", target_os = "macos", target_os = "linux", test)),
    allow(dead_code)
)]
fn active_parsed_bindings() -> Vec<(String, ParsedHotkey)> {
    let guard = binding_store().lock().unwrap_or_else(|e| e.into_inner());
    if let Some(custom) = guard.as_ref() {
        return custom
            .iter()
            .map(|b| (b.action.clone(), b.parsed))
            .collect();
    }
    drop(guard);
    default_bindings()
        .into_iter()
        .filter_map(|(action, spec)| parse_hotkey_spec(&spec).ok().map(|p| (action, p)))
        .collect()
}

/// Return the active global hotkey bindings `(action, spec)`.
pub fn current_bindings() -> Vec<(String, String)> {
    let guard = binding_store().lock().unwrap_or_else(|e| e.into_inner());
    if let Some(custom) = guard.as_ref() {
        return custom
            .iter()
            .map(|b| (b.action.clone(), b.spec.clone()))
            .collect();
    }
    drop(guard);
    default_bindings()
}

/// Validate and apply custom global hotkey bindings, hot-reloading OS registrations if active.
pub fn set_bindings(bindings: &[(String, String)]) -> Result<(), String> {
    let parsed = parse_binding_list(bindings)?;
    {
        let mut guard = binding_store().lock().unwrap_or_else(|e| e.into_inner());
        *guard = Some(parsed);
    }
    platform::notify_bindings_changed();
    Ok(())
}

/// Restore default global hotkey bindings and hot-reload OS registrations if active.
pub fn reset_bindings() {
    {
        let mut guard = binding_store().lock().unwrap_or_else(|e| e.into_inner());
        *guard = None;
    }
    platform::notify_bindings_changed();
}

/// Start the platform global hotkey listener (idempotent; no-op on mobile/unsupported OS).
pub fn start() {
    platform::start();
}

#[cfg_attr(not(any(target_os = "windows", test)), allow(dead_code))]
fn to_windows_vk_and_mods(hk: &ParsedHotkey) -> Option<(u32, u32)> {
    const MOD_ALT_BIT: u32 = 0x0001;
    const MOD_CONTROL_BIT: u32 = 0x0002;
    const MOD_SHIFT_BIT: u32 = 0x0004;
    const MOD_WIN_BIT: u32 = 0x0008;
    const MOD_NOREPEAT_BIT: u32 = 0x4000;

    let mut mods = MOD_NOREPEAT_BIT;
    if hk.modifiers.alt {
        mods |= MOD_ALT_BIT;
    }
    if hk.modifiers.ctrl {
        mods |= MOD_CONTROL_BIT;
    }
    if hk.modifiers.shift {
        mods |= MOD_SHIFT_BIT;
    }
    if hk.modifiers.meta {
        mods |= MOD_WIN_BIT;
    }

    let vk: u32 = match hk.key {
        HotkeyKey::Char(c) if c.is_ascii_uppercase() || c.is_ascii_digit() => u32::from(c as u8),
        HotkeyKey::Char(_) => return None,
        HotkeyKey::Left => 0x25,
        HotkeyKey::Up => 0x26,
        HotkeyKey::Right => 0x27,
        HotkeyKey::Down => 0x28,
        HotkeyKey::Space => 0x20,
        HotkeyKey::Enter => 0x0D,
        HotkeyKey::Escape => 0x1B,
        HotkeyKey::Tab => 0x09,
        HotkeyKey::Backspace => 0x08,
        HotkeyKey::Delete => 0x2E,
        HotkeyKey::Home => 0x24,
        HotkeyKey::End => 0x23,
        HotkeyKey::PageUp => 0x21,
        HotkeyKey::PageDown => 0x22,
        HotkeyKey::F(n) if (1..=12).contains(&n) => 0x6F + u32::from(n),
        HotkeyKey::F(_) => return None,
        HotkeyKey::MediaPlayPause => 0xB3,
        HotkeyKey::MediaNext => 0xB0,
        HotkeyKey::MediaPrevious => 0xB1,
        HotkeyKey::MediaStop => 0xB2,
    };
    Some((mods, vk))
}

#[cfg_attr(not(any(target_os = "macos", test)), allow(dead_code))]
fn to_macos_keycode_and_mods(hk: &ParsedHotkey) -> Option<(u32, u32)> {
    const CMD_KEY: u32 = 1 << 8;
    const SHIFT_KEY: u32 = 1 << 9;
    const OPTION_KEY: u32 = 1 << 11;
    const CONTROL_KEY: u32 = 1 << 12;

    let mut mods = 0u32;
    if hk.modifiers.meta {
        mods |= CMD_KEY;
    }
    if hk.modifiers.shift {
        mods |= SHIFT_KEY;
    }
    if hk.modifiers.alt {
        mods |= OPTION_KEY;
    }
    if hk.modifiers.ctrl {
        mods |= CONTROL_KEY;
    }

    let keycode: u32 = match hk.key {
        HotkeyKey::Char('A') => 0,
        HotkeyKey::Char('S') => 1,
        HotkeyKey::Char('D') => 2,
        HotkeyKey::Char('F') => 3,
        HotkeyKey::Char('H') => 4,
        HotkeyKey::Char('G') => 5,
        HotkeyKey::Char('Z') => 6,
        HotkeyKey::Char('X') => 7,
        HotkeyKey::Char('C') => 8,
        HotkeyKey::Char('V') => 9,
        HotkeyKey::Char('B') => 11,
        HotkeyKey::Char('Q') => 12,
        HotkeyKey::Char('W') => 13,
        HotkeyKey::Char('E') => 14,
        HotkeyKey::Char('R') => 15,
        HotkeyKey::Char('Y') => 16,
        HotkeyKey::Char('T') => 17,
        HotkeyKey::Char('1') => 18,
        HotkeyKey::Char('2') => 19,
        HotkeyKey::Char('3') => 20,
        HotkeyKey::Char('4') => 21,
        HotkeyKey::Char('6') => 22,
        HotkeyKey::Char('5') => 23,
        HotkeyKey::Char('9') => 25,
        HotkeyKey::Char('7') => 26,
        HotkeyKey::Char('8') => 28,
        HotkeyKey::Char('0') => 29,
        HotkeyKey::Char('O') => 31,
        HotkeyKey::Char('U') => 32,
        HotkeyKey::Char('I') => 34,
        HotkeyKey::Char('P') => 35,
        HotkeyKey::Char('L') => 37,
        HotkeyKey::Char('J') => 38,
        HotkeyKey::Char('K') => 40,
        HotkeyKey::Char('N') => 45,
        HotkeyKey::Char('M') => 46,
        HotkeyKey::Char(_) => return None,
        HotkeyKey::Enter => 36,
        HotkeyKey::Tab => 48,
        HotkeyKey::Space => 49,
        HotkeyKey::Backspace => 51,
        HotkeyKey::Escape => 53,
        HotkeyKey::F(1) => 122,
        HotkeyKey::F(2) => 120,
        HotkeyKey::F(3) => 99,
        HotkeyKey::F(4) => 118,
        HotkeyKey::F(5) => 96,
        HotkeyKey::F(6) => 97,
        HotkeyKey::F(7) => 98,
        HotkeyKey::F(8) => 100,
        HotkeyKey::F(9) => 101,
        HotkeyKey::F(10) => 109,
        HotkeyKey::F(11) => 103,
        HotkeyKey::F(12) => 111,
        HotkeyKey::F(_) => return None,
        HotkeyKey::Home => 115,
        HotkeyKey::PageUp => 116,
        HotkeyKey::Delete => 117,
        HotkeyKey::End => 119,
        HotkeyKey::PageDown => 121,
        HotkeyKey::Left => 123,
        HotkeyKey::Right => 124,
        HotkeyKey::Down => 125,
        HotkeyKey::Up => 126,
        HotkeyKey::MediaPlayPause
        | HotkeyKey::MediaNext
        | HotkeyKey::MediaPrevious
        | HotkeyKey::MediaStop => return None,
    };
    Some((keycode, mods))
}

#[cfg_attr(not(any(target_os = "linux", test)), allow(dead_code))]
fn to_x11_keysym_and_mods(hk: &ParsedHotkey) -> Option<(u32, u32)> {
    const SHIFT_MASK: u32 = 1 << 0;
    const CONTROL_MASK: u32 = 1 << 2;
    const MOD1_MASK: u32 = 1 << 3;
    const MOD4_MASK: u32 = 1 << 6;

    let mut mods = 0u32;
    if hk.modifiers.shift {
        mods |= SHIFT_MASK;
    }
    if hk.modifiers.ctrl {
        mods |= CONTROL_MASK;
    }
    if hk.modifiers.alt {
        mods |= MOD1_MASK;
    }
    if hk.modifiers.meta {
        mods |= MOD4_MASK;
    }

    let keysym: u32 = match hk.key {
        HotkeyKey::Char(c) if c.is_ascii_uppercase() => u32::from(c.to_ascii_lowercase() as u8),
        HotkeyKey::Char(c) if c.is_ascii_digit() => u32::from(c as u8),
        HotkeyKey::Char(_) => return None,
        HotkeyKey::Backspace => 0xff08,
        HotkeyKey::Tab => 0xff09,
        HotkeyKey::Enter => 0xff0d,
        HotkeyKey::Escape => 0xff1b,
        HotkeyKey::Space => 0x0020,
        HotkeyKey::Home => 0xff50,
        HotkeyKey::Left => 0xff51,
        HotkeyKey::Up => 0xff52,
        HotkeyKey::Right => 0xff53,
        HotkeyKey::Down => 0xff54,
        HotkeyKey::PageUp => 0xff55,
        HotkeyKey::PageDown => 0xff56,
        HotkeyKey::End => 0xff57,
        HotkeyKey::Delete => 0xffff,
        HotkeyKey::F(n) if (1..=12).contains(&n) => 0xffbd + u32::from(n),
        HotkeyKey::F(_) => return None,
        HotkeyKey::MediaPlayPause => 0x1008_ff14,
        HotkeyKey::MediaStop => 0x1008_ff15,
        HotkeyKey::MediaPrevious => 0x1008_ff16,
        HotkeyKey::MediaNext => 0x1008_ff17,
    };
    Some((keysym, mods))
}

#[cfg_attr(not(any(target_os = "linux", test)), allow(dead_code))]
fn escape_gvariant_str(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '\'' => out.push_str("\\'"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c.is_control() => {}
            c => out.push(c),
        }
    }
    out
}

#[cfg_attr(not(any(target_os = "linux", test)), allow(dead_code))]
fn build_xdg_bind_shortcuts_gvariant(
    session_handle: &str,
    bindings: &[(String, ParsedHotkey)],
    handle_token: &str,
) -> String {
    let mut entries = Vec::with_capacity(bindings.len());
    for (action, parsed) in bindings {
        let id = escape_gvariant_str(action);
        let desc = escape_gvariant_str(action_description(action));
        let trigger = escape_gvariant_str(&parsed.to_xdg_trigger());
        entries.push(format!(
            "('{id}', {{'description': <'{desc}'>, 'preferred_trigger': <'{trigger}'>}})"
        ));
    }
    let session_escaped = escape_gvariant_str(session_handle);
    let token_escaped = escape_gvariant_str(handle_token);
    format!(
        "(objectpath '{session_escaped}', [{}], '', {{'handle_token': <'{token_escaped}'>}})",
        entries.join(", ")
    )
}

#[cfg_attr(not(any(target_os = "linux", test)), allow(dead_code))]
fn sanitize_dbus_sender_name(unique_name: &str) -> String {
    unique_name.trim_start_matches(':').replace('.', "_")
}

#[cfg(target_os = "windows")]
mod platform {
    use super::*;
    use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
    use windows_sys::Win32::System::Threading::GetCurrentThreadId;
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{RegisterHotKey, UnregisterHotKey};
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        GetMessageW, PeekMessageW, PostThreadMessageW, MSG, PM_NOREMOVE, WM_APP, WM_HOTKEY,
    };

    const WM_RELOAD_HOTKEYS: u32 = WM_APP + 0x41;

    static STARTED: AtomicBool = AtomicBool::new(false);
    static ACTIVE: AtomicBool = AtomicBool::new(false);
    static WORKER_TID: AtomicU32 = AtomicU32::new(0);

    pub(super) fn notify_bindings_changed() {
        let tid = WORKER_TID.load(Ordering::Acquire);
        if tid != 0 {
            // SAFETY: posting a private reload message to our own hotkey thread queue.
            unsafe {
                let _ = PostThreadMessageW(tid, WM_RELOAD_HOTKEYS, 0, 0);
            }
        } else if ACTIVE.load(Ordering::Acquire) {
            ensure_worker_started();
        }
    }

    fn register_active() -> Vec<(i32, String)> {
        let mut registered = Vec::new();
        for (idx, (action, parsed)) in active_parsed_bindings().into_iter().enumerate() {
            let Some((mods, vk)) = to_windows_vk_and_mods(&parsed) else {
                continue;
            };
            let id = (idx + 1) as i32;
            // SAFETY: `RegisterHotKey` with null HWND binds to this dedicated thread's queue.
            if unsafe { RegisterHotKey(std::ptr::null_mut(), id, mods, vk) } != 0 {
                registered.push((id, action));
            }
        }
        registered
    }

    fn unregister_all(registered: &[(i32, String)]) {
        for (id, _) in registered {
            // SAFETY: matching cleanup for IDs registered on this thread.
            unsafe {
                let _ = UnregisterHotKey(std::ptr::null_mut(), *id);
            }
        }
    }

    fn ensure_worker_started() {
        if STARTED.swap(true, Ordering::AcqRel) {
            return;
        }

        let spawned = std::thread::Builder::new()
            .name("fira-global-hotkeys".to_string())
            .spawn(move || {
                let mut msg: MSG = unsafe { std::mem::zeroed() };
                // Ensure the thread message queue exists before publishing WORKER_TID so
                // concurrent `PostThreadMessageW` reload calls are never dropped.
                unsafe {
                    let _ = PeekMessageW(&mut msg, std::ptr::null_mut(), 0, 0, PM_NOREMOVE);
                }
                // SAFETY: returns current Win32 thread ID.
                let tid = unsafe { GetCurrentThreadId() };
                WORKER_TID.store(tid, Ordering::Release);

                let mut registered = register_active();
                // SAFETY: blocking Win32 message loop for this thread's registered hotkeys.
                // `GetMessageW` returns > 0 for a message, 0 for WM_QUIT, and -1 on error.
                while unsafe { GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) } > 0 {
                    if msg.message == WM_RELOAD_HOTKEYS {
                        unregister_all(&registered);
                        registered = register_active();
                        continue;
                    }
                    if msg.message == WM_HOTKEY {
                        let id = msg.wParam as i32;
                        if let Some((_, action)) = registered.iter().find(|(rid, _)| *rid == id) {
                            enqueue_action(action.clone());
                        }
                    }
                }
                unregister_all(&registered);
                WORKER_TID.store(0, Ordering::Release);
                STARTED.store(false, Ordering::Release);
            });
        if spawned.is_err() {
            STARTED.store(false, Ordering::Release);
        }
    }

    pub(super) fn start() {
        ACTIVE.store(true, Ordering::Release);
        ensure_worker_started();
    }
}

#[cfg(target_os = "macos")]
mod platform {
    use super::*;
    use core::ffi::{c_int, c_void};
    use std::sync::atomic::{AtomicBool, Ordering};

    static STARTED: AtomicBool = AtomicBool::new(false);
    static HANDLER_INSTALLED: AtomicBool = AtomicBool::new(false);

    #[repr(C)]
    struct DispatchQueue {
        _private: [u8; 0],
    }

    extern "C" {
        static _dispatch_main_q: DispatchQueue;
        fn dispatch_async_f(
            queue: *const c_void,
            context: *mut c_void,
            work: unsafe extern "C" fn(*mut c_void),
        );
        fn pthread_main_np() -> c_int;
    }

    fn run_on_main_queue(work: unsafe extern "C" fn(*mut c_void)) {
        // SAFETY: standard macOS libSystem APIs dispatching Carbon work onto the main queue.
        unsafe {
            if pthread_main_np() != 0 {
                work(std::ptr::null_mut());
            } else {
                let main_q = std::ptr::addr_of!(_dispatch_main_q).cast::<c_void>();
                dispatch_async_f(main_q, std::ptr::null_mut(), work);
            }
        }
    }

    fn registered_state() -> &'static Mutex<(Vec<usize>, Vec<(u32, String)>)> {
        static STATE: OnceLock<Mutex<(Vec<usize>, Vec<(u32, String)>)>> = OnceLock::new();
        STATE.get_or_init(|| Mutex::new((Vec::new(), Vec::new())))
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct EventTypeSpec {
        event_class: u32,
        event_kind: u32,
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct EventHotKeyID {
        signature: u32,
        id: u32,
    }

    const K_EVENT_CLASS_KEYBOARD: u32 = u32::from_be_bytes(*b"keyb");
    const K_EVENT_HOT_KEY_PRESSED: u32 = 5;
    const K_EVENT_PARAM_DIRECT_OBJECT: u32 = u32::from_be_bytes(*b"----");
    const TYPE_EVENT_HOT_KEY_ID: u32 = u32::from_be_bytes(*b"hkid");
    const SIG_FIRA: u32 = u32::from_be_bytes(*b"FIRA");
    const EVENT_NOT_HANDLED_ERR: i32 = -9874;

    #[link(name = "Carbon", kind = "framework")]
    extern "C" {
        fn GetApplicationEventTarget() -> *mut c_void;
        fn InstallEventHandler(
            in_target: *mut c_void,
            in_handler: unsafe extern "C" fn(*mut c_void, *mut c_void, *mut c_void) -> i32,
            in_num_types: usize,
            in_list: *const EventTypeSpec,
            in_user_data: *mut c_void,
            out_ref: *mut *mut c_void,
        ) -> i32;
        fn GetEventParameter(
            in_event: *mut c_void,
            in_name: u32,
            in_desired_type: u32,
            out_actual_type: *mut u32,
            in_buffer_size: usize,
            out_actual_size: *mut usize,
            out_data: *mut c_void,
        ) -> i32;
        fn RegisterEventHotKey(
            in_hot_key_code: u32,
            in_hot_key_modifiers: u32,
            in_hot_key_id: EventHotKeyID,
            in_target: *mut c_void,
            in_options: u32,
            out_ref: *mut *mut c_void,
        ) -> i32;
        fn UnregisterEventHotKey(in_hot_key: *mut c_void) -> i32;
    }

    unsafe extern "C" fn handler(
        _next: *mut c_void,
        event: *mut c_void,
        _user_data: *mut c_void,
    ) -> i32 {
        let mut hk_id = EventHotKeyID {
            signature: 0,
            id: 0,
        };
        let status = unsafe {
            GetEventParameter(
                event,
                K_EVENT_PARAM_DIRECT_OBJECT,
                TYPE_EVENT_HOT_KEY_ID,
                std::ptr::null_mut(),
                std::mem::size_of::<EventHotKeyID>(),
                std::ptr::null_mut(),
                (&mut hk_id as *mut EventHotKeyID).cast::<c_void>(),
            )
        };
        if status == 0 && hk_id.signature == SIG_FIRA {
            let action = {
                let guard = registered_state().lock().unwrap_or_else(|e| e.into_inner());
                guard
                    .1
                    .iter()
                    .find(|(id, _)| *id == hk_id.id)
                    .map(|(_, act)| act.clone())
            };
            if let Some(act) = action {
                enqueue_action(act);
                return 0;
            }
        }
        EVENT_NOT_HANDLED_ERR
    }

    fn register_all_macos() {
        // SAFETY: Carbon hotkey APIs called with valid application event target on main queue.
        let target = unsafe { GetApplicationEventTarget() };
        if target.is_null() {
            return;
        }
        let mut guard = registered_state().lock().unwrap_or_else(|e| e.into_inner());
        for raw in guard.0.drain(..) {
            if raw != 0 {
                // SAFETY: handle previously returned by `RegisterEventHotKey`.
                unsafe {
                    let _ = UnregisterEventHotKey(raw as *mut c_void);
                }
            }
        }
        guard.1.clear();

        for (idx, (action, parsed)) in active_parsed_bindings().into_iter().enumerate() {
            let Some((keycode, mods)) = to_macos_keycode_and_mods(&parsed) else {
                continue;
            };
            let id = (idx + 1) as u32;
            let mut hk_ref: *mut c_void = std::ptr::null_mut();
            // SAFETY: valid Carbon hotkey registration parameters.
            let status = unsafe {
                RegisterEventHotKey(
                    keycode,
                    mods,
                    EventHotKeyID {
                        signature: SIG_FIRA,
                        id,
                    },
                    target,
                    0,
                    &mut hk_ref,
                )
            };
            if status == 0 && !hk_ref.is_null() {
                guard.0.push(hk_ref as usize);
                guard.1.push((id, action));
            }
        }
    }

    unsafe extern "C" fn init_and_register_on_main(_ctx: *mut c_void) {
        // SAFETY: executing on macOS main queue; installing a single Carbon hotkey handler.
        unsafe {
            let target = GetApplicationEventTarget();
            if target.is_null() {
                STARTED.store(false, Ordering::Release);
                return;
            }
            if !HANDLER_INSTALLED.swap(true, Ordering::AcqRel) {
                let spec = EventTypeSpec {
                    event_class: K_EVENT_CLASS_KEYBOARD,
                    event_kind: K_EVENT_HOT_KEY_PRESSED,
                };
                let mut handler_ref: *mut c_void = std::ptr::null_mut();
                if InstallEventHandler(
                    target,
                    handler,
                    1,
                    &spec,
                    std::ptr::null_mut(),
                    &mut handler_ref,
                ) != 0
                {
                    HANDLER_INSTALLED.store(false, Ordering::Release);
                    STARTED.store(false, Ordering::Release);
                    return;
                }
            }
        }
        register_all_macos();
    }

    unsafe extern "C" fn re_register_on_main(_ctx: *mut c_void) {
        if STARTED.load(Ordering::Acquire) {
            register_all_macos();
        }
    }

    pub(super) fn notify_bindings_changed() {
        if STARTED.load(Ordering::Acquire) {
            run_on_main_queue(re_register_on_main);
        }
    }

    pub(super) fn start() {
        if STARTED.swap(true, Ordering::AcqRel) {
            return;
        }
        run_on_main_queue(init_and_register_on_main);
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use super::*;
    use std::ffi::{c_char, c_int, c_long, c_uint, c_ulong, c_void, CStr, CString};
    use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
    use std::time::{Duration, Instant};

    const RTLD_LAZY: c_int = 1;

    static STARTED: AtomicBool = AtomicBool::new(false);
    static ACTIVE: AtomicBool = AtomicBool::new(false);
    static BINDINGS_GEN: AtomicU64 = AtomicU64::new(0);

    extern "C" {
        fn dlopen(filename: *const c_char, flag: c_int) -> *mut c_void;
        fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
    }

    pub(super) fn notify_bindings_changed() {
        BINDINGS_GEN.fetch_add(1, Ordering::Release);
        if ACTIVE.load(Ordering::Acquire) {
            ensure_worker_started();
        }
    }

    fn has_session_dbus() -> bool {
        if let Ok(addr) = std::env::var("DBUS_SESSION_BUS_ADDRESS") {
            let addr = addr.trim();
            if addr.is_empty() {
                return false;
            }
            if let Some(rest) = addr.strip_prefix("unix:path=") {
                let path = rest.split_once(',').map_or(rest, |(p, _)| p);
                return !path.is_empty() && std::os::unix::net::UnixStream::connect(path).is_ok();
            }
            return true;
        }
        if let Ok(runtime_dir) = std::env::var("XDG_RUNTIME_DIR") {
            let bus = std::path::Path::new(&runtime_dir).join("bus");
            return std::os::unix::net::UnixStream::connect(bus).is_ok();
        }
        false
    }

    fn ensure_worker_started() {
        if STARTED.swap(true, Ordering::AcqRel) {
            return;
        }

        let spawned = std::thread::Builder::new()
            .name("fira-linux-hotkeys".to_string())
            .spawn(move || {
                let is_wayland =
                    std::env::var_os("WAYLAND_DISPLAY").is_some_and(|v| !v.is_empty());

                if is_wayland {
                    if let Err(portal_err) = run_wayland_portal() {
                        tracing::debug!(
                            target: "fira_bridge::global_hotkeys",
                            "Wayland GlobalShortcuts portal unavailable ({portal_err}); falling back to X11"
                        );
                        if let Err(x11_err) = run_x11() {
                            tracing::debug!(
                                target: "fira_bridge::global_hotkeys",
                                "X11 global hotkeys unavailable: {x11_err}"
                            );
                        }
                    }
                } else if let Err(x11_err) = run_x11() {
                    tracing::debug!(
                        target: "fira_bridge::global_hotkeys",
                        "X11 global hotkeys unavailable: {x11_err}"
                    );
                }

                STARTED.store(false, Ordering::Release);
            });
        if spawned.is_err() {
            STARTED.store(false, Ordering::Release);
        }
    }

    pub(super) fn start() {
        ACTIVE.store(true, Ordering::Release);
        ensure_worker_started();
    }

    // ---- X11 backend via dlopen("libX11.so.6") ----

    type FnErrorHandler = unsafe extern "C" fn(*mut c_void, *mut c_void) -> c_int;

    static X11_GRAB_ERROR: AtomicBool = AtomicBool::new(false);
    static OUR_X11_DISPLAY: AtomicUsize = AtomicUsize::new(0);
    static PREV_X11_ERROR_HANDLER: AtomicUsize = AtomicUsize::new(0);

    unsafe extern "C" fn x11_grab_error_handler(display: *mut c_void, event: *mut c_void) -> c_int {
        let our_display = OUR_X11_DISPLAY.load(Ordering::Acquire);
        if our_display != 0 && (display as usize) == our_display {
            X11_GRAB_ERROR.store(true, Ordering::Release);
            return 0;
        }
        let prev_ptr = PREV_X11_ERROR_HANDLER.load(Ordering::Acquire);
        if prev_ptr != 0 {
            let prev: FnErrorHandler =
                unsafe { std::mem::transmute::<usize, FnErrorHandler>(prev_ptr) };
            return unsafe { prev(display, event) };
        }
        0
    }

    fn run_x11() -> Result<(), String> {
        const GRAB_MODE_ASYNC: c_int = 1;
        const KEY_PRESS: c_int = 2;
        const EXTRA_MODS: [c_uint; 4] = [0, 0x0002, 0x0010, 0x0012];

        type FnOpenDisplay = unsafe extern "C" fn(*const c_char) -> *mut c_void;
        type FnCloseDisplay = unsafe extern "C" fn(*mut c_void) -> c_int;
        type FnDefaultRootWindow = unsafe extern "C" fn(*mut c_void) -> c_ulong;
        type FnKeysymToKeycode = unsafe extern "C" fn(*mut c_void, c_ulong) -> u8;
        type FnGrabKey =
            unsafe extern "C" fn(*mut c_void, c_int, c_uint, c_ulong, c_int, c_int, c_int) -> c_int;
        type FnUngrabKey = unsafe extern "C" fn(*mut c_void, c_int, c_uint, c_ulong) -> c_int;
        type FnSync = unsafe extern "C" fn(*mut c_void, c_int) -> c_int;
        type FnPending = unsafe extern "C" fn(*mut c_void) -> c_int;
        type FnNextEvent = unsafe extern "C" fn(*mut c_void, *mut c_void) -> c_int;
        type FnSetErrorHandler =
            unsafe extern "C" fn(Option<FnErrorHandler>) -> Option<FnErrorHandler>;

        #[repr(C)]
        #[allow(dead_code)]
        struct XKeyEvent {
            kind: c_int,
            serial: c_ulong,
            send_event: c_int,
            display: *mut c_void,
            window: c_ulong,
            root: c_ulong,
            subwindow: c_ulong,
            time: c_ulong,
            x: c_int,
            y: c_int,
            x_root: c_int,
            y_root: c_int,
            state: c_uint,
            keycode: c_uint,
            same_screen: c_int,
            _pad: [c_long; 16],
        }

        let lib_name = CString::new("libX11.so.6").map_err(|_| "invalid lib name")?;
        let handle = unsafe { dlopen(lib_name.as_ptr(), RTLD_LAZY) };
        if handle.is_null() {
            return Err("libX11.so.6 not available".to_string());
        }

        macro_rules! sym {
            ($name:expr, $ty:ty) => {{
                let c = CString::new($name).map_err(|_| format!("invalid symbol {}", $name))?;
                let p = unsafe { dlsym(handle, c.as_ptr()) };
                if p.is_null() {
                    return Err(format!("missing X11 symbol {}", $name));
                }
                unsafe { std::mem::transmute::<*mut c_void, $ty>(p) }
            }};
        }

        let open_display = sym!("XOpenDisplay", FnOpenDisplay);
        let close_display = sym!("XCloseDisplay", FnCloseDisplay);
        let default_root = sym!("XDefaultRootWindow", FnDefaultRootWindow);
        let keysym_to_keycode = sym!("XKeysymToKeycode", FnKeysymToKeycode);
        let grab_key = sym!("XGrabKey", FnGrabKey);
        let ungrab_key = sym!("XUngrabKey", FnUngrabKey);
        let sync = sym!("XSync", FnSync);
        let pending = sym!("XPending", FnPending);
        let next_event = sym!("XNextEvent", FnNextEvent);
        let set_error_handler = sym!("XSetErrorHandler", FnSetErrorHandler);

        let display = unsafe { open_display(std::ptr::null()) };
        if display.is_null() {
            return Err("XOpenDisplay returned null".to_string());
        }
        OUR_X11_DISPLAY.store(display as usize, Ordering::Release);
        let our_handler_ptr = x11_grab_error_handler as *const () as usize;
        if let Some(prev_fn) = unsafe { set_error_handler(Some(x11_grab_error_handler)) } {
            let prev_ptr = prev_fn as *const () as usize;
            if prev_ptr != 0 && prev_ptr != our_handler_ptr {
                PREV_X11_ERROR_HANDLER.store(prev_ptr, Ordering::Release);
            }
        }
        let root = unsafe { default_root(display) };

        let grab_all = |bound: &mut Vec<(c_uint, c_uint, Vec<c_uint>, String)>| {
            bound.clear();
            for (action, parsed) in active_parsed_bindings() {
                let Some((keysym, mods)) = to_x11_keysym_and_mods(&parsed) else {
                    continue;
                };
                let code = unsafe { keysym_to_keycode(display, c_ulong::from(keysym)) };
                if code == 0 {
                    continue;
                }
                let mut grabbed_mods = Vec::with_capacity(EXTRA_MODS.len());
                for extra in EXTRA_MODS {
                    let combo = mods | extra;
                    X11_GRAB_ERROR.store(false, Ordering::Release);
                    unsafe {
                        grab_key(
                            display,
                            c_int::from(code),
                            combo,
                            root,
                            0,
                            GRAB_MODE_ASYNC,
                            GRAB_MODE_ASYNC,
                        );
                        sync(display, 0);
                    }
                    if !X11_GRAB_ERROR.load(Ordering::Acquire) {
                        grabbed_mods.push(combo);
                    }
                }
                if !grabbed_mods.is_empty() {
                    bound.push((c_uint::from(code), mods, grabbed_mods, action));
                } else {
                    tracing::warn!(
                        target: "fira_bridge::global_hotkeys",
                        action = %action,
                        "X11 hotkey already grabbed by WM/another app; skipping conflicting binding"
                    );
                }
            }
        };

        let ungrab_all = |bound: &[(c_uint, c_uint, Vec<c_uint>, String)]| {
            for (code, _, grabbed_mods, _) in bound {
                for combo in grabbed_mods {
                    unsafe {
                        ungrab_key(display, *code as c_int, *combo, root);
                    }
                }
            }
            unsafe { sync(display, 0) };
        };

        let mut bound: Vec<(c_uint, c_uint, Vec<c_uint>, String)> = Vec::new();
        let mut current_gen = BINDINGS_GEN.load(Ordering::Acquire);
        grab_all(&mut bound);

        const RELEVANT_MODS: c_uint = 0x0001 | 0x0004 | 0x0008 | 0x0040;
        let mut ev: XKeyEvent = unsafe { std::mem::zeroed() };
        loop {
            let generation = BINDINGS_GEN.load(Ordering::Acquire);
            if generation != current_gen {
                current_gen = generation;
                ungrab_all(&bound);
                grab_all(&mut bound);
            }

            while unsafe { pending(display) } > 0 {
                unsafe { next_event(display, (&mut ev as *mut XKeyEvent).cast::<c_void>()) };
                if ev.kind == KEY_PRESS {
                    let clean_state = ev.state & RELEVANT_MODS;
                    let matched = bound
                        .iter()
                        .find(|(c, m, _, _)| *c == ev.keycode && clean_state == *m);
                    if let Some((_, _, _, action)) = matched {
                        enqueue_action(action.clone());
                    }
                }
            }
            if !ACTIVE.load(Ordering::Acquire) {
                break;
            }
            std::thread::sleep(Duration::from_millis(35));
        }

        ungrab_all(&bound);
        OUR_X11_DISPLAY.store(0, Ordering::Release);
        unsafe { close_display(display) };
        Ok(())
    }

    // ---- Wayland org.freedesktop.portal.GlobalShortcuts via dlopen("libgio-2.0.so.0") ----

    type FnBusGetSync = unsafe extern "C" fn(c_int, *mut c_void, *mut *mut c_void) -> *mut c_void;
    type FnDbusGetUniqueName = unsafe extern "C" fn(*mut c_void) -> *const c_char;
    type FnDbusCallSync = unsafe extern "C" fn(
        *mut c_void,
        *const c_char,
        *const c_char,
        *const c_char,
        *const c_char,
        *mut c_void,
        *const c_void,
        c_int,
        c_int,
        *mut c_void,
        *mut *mut c_void,
    ) -> *mut c_void;
    type GDBusSignalCallback = unsafe extern "C" fn(
        *mut c_void,
        *const c_char,
        *const c_char,
        *const c_char,
        *const c_char,
        *mut c_void,
        *mut c_void,
    );
    type FnDbusSignalSubscribe = unsafe extern "C" fn(
        *mut c_void,
        *const c_char,
        *const c_char,
        *const c_char,
        *const c_char,
        *const c_char,
        c_int,
        GDBusSignalCallback,
        *mut c_void,
        *mut c_void,
    ) -> c_uint;
    type FnDbusSignalUnsubscribe = unsafe extern "C" fn(*mut c_void, c_uint);
    type FnVariantTypeNew = unsafe extern "C" fn(*const c_char) -> *mut c_void;
    type FnVariantTypeFree = unsafe extern "C" fn(*mut c_void);
    type FnVariantParse = unsafe extern "C" fn(
        *const c_void,
        *const c_char,
        *const c_char,
        *mut *const c_char,
        *mut *mut c_void,
    ) -> *mut c_void;
    type FnVariantUnref = unsafe extern "C" fn(*mut c_void);
    type FnVariantNChildren = unsafe extern "C" fn(*mut c_void) -> usize;
    type FnVariantGetChildValue = unsafe extern "C" fn(*mut c_void, usize) -> *mut c_void;
    type FnVariantGetUint32 = unsafe extern "C" fn(*mut c_void) -> u32;
    type FnVariantGetString = unsafe extern "C" fn(*mut c_void, *mut usize) -> *const c_char;
    type FnVariantLookupValue =
        unsafe extern "C" fn(*mut c_void, *const c_char, *const c_void) -> *mut c_void;
    type FnMainContextNew = unsafe extern "C" fn() -> *mut c_void;
    type FnMainContextUnref = unsafe extern "C" fn(*mut c_void);
    type FnMainContextPush = unsafe extern "C" fn(*mut c_void);
    type FnMainContextPop = unsafe extern "C" fn(*mut c_void);
    type FnMainContextIteration = unsafe extern "C" fn(*mut c_void, c_int) -> c_int;
    type FnErrorFree = unsafe extern "C" fn(*mut c_void);
    type FnObjectUnref = unsafe extern "C" fn(*mut c_void);

    struct GioApi {
        bus_get_sync: FnBusGetSync,
        get_unique_name: FnDbusGetUniqueName,
        call_sync: FnDbusCallSync,
        signal_subscribe: FnDbusSignalSubscribe,
        signal_unsubscribe: FnDbusSignalUnsubscribe,
        variant_type_new: FnVariantTypeNew,
        variant_type_free: FnVariantTypeFree,
        variant_parse: FnVariantParse,
        variant_unref: FnVariantUnref,
        variant_n_children: FnVariantNChildren,
        variant_get_child_value: FnVariantGetChildValue,
        variant_get_uint32: FnVariantGetUint32,
        variant_get_string: FnVariantGetString,
        variant_lookup_value: FnVariantLookupValue,
        main_context_new: FnMainContextNew,
        main_context_unref: FnMainContextUnref,
        main_context_push: FnMainContextPush,
        main_context_pop: FnMainContextPop,
        main_context_iteration: FnMainContextIteration,
        error_free: FnErrorFree,
        object_unref: FnObjectUnref,
    }

    unsafe fn load_sym_fallback<T>(
        primary: *mut c_void,
        fallback: *mut c_void,
        name: &str,
    ) -> Result<T, String> {
        let c = CString::new(name).map_err(|_| format!("invalid symbol {name}"))?;
        let mut ptr = dlsym(primary, c.as_ptr());
        if ptr.is_null() && !fallback.is_null() {
            ptr = dlsym(fallback, c.as_ptr());
        }
        if ptr.is_null() {
            return Err(format!("missing GIO/GLib symbol {name}"));
        }
        Ok(std::mem::transmute_copy(&ptr))
    }

    fn load_gio() -> Result<GioApi, String> {
        let gio_name = CString::new("libgio-2.0.so.0").map_err(|_| "invalid gio lib name")?;
        let gio = unsafe { dlopen(gio_name.as_ptr(), RTLD_LAZY) };
        if gio.is_null() {
            return Err("libgio-2.0.so.0 not available".to_string());
        }
        let glib_name = CString::new("libglib-2.0.so.0").map_err(|_| "invalid glib lib name")?;
        let glib = unsafe { dlopen(glib_name.as_ptr(), RTLD_LAZY) };
        let gobj_name =
            CString::new("libgobject-2.0.so.0").map_err(|_| "invalid gobject lib name")?;
        let gobj = unsafe { dlopen(gobj_name.as_ptr(), RTLD_LAZY) };

        unsafe {
            Ok(GioApi {
                bus_get_sync: load_sym_fallback(gio, std::ptr::null_mut(), "g_bus_get_sync")?,
                get_unique_name: load_sym_fallback(
                    gio,
                    std::ptr::null_mut(),
                    "g_dbus_connection_get_unique_name",
                )?,
                call_sync: load_sym_fallback(
                    gio,
                    std::ptr::null_mut(),
                    "g_dbus_connection_call_sync",
                )?,
                signal_subscribe: load_sym_fallback(
                    gio,
                    std::ptr::null_mut(),
                    "g_dbus_connection_signal_subscribe",
                )?,
                signal_unsubscribe: load_sym_fallback(
                    gio,
                    std::ptr::null_mut(),
                    "g_dbus_connection_signal_unsubscribe",
                )?,
                variant_type_new: load_sym_fallback(glib, gio, "g_variant_type_new")?,
                variant_type_free: load_sym_fallback(glib, gio, "g_variant_type_free")?,
                variant_parse: load_sym_fallback(glib, gio, "g_variant_parse")?,
                variant_unref: load_sym_fallback(glib, gio, "g_variant_unref")?,
                variant_n_children: load_sym_fallback(glib, gio, "g_variant_n_children")?,
                variant_get_child_value: load_sym_fallback(glib, gio, "g_variant_get_child_value")?,
                variant_get_uint32: load_sym_fallback(glib, gio, "g_variant_get_uint32")?,
                variant_get_string: load_sym_fallback(glib, gio, "g_variant_get_string")?,
                variant_lookup_value: load_sym_fallback(glib, gio, "g_variant_lookup_value")?,
                main_context_new: load_sym_fallback(glib, gio, "g_main_context_new")?,
                main_context_unref: load_sym_fallback(glib, gio, "g_main_context_unref")?,
                main_context_push: load_sym_fallback(
                    glib,
                    gio,
                    "g_main_context_push_thread_default",
                )?,
                main_context_pop: load_sym_fallback(
                    glib,
                    gio,
                    "g_main_context_pop_thread_default",
                )?,
                main_context_iteration: load_sym_fallback(glib, gio, "g_main_context_iteration")?,
                error_free: load_sym_fallback(glib, gio, "g_error_free")?,
                object_unref: load_sym_fallback(gobj, gio, "g_object_unref")?,
            })
        }
    }

    struct CreateSessionResponse {
        api: *const GioApi,
        done: AtomicBool,
        code: u32,
        session_handle: Option<String>,
    }

    unsafe extern "C" fn on_create_session_response(
        _conn: *mut c_void,
        _sender: *const c_char,
        _object_path: *const c_char,
        _interface_name: *const c_char,
        _signal_name: *const c_char,
        parameters: *mut c_void,
        user_data: *mut c_void,
    ) {
        if parameters.is_null() || user_data.is_null() {
            return;
        }
        let state = unsafe { &mut *user_data.cast::<CreateSessionResponse>() };
        let api = unsafe { &*state.api };
        let count = unsafe { (api.variant_n_children)(parameters) };
        if count >= 2 {
            let code_v = unsafe { (api.variant_get_child_value)(parameters, 0) };
            let results_v = unsafe { (api.variant_get_child_value)(parameters, 1) };
            if !code_v.is_null() {
                state.code = unsafe { (api.variant_get_uint32)(code_v) };
                unsafe { (api.variant_unref)(code_v) };
            }
            if !results_v.is_null() {
                if let Ok(key) = CString::new("session_handle") {
                    let handle_v = unsafe {
                        (api.variant_lookup_value)(results_v, key.as_ptr(), std::ptr::null())
                    };
                    if !handle_v.is_null() {
                        let ptr =
                            unsafe { (api.variant_get_string)(handle_v, std::ptr::null_mut()) };
                        if !ptr.is_null() {
                            if let Ok(s) = unsafe { CStr::from_ptr(ptr) }.to_str() {
                                if !s.is_empty() {
                                    state.session_handle = Some(s.to_string());
                                }
                            }
                        }
                        unsafe { (api.variant_unref)(handle_v) };
                    }
                }
                unsafe { (api.variant_unref)(results_v) };
            }
        }
        state.done.store(true, Ordering::Release);
    }

    struct ActivatedCallbackState {
        api: *const GioApi,
        session_handle: String,
    }

    struct SignalSubGuard<'a> {
        api: &'a GioApi,
        conn: *mut c_void,
        sub_id: c_uint,
    }

    impl Drop for SignalSubGuard<'_> {
        fn drop(&mut self) {
            if self.sub_id != 0 {
                unsafe { (self.api.signal_unsubscribe)(self.conn, self.sub_id) };
            }
        }
    }

    unsafe extern "C" fn on_shortcut_activated(
        _conn: *mut c_void,
        _sender: *const c_char,
        _object_path: *const c_char,
        _interface_name: *const c_char,
        _signal_name: *const c_char,
        parameters: *mut c_void,
        user_data: *mut c_void,
    ) {
        if parameters.is_null() || user_data.is_null() {
            return;
        }
        let state = unsafe { &mut *user_data.cast::<ActivatedCallbackState>() };
        let api = unsafe { &*state.api };
        let count = unsafe { (api.variant_n_children)(parameters) };
        if count < 2 {
            return;
        }
        let sess_v = unsafe { (api.variant_get_child_value)(parameters, 0) };
        let id_v = unsafe { (api.variant_get_child_value)(parameters, 1) };
        let mut session_ok = false;
        if !sess_v.is_null() {
            let ptr = unsafe { (api.variant_get_string)(sess_v, std::ptr::null_mut()) };
            if !ptr.is_null() {
                if let Ok(s) = unsafe { CStr::from_ptr(ptr) }.to_str() {
                    session_ok = s == state.session_handle;
                }
            }
            unsafe { (api.variant_unref)(sess_v) };
        }
        if !id_v.is_null() {
            if session_ok {
                let ptr = unsafe { (api.variant_get_string)(id_v, std::ptr::null_mut()) };
                if !ptr.is_null() {
                    if let Ok(action) = unsafe { CStr::from_ptr(ptr) }.to_str() {
                        if !action.is_empty() {
                            enqueue_action(action.to_string());
                        }
                    }
                }
            }
            unsafe { (api.variant_unref)(id_v) };
        }
    }

    fn parse_gvariant(api: &GioApi, sig: &str, text: &str) -> Result<*mut c_void, String> {
        let c_sig = CString::new(sig).map_err(|_| "invalid gvariant signature")?;
        let c_text = CString::new(text).map_err(|_| "invalid gvariant text")?;
        let vtype = unsafe { (api.variant_type_new)(c_sig.as_ptr()) };
        if vtype.is_null() {
            return Err("g_variant_type_new failed".to_string());
        }
        let mut err: *mut c_void = std::ptr::null_mut();
        let val = unsafe {
            (api.variant_parse)(
                vtype,
                c_text.as_ptr(),
                std::ptr::null(),
                std::ptr::null_mut(),
                &mut err,
            )
        };
        unsafe { (api.variant_type_free)(vtype) };
        if !err.is_null() {
            unsafe { (api.error_free)(err) };
        }
        if val.is_null() {
            return Err("g_variant_parse returned null".to_string());
        }
        Ok(val)
    }

    fn bind_portal_shortcuts(
        api: &GioApi,
        conn: *mut c_void,
        session_handle: &str,
        token: &str,
    ) -> Result<(), String> {
        let bus = CString::new("org.freedesktop.portal.Desktop").map_err(|_| "bus")?;
        let path = CString::new("/org/freedesktop/portal/desktop").map_err(|_| "path")?;
        let iface = CString::new("org.freedesktop.portal.GlobalShortcuts").map_err(|_| "iface")?;
        let method = CString::new("BindShortcuts").map_err(|_| "method")?;

        let bindings = active_parsed_bindings();
        let text = build_xdg_bind_shortcuts_gvariant(session_handle, &bindings, token);
        let params = parse_gvariant(api, "(oa(sa{sv})sa{sv})", &text)?;

        let mut err: *mut c_void = std::ptr::null_mut();
        let reply = unsafe {
            (api.call_sync)(
                conn,
                bus.as_ptr(),
                path.as_ptr(),
                iface.as_ptr(),
                method.as_ptr(),
                params,
                std::ptr::null(),
                0,
                5000,
                std::ptr::null_mut(),
                &mut err,
            )
        };
        unsafe { (api.variant_unref)(params) };
        if !err.is_null() {
            unsafe { (api.error_free)(err) };
        }
        if reply.is_null() {
            return Err("GlobalShortcuts.BindShortcuts call failed".to_string());
        }
        unsafe { (api.variant_unref)(reply) };
        Ok(())
    }

    fn run_wayland_portal() -> Result<(), String> {
        const G_BUS_TYPE_SESSION: c_int = 2;

        if !has_session_dbus() {
            return Err("D-Bus session bus unavailable".to_string());
        }
        let api = load_gio()?;

        let mut err: *mut c_void = std::ptr::null_mut();
        let conn =
            unsafe { (api.bus_get_sync)(G_BUS_TYPE_SESSION, std::ptr::null_mut(), &mut err) };
        if !err.is_null() {
            unsafe { (api.error_free)(err) };
        }
        if conn.is_null() {
            return Err("g_bus_get_sync(SESSION) failed".to_string());
        }

        let unique_ptr = unsafe { (api.get_unique_name)(conn) };
        let sender_seg = if unique_ptr.is_null() {
            unsafe { (api.object_unref)(conn) };
            return Err("could not obtain D-Bus unique name".to_string());
        } else {
            let raw = unsafe { CStr::from_ptr(unique_ptr) }.to_string_lossy();
            sanitize_dbus_sender_name(&raw)
        };

        let ctx = unsafe { (api.main_context_new)() };
        if ctx.is_null() {
            unsafe { (api.object_unref)(conn) };
            return Err("g_main_context_new failed".to_string());
        }
        unsafe { (api.main_context_push)(ctx) };

        let result = (|| -> Result<(), String> {
            let pid = std::process::id();
            let req_token = format!("fira_create_{pid}");
            let session_token = format!("fira_shortcuts_{pid}");
            let expected_req_path =
                format!("/org/freedesktop/portal/desktop/request/{sender_seg}/{req_token}");
            let expected_session_path =
                format!("/org/freedesktop/portal/desktop/session/{sender_seg}/{session_token}");

            let bus_c = CString::new("org.freedesktop.portal.Desktop").map_err(|_| "bus")?;
            let path_c = CString::new("/org/freedesktop/portal/desktop").map_err(|_| "path")?;
            let iface_c =
                CString::new("org.freedesktop.portal.GlobalShortcuts").map_err(|_| "iface")?;
            let req_iface_c =
                CString::new("org.freedesktop.portal.Request").map_err(|_| "req iface")?;
            let resp_member_c = CString::new("Response").map_err(|_| "resp member")?;
            let req_path_c = CString::new(expected_req_path.as_str()).map_err(|_| "req path")?;
            let create_method_c = CString::new("CreateSession").map_err(|_| "create method")?;

            let create_params_text = format!(
                "({{'handle_token': <'{req_token}'>, 'session_handle_token': <'{session_token}'>}},)"
            );
            let create_params = parse_gvariant(&api, "(a{sv})", &create_params_text)?;

            let mut resp_state = Box::new(CreateSessionResponse {
                api: &api,
                done: AtomicBool::new(false),
                code: u32::MAX,
                session_handle: None,
            });
            let resp_sub = unsafe {
                (api.signal_subscribe)(
                    conn,
                    bus_c.as_ptr(),
                    req_iface_c.as_ptr(),
                    resp_member_c.as_ptr(),
                    req_path_c.as_ptr(),
                    std::ptr::null(),
                    0,
                    on_create_session_response,
                    (&mut *resp_state as *mut CreateSessionResponse).cast::<c_void>(),
                    std::ptr::null_mut(),
                )
            };
            let resp_guard = SignalSubGuard {
                api: &api,
                conn,
                sub_id: resp_sub,
            };

            let mut call_err: *mut c_void = std::ptr::null_mut();
            let create_reply = unsafe {
                (api.call_sync)(
                    conn,
                    bus_c.as_ptr(),
                    path_c.as_ptr(),
                    iface_c.as_ptr(),
                    create_method_c.as_ptr(),
                    create_params,
                    std::ptr::null(),
                    0,
                    5000,
                    std::ptr::null_mut(),
                    &mut call_err,
                )
            };
            unsafe { (api.variant_unref)(create_params) };
            if !call_err.is_null() {
                unsafe { (api.error_free)(call_err) };
            }
            if create_reply.is_null() {
                return Err("GlobalShortcuts.CreateSession unsupported".to_string());
            }
            unsafe { (api.variant_unref)(create_reply) };

            let deadline = Instant::now() + Duration::from_secs(3);
            while !resp_state.done.load(Ordering::Acquire) && Instant::now() < deadline {
                while unsafe { (api.main_context_iteration)(ctx, 0) } != 0 {}
                if !resp_state.done.load(Ordering::Acquire) {
                    std::thread::sleep(Duration::from_millis(15));
                }
            }
            drop(resp_guard);

            let done = resp_state.done.load(Ordering::Acquire);
            if !done || resp_state.code != 0 {
                return Err(format!(
                    "GlobalShortcuts CreateSession rejected or timed out (done={}, code={})",
                    done, resp_state.code
                ));
            }

            let session_handle = resp_state
                .session_handle
                .take()
                .unwrap_or(expected_session_path);

            let activated_c = CString::new("Activated").map_err(|_| "activated")?;
            let mut act_state = Box::new(ActivatedCallbackState {
                api: &api,
                session_handle: session_handle.clone(),
            });
            let act_sub = unsafe {
                (api.signal_subscribe)(
                    conn,
                    bus_c.as_ptr(),
                    iface_c.as_ptr(),
                    activated_c.as_ptr(),
                    path_c.as_ptr(),
                    std::ptr::null(),
                    0,
                    on_shortcut_activated,
                    (&mut *act_state as *mut ActivatedCallbackState).cast::<c_void>(),
                    std::ptr::null_mut(),
                )
            };
            let _act_guard = SignalSubGuard {
                api: &api,
                conn,
                sub_id: act_sub,
            };

            let mut bind_seq = 1u64;
            let mut current_gen = BINDINGS_GEN.load(Ordering::Acquire);
            bind_portal_shortcuts(
                &api,
                conn,
                &session_handle,
                &format!("fira_bind_{pid}_{bind_seq}"),
            )?;

            while ACTIVE.load(Ordering::Acquire) {
                let generation = BINDINGS_GEN.load(Ordering::Acquire);
                if generation != current_gen {
                    current_gen = generation;
                    bind_seq = bind_seq.saturating_add(1);
                    let _ = bind_portal_shortcuts(
                        &api,
                        conn,
                        &session_handle,
                        &format!("fira_bind_{pid}_{bind_seq}"),
                    );
                }
                while unsafe { (api.main_context_iteration)(ctx, 0) } != 0 {}
                std::thread::sleep(Duration::from_millis(30));
            }
            Ok(())
        })();

        unsafe {
            (api.main_context_pop)(ctx);
            (api.main_context_unref)(ctx);
            (api.object_unref)(conn);
        }
        result
    }
}

#[cfg(not(any(target_os = "windows", target_os = "macos", target_os = "linux")))]
mod platform {
    pub(super) fn notify_bindings_changed() {}
    pub(super) fn start() {}
}

#[cfg(test)]
pub(crate) static TEST_HOTKEYS_LOCK: Mutex<()> = Mutex::new(());

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    #[test]
    fn parses_cross_platform_hotkey_specs() {
        let win = parse_hotkey_spec("Ctrl+Alt+P").unwrap();
        assert!(
            win.modifiers.ctrl && win.modifiers.alt && !win.modifiers.shift && !win.modifiers.meta
        );
        assert_eq!(win.key, HotkeyKey::Char('P'));
        assert_eq!(win.to_xdg_trigger(), "<Control><Alt>p");

        let mac = parse_hotkey_spec("Cmd+Option+Right").unwrap();
        assert!(mac.modifiers.meta && mac.modifiers.alt && !mac.modifiers.ctrl);
        assert_eq!(mac.key, HotkeyKey::Right);
        assert_eq!(mac.to_xdg_trigger(), "<Alt><Super>Right");

        let func = parse_hotkey_spec("F9").unwrap();
        assert!(func.modifiers.is_empty());
        assert_eq!(func.key, HotkeyKey::F(9));
        assert_eq!(func.to_xdg_trigger(), "F9");

        let media = parse_hotkey_spec("MediaPlayPause").unwrap();
        assert_eq!(media.key, HotkeyKey::MediaPlayPause);
        assert_eq!(media.to_xdg_trigger(), "XF86AudioPlay");
    }

    #[test]
    fn rejects_invalid_or_unmodified_letter_specs() {
        assert!(parse_hotkey_spec("").is_err());
        assert!(parse_hotkey_spec("P").is_err());
        assert!(parse_hotkey_spec("Ctrl+Alt").is_err());
        assert!(parse_hotkey_spec("Ctrl+P+Q").is_err());
        assert!(parse_hotkey_spec("Ctrl+UnknownKey").is_err());
        assert!(parse_hotkey_spec("Ctrl++P").is_err());
    }

    #[test]
    fn default_video_bindings_parse_for_all_desktop_platforms() {
        for macos in [false, true] {
            let defaults = default_bindings_for(macos);
            assert_eq!(defaults.len(), 6);
            let names: Vec<&str> = defaults.iter().map(|(a, _)| a.as_str()).collect();
            assert_eq!(
                names,
                vec![
                    "play_pause",
                    "seek_forward",
                    "seek_backward",
                    "next_episode",
                    "toggle_mute",
                    "toggle_window",
                ]
            );
            for (action, spec) in &defaults {
                let parsed = parse_hotkey_spec(spec).unwrap();
                assert!(!action.is_empty());
                assert!(to_windows_vk_and_mods(&parsed).is_some());
                assert!(to_macos_keycode_and_mods(&parsed).is_some());
                assert!(to_x11_keysym_and_mods(&parsed).is_some());
            }
        }
    }

    #[test]
    fn custom_bindings_validate_and_reject_conflicts_and_duplicates() {
        let _guard = TEST_HOTKEYS_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let valid = vec![
            ("play_pause".to_string(), "Ctrl+Shift+Space".to_string()),
            ("next_episode".to_string(), "Ctrl+Shift+Right".to_string()),
        ];
        assert!(parse_binding_list(&valid).is_ok());

        let hotkey_conflict = vec![
            ("play_pause".to_string(), "Ctrl+Alt+P".to_string()),
            (
                "next_episode".to_string(),
                "control + option + p".to_string(),
            ),
        ];
        assert!(parse_binding_list(&hotkey_conflict).is_err());

        let action_dup = vec![
            ("play_pause".to_string(), "Ctrl+Alt+P".to_string()),
            ("play_pause".to_string(), "Ctrl+Alt+Q".to_string()),
        ];
        assert!(parse_binding_list(&action_dup).is_err());

        set_bindings(&valid).unwrap();
        assert_eq!(current_bindings(), valid);
        // Invalid update leaves existing bindings intact.
        assert!(set_bindings(&hotkey_conflict).is_err());
        assert_eq!(current_bindings(), valid);
        reset_bindings();
        assert_eq!(current_bindings(), default_bindings());
    }

    #[test]
    fn action_queue_is_bounded_and_drains_fifo() {
        let _guard = TEST_HOTKEYS_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let _ = drain_pending_actions();
        for i in 0..(MAX_PENDING_ACTIONS + 5) {
            enqueue_action(format!("action_{i}"));
        }
        let drained = drain_pending_actions();
        assert_eq!(drained.len(), MAX_PENDING_ACTIONS);
        assert_eq!(drained.first().map(String::as_str), Some("action_5"));
        let expected_last = format!("action_{}", MAX_PENDING_ACTIONS + 4);
        assert_eq!(
            drained.last().map(String::as_str),
            Some(expected_last.as_str())
        );
        assert!(drain_pending_actions().is_empty());
    }

    #[test]
    fn builds_valid_xdg_portal_gvariant_and_sanitizes_sender() {
        assert_eq!(sanitize_dbus_sender_name(":1.42"), "1_42");
        let parsed = parse_hotkey_spec("Ctrl+Alt+P").unwrap();
        let gvariant = build_xdg_bind_shortcuts_gvariant(
            "/org/freedesktop/portal/desktop/session/1_42/fira",
            &[("play_pause".to_string(), parsed)],
            "fira_bind_1",
        );
        assert!(
            gvariant.starts_with("(objectpath '/org/freedesktop/portal/desktop/session/1_42/fira'")
        );
        assert!(gvariant.contains("('play_pause', {'description': <'Play / Pause'>, 'preferred_trigger': <'<Control><Alt>p'>})"));
        assert!(gvariant.ends_with("{'handle_token': <'fira_bind_1'>})"));
    }
}
