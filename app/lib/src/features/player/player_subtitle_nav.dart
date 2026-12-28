// Subtitle power controls for Fira Player (clean-room MPL-2.0):
// - Prev / Repeat / Next subtitle line navigation (`sub-seek -1|0|1` on libmpv,
//   `seekToRelativeSubtitleCue` MethodChannel + SRT/VTT fallback on Android Media3)
// - Subtitle character encoding override (`sub-codepage` + live `sub-reload`)
// - Compact reusable `SubtitleLineNavBar` & `SubtitleEncodingSelectorRow` widgets
//
// All colors strictly sourced from `tokens.dart` (zero raw hex literals).

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import 'player_cinema_drawers.dart';
import 'player_dual_subtitle_helper.dart';
import 'player_unified_drawer_copy.dart';

/// Persisted setting key for user-selected subtitle character encoding override.
const String kSubtitleEncodingSettingKey = 'player.subtitle.encoding';

/// Invoker signature for Android Media3 relative subtitle cue seeking.
///
/// Returns `true` when Media3 handled the seek, or `false` when no relative cue
/// was available / the channel call was unhandled.
typedef Media3SubtitleCueSeekInvoker = Future<bool> Function(int delta);

/// Supported subtitle character encodings mapped to exact libmpv `sub-codepage` values.
enum FiraSubtitleEncoding {
  auto(
    mpvCodepage: 'auto',
    shortLabel: 'Auto',
    displayLabel: 'Auto-Detect',
  ),
  utf8(
    mpvCodepage: 'utf8',
    shortLabel: 'UTF-8',
    displayLabel: 'UTF-8',
  ),
  gb18030(
    mpvCodepage: 'gb18030',
    shortLabel: 'GB18030',
    displayLabel: 'GB18030 (Simplified Chinese)',
  ),
  big5(
    mpvCodepage: 'big5',
    shortLabel: 'Big5',
    displayLabel: 'Big5 (Traditional Chinese)',
  ),
  shiftJis(
    mpvCodepage: 'cp932',
    shortLabel: 'Shift-JIS',
    displayLabel: 'Shift-JIS (Japanese)',
  ),
  eucKr(
    mpvCodepage: 'cp949',
    shortLabel: 'EUC-KR',
    displayLabel: 'EUC-KR (Korean)',
  ),
  windows1252(
    mpvCodepage: 'cp1252',
    shortLabel: 'Win-1252',
    displayLabel: 'Windows-1252 (Western)',
  ),
  windows1251(
    mpvCodepage: 'cp1251',
    shortLabel: 'Win-1251',
    displayLabel: 'Windows-1251 (Cyrillic)',
  );

  const FiraSubtitleEncoding({
    required this.mpvCodepage,
    required this.shortLabel,
    required this.displayLabel,
  });

  /// Exact libmpv `sub-codepage` value (`auto`, `utf8`, `gb18030`, `big5`,
  /// `cp932`, `cp949`, `cp1252`, `cp1251`).
  final String mpvCodepage;

  /// Concise label suitable for chips and status pills.
  final String shortLabel;

  /// Human-readable English display label.
  final String displayLabel;

  /// Returns a localized short label suitable for chips and compact selectors.
  String localizedShortLabel(Locale locale) {
    if (this != FiraSubtitleEncoding.auto) return shortLabel;
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => '自動',
      'zh' => '自动',
      'ja' => '自動',
      _ => shortLabel,
    };
  }

  /// Returns a localized descriptive label for menus and tooltips.
  String localizedDisplayLabel(Locale locale) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (this) {
      FiraSubtitleEncoding.auto => switch (locale.languageCode) {
        'zh' when isHant => '自動偵測',
        'zh' => '自动检测',
        'ja' => '自動検出',
        _ => displayLabel,
      },
      FiraSubtitleEncoding.gb18030 => switch (locale.languageCode) {
        'zh' when isHant => 'GB18030（簡體中文）',
        'zh' => 'GB18030（简体中文）',
        'ja' => 'GB18030（簡体字中国語）',
        _ => displayLabel,
      },
      FiraSubtitleEncoding.big5 => switch (locale.languageCode) {
        'zh' when isHant => 'Big5（繁體中文）',
        'zh' => 'Big5（繁体中文）',
        'ja' => 'Big5（繁体字中国語）',
        _ => displayLabel,
      },
      FiraSubtitleEncoding.shiftJis => switch (locale.languageCode) {
        'zh' when isHant => 'Shift-JIS（日文）',
        'zh' => 'Shift-JIS（日文）',
        'ja' => 'Shift-JIS（日本語）',
        _ => displayLabel,
      },
      FiraSubtitleEncoding.eucKr => switch (locale.languageCode) {
        'zh' when isHant => 'EUC-KR（韓文）',
        'zh' => 'EUC-KR（韩文）',
        'ja' => 'EUC-KR（韓国語）',
        _ => displayLabel,
      },
      FiraSubtitleEncoding.windows1252 => switch (locale.languageCode) {
        'zh' when isHant => 'Windows-1252（西歐）',
        'zh' => 'Windows-1252（西欧）',
        'ja' => 'Windows-1252（西欧）',
        _ => displayLabel,
      },
      FiraSubtitleEncoding.windows1251 => switch (locale.languageCode) {
        'zh' when isHant => 'Windows-1251（西里爾）',
        'zh' => 'Windows-1251（西里尔）',
        'ja' => 'Windows-1251（キリル文字）',
        _ => displayLabel,
      },
      FiraSubtitleEncoding.utf8 => displayLabel,
    };
  }

  /// Resolves a stored enum name or libmpv `sub-codepage` string into a
  /// [FiraSubtitleEncoding], falling back to [FiraSubtitleEncoding.auto].
  static FiraSubtitleEncoding fromCodepage(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase().replaceAll('_', '-');
    if (norm.isEmpty || norm == 'auto') return FiraSubtitleEncoding.auto;
    for (final value in FiraSubtitleEncoding.values) {
      if (value.name.toLowerCase() == norm ||
          value.mpvCodepage.toLowerCase() == norm) {
        return value;
      }
    }
    return switch (norm) {
      'utf-8' => FiraSubtitleEncoding.utf8,
      'gbk' || 'gb2312' || 'cp936' => FiraSubtitleEncoding.gb18030,
      'big-5' || 'cp950' => FiraSubtitleEncoding.big5,
      'shift-jis' || 'shiftjis' || 'sjis' => FiraSubtitleEncoding.shiftJis,
      'euc-kr' || 'euckr' => FiraSubtitleEncoding.eucKr,
      'windows-1252' || 'win-1252' || 'latin1' => FiraSubtitleEncoding.windows1252,
      'windows-1251' || 'win-1251' => FiraSubtitleEncoding.windows1251,
      _ => FiraSubtitleEncoding.auto,
    };
  }
}

/// Applies [encoding] to libmpv via `sub-codepage` and triggers `sub-reload`
/// when a subtitle track is currently active so garbled glyphs re-decode immediately.
///
/// Returns `true` when `sub-codepage` was dispatched to libmpv (or override).
Future<bool> applyMpvSubtitleEncoding(
  Player? player,
  FiraSubtitleEncoding encoding, {
  bool? hasActiveSubtitle,
  MpvPropertySetter? propertySetterOverride,
  MpvCommandRunner? commandRunnerOverride,
}) async {
  var applied = false;
  if (propertySetterOverride != null) {
    await propertySetterOverride('sub-codepage', encoding.mpvCodepage);
    applied = true;
  } else {
    final platform = player?.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('sub-codepage', encoding.mpvCodepage);
        applied = true;
      } catch (_) {
        return false;
      }
    }
  }
  if (!applied) return false;

  final bool shouldReload;
  if (hasActiveSubtitle != null) {
    shouldReload = hasActiveSubtitle;
  } else if (player != null) {
    final activeId = player.state.track.subtitle.id.trim().toLowerCase();
    shouldReload = activeId.isNotEmpty && activeId != 'no';
  } else {
    shouldReload = true;
  }

  if (shouldReload) {
    if (commandRunnerOverride != null) {
      await commandRunnerOverride(const ['sub-reload']);
    } else {
      final platform = player?.platform;
      if (platform is NativePlayer) {
        try {
          await platform.command(const ['sub-reload']);
        } catch (_) {}
      }
    }
  }
  return true;
}

/// Navigates subtitle lines backwards (`-1`), repeats the active line (`0`), or
/// jumps to the next subtitle line (`1`) across both libmpv and Android Media3.
class FiraSubtitleLineNavigator {
  const FiraSubtitleLineNavigator({
    this.media3Channel,
    this.mpvCommandOverride,
    this.media3CueSeekOverride,
  });

  /// MethodChannel shared with `AndroidMedia3Engine` / `FiraMedia3Controller`.
  static const String media3ChannelName = 'dev.fira.player/media3';

  /// MethodChannel method invoked on Android Media3 with `{'delta': -1 | 0 | 1}`.
  static const String media3SeekMethod = 'seekToRelativeSubtitleCue';

  static const MethodChannel defaultMedia3Channel = MethodChannel(
    media3ChannelName,
  );

  /// Tolerance around cue boundaries so exact-seek landing jitter on Media3
  /// never stalls repeated prev/next navigation on the same cue.
  static const int cueBoundaryToleranceMs = 100;

  static final RegExp _timestampRe = RegExp(
    r'^(\d{1,3}):(\d{2})(?::(\d{2}))?[.,](\d{1,3})$',
  );

  final MethodChannel? media3Channel;
  final MpvCommandRunner? mpvCommandOverride;
  final Media3SubtitleCueSeekInvoker? media3CueSeekOverride;

  /// Seeks relative to the current subtitle cue (`delta`: `-1` prev, `0` repeat,
  /// `1` next) on either libmpv or Android Media3.
  Future<bool> seekRelative({
    Player? player,
    required int delta,
    bool isMedia3 = false,
    List<int>? fallbackCueStartsMs,
    Duration? currentPosition,
    Future<void> Function(Duration position)? onFallbackSeek,
  }) async {
    final step = delta.clamp(-1, 1);
    if (isMedia3) {
      final handled = await seekMedia3(
        step,
        channel: media3Channel,
        invokerOverride: media3CueSeekOverride,
      );
      if (handled) return true;
      if (fallbackCueStartsMs != null &&
          fallbackCueStartsMs.isNotEmpty &&
          currentPosition != null &&
          onFallbackSeek != null) {
        final targetMs = findRelativeCuePositionMs(
          fallbackCueStartsMs,
          currentPosition.inMilliseconds,
          step,
        );
        if (targetMs != null) {
          await onFallbackSeek(Duration(milliseconds: targetMs));
          return true;
        }
      }
      return false;
    }

    return seekMpv(
      player,
      step,
      commandRunnerOverride: mpvCommandOverride,
    );
  }

  /// Seeks to the previous subtitle line (`sub-seek -1` / Media3 `delta: -1`).
  Future<bool> seekPrevious({
    Player? player,
    bool isMedia3 = false,
    List<int>? fallbackCueStartsMs,
    Duration? currentPosition,
    Future<void> Function(Duration position)? onFallbackSeek,
  }) => seekRelative(
    player: player,
    delta: -1,
    isMedia3: isMedia3,
    fallbackCueStartsMs: fallbackCueStartsMs,
    currentPosition: currentPosition,
    onFallbackSeek: onFallbackSeek,
  );

  /// Repeats the current subtitle line (`sub-seek 0` / Media3 `delta: 0`).
  Future<bool> repeatCurrent({
    Player? player,
    bool isMedia3 = false,
    List<int>? fallbackCueStartsMs,
    Duration? currentPosition,
    Future<void> Function(Duration position)? onFallbackSeek,
  }) => seekRelative(
    player: player,
    delta: 0,
    isMedia3: isMedia3,
    fallbackCueStartsMs: fallbackCueStartsMs,
    currentPosition: currentPosition,
    onFallbackSeek: onFallbackSeek,
  );

  /// Seeks to the next subtitle line (`sub-seek 1` / Media3 `delta: 1`).
  Future<bool> seekNext({
    Player? player,
    bool isMedia3 = false,
    List<int>? fallbackCueStartsMs,
    Duration? currentPosition,
    Future<void> Function(Duration position)? onFallbackSeek,
  }) => seekRelative(
    player: player,
    delta: 1,
    isMedia3: isMedia3,
    fallbackCueStartsMs: fallbackCueStartsMs,
    currentPosition: currentPosition,
    onFallbackSeek: onFallbackSeek,
  );

  /// Directly invokes libmpv `sub-seek` (`-1`, `0`, or `1`).
  static Future<bool> seekMpv(
    Player? player,
    int delta, {
    MpvCommandRunner? commandRunnerOverride,
  }) async {
    final step = delta.clamp(-1, 1);
    final args = <String>['sub-seek', step.toString()];
    if (commandRunnerOverride != null) {
      await commandRunnerOverride(args);
      return true;
    }
    final platform = player?.platform;
    if (platform is! NativePlayer) return false;
    try {
      await platform.command(args);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Directly invokes Media3's `seekToRelativeSubtitleCue` MethodChannel call.
  static Future<bool> seekMedia3(
    int delta, {
    MethodChannel? channel,
    Media3SubtitleCueSeekInvoker? invokerOverride,
  }) async {
    final step = delta.clamp(-1, 1);
    if (invokerOverride != null) {
      return invokerOverride(step);
    }
    final targetChannel = channel ?? defaultMedia3Channel;
    try {
      final result = await targetChannel.invokeMethod<dynamic>(
        media3SeekMethod,
        <String, Object>{'delta': step},
      );
      if (result is bool) return result;
      if (result is num) return result >= 0;
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Parses sorted, deduplicated cue start timestamps (in milliseconds) from
  /// SRT or WebVTT subtitle text for clean Media3 fallback navigation.
  static List<int> parseCueStartsMs(String rawSrtOrVtt) {
    if (rawSrtOrVtt.trim().isEmpty) return const [];
    final normalized = rawSrtOrVtt
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');

    final blocks = normalized.split(RegExp(r'\n{2,}'));
    final starts = <int>[];
    for (final block in blocks) {
      final trimmedBlock = block.trim();
      if (trimmedBlock.isEmpty) continue;
      final upper = trimmedBlock.toUpperCase();
      if (upper.startsWith('NOTE') ||
          upper.startsWith('STYLE') ||
          upper.startsWith('REGION')) {
        continue;
      }
      for (final rawLine in trimmedBlock.split('\n')) {
        final line = rawLine.trim();
        final arrowIdx = line.indexOf('-->');
        if (arrowIdx <= 0) continue;
        final leftToken = line.substring(0, arrowIdx).trim().split(RegExp(r'\s+')).last;
        final rightPart = line.substring(arrowIdx + 3).trim();
        final rightToken = rightPart.isEmpty
            ? ''
            : rightPart.split(RegExp(r'\s+')).first;
        final startMs = _parseTimestampMs(leftToken);
        final endMs = _parseTimestampMs(rightToken);
        if (startMs != null && endMs != null && endMs >= startMs) {
          starts.add(startMs);
          break;
        }
      }
    }

    if (starts.isEmpty) return const [];
    starts.sort();
    final deduped = <int>[starts.first];
    for (var i = 1; i < starts.length; i++) {
      if (starts[i] != deduped.last) {
        deduped.add(starts[i]);
      }
    }
    return deduped;
  }

  /// Resolves the target cue start timestamp (in milliseconds) for a relative
  /// subtitle jump (`delta`: `-1` prev, `0` repeat, `1` next) from a sorted list
  /// of cue start timestamps. Returns `null` when no matching cue exists.
  static int? findRelativeCuePositionMs(
    List<int> sortedCueStartsMs,
    int currentPosMs,
    int delta,
  ) {
    if (sortedCueStartsMs.isEmpty) return null;
    final pos = currentPosMs < 0 ? 0 : currentPosMs;
    final step = delta.clamp(-1, 1);

    // Binary search for the last cue start <= pos + cueBoundaryToleranceMs.
    final threshold = pos + cueBoundaryToleranceMs;
    var lo = 0;
    var hi = sortedCueStartsMs.length - 1;
    var currentIdx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >>> 1;
      if (sortedCueStartsMs[mid] <= threshold) {
        currentIdx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }

    if (step == 0) {
      return currentIdx >= 0 ? sortedCueStartsMs[currentIdx] : null;
    }
    if (step < 0) {
      final targetIdx = currentIdx + step;
      if (currentIdx < 0 || targetIdx < 0) return null;
      return sortedCueStartsMs[targetIdx];
    }
    // step > 0
    final targetIdx = currentIdx + step;
    if (targetIdx < 0 || targetIdx >= sortedCueStartsMs.length) return null;
    return sortedCueStartsMs[targetIdx];
  }

  static int? _parseTimestampMs(String token) {
    final match = _timestampRe.firstMatch(token.trim());
    if (match == null) return null;
    final p1 = int.tryParse(match.group(1)!);
    final p2 = int.tryParse(match.group(2)!);
    final p3Str = match.group(3);
    final msStr = match.group(4)!;
    if (p1 == null || p2 == null) return null;

    final int hours;
    final int minutes;
    final int seconds;
    if (p3Str != null) {
      final p3 = int.tryParse(p3Str);
      if (p3 == null) return null;
      hours = p1;
      minutes = p2;
      seconds = p3;
    } else {
      hours = 0;
      minutes = p1;
      seconds = p2;
    }
    if (minutes >= 60 || seconds >= 60) return null;

    final millis = int.tryParse(msStr.padRight(3, '0').substring(0, 3));
    if (millis == null) return null;
    return ((hours * 3600 + minutes * 60 + seconds) * 1000) + millis;
  }
}

/// Compact reusable `< Sub` / `↻` / `Sub >` subtitle line navigation bar ready
/// to embed in the Subtitle drawer, sheet, or learning-mode quick bar.
class SubtitleLineNavBar extends StatelessWidget {
  const SubtitleLineNavBar({
    super.key,
    required this.onPreviousLine,
    required this.onRepeatLine,
    required this.onNextLine,
    this.enabled = true,
    this.showHeader = true,
    this.compact = false,
  });

  final VoidCallback? onPreviousLine;
  final VoidCallback? onRepeatLine;
  final VoidCallback? onNextLine;
  final bool enabled;
  final bool showHeader;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';

    final (
      String sectionTitle,
      String prevLabel,
      String prevTooltip,
      String repeatTooltip,
      String nextLabel,
      String nextTooltip,
    ) = switch (locale.languageCode) {
      'zh' when isHant => (
        '逐句字幕跳轉',
        '< 上一句',
        '跳至上一句字幕',
        '重播目前字幕',
        '下一句 >',
        '跳至下一句字幕',
      ),
      'zh' => (
        '逐句字幕跳转',
        '< 上一句',
        '跳至上一句字幕',
        '重播当前字幕',
        '下一句 >',
        '跳至下一句字幕',
      ),
      'ja' => (
        '字幕ライン移動',
        '< 前の台詞',
        '前の字幕へ移動',
        '現在の字幕を再再生',
        '次の台詞 >',
        '次の字幕へ移動',
      ),
      _ => (
        'Subtitle Line Navigation',
        '< Sub',
        'Previous subtitle line',
        'Repeat current subtitle line',
        'Sub >',
        'Next subtitle line',
      ),
    };

    final effectivePrev = enabled ? onPreviousLine : null;
    final effectiveRepeat = enabled ? onRepeatLine : null;
    final effectiveNext = enabled ? onNextLine : null;

    final buttonPadding = compact
        ? const EdgeInsets.symmetric(
            horizontal: FiraSpacing.sm,
            vertical: FiraSpacing.xs,
          )
        : const EdgeInsets.symmetric(
            horizontal: FiraSpacing.md,
            vertical: FiraSpacing.sm,
          );

    final bar = Container(
      key: const Key('subtitle_line_nav_bar'),
      padding: EdgeInsets.all(compact ? FiraSpacing.xs : FiraSpacing.xs),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: colors.hairlineBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: prevTooltip,
              child: OutlinedButton(
                key: const Key('subtitle_line_nav_prev'),
                style: OutlinedButton.styleFrom(
                  padding: buttonPadding,
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: effectivePrev,
                child: Text(
                  prevLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.xs),
          Tooltip(
            message: repeatTooltip,
            child: FilledButton.tonal(
              key: const Key('subtitle_line_nav_repeat'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.xs,
                ),
                minimumSize: const Size(44, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: effectiveRepeat,
              child: const Text(
                '↻',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.xs),
          Expanded(
            child: Tooltip(
              message: nextTooltip,
              child: OutlinedButton(
                key: const Key('subtitle_line_nav_next'),
                style: OutlinedButton.styleFrom(
                  padding: buttonPadding,
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: effectiveNext,
                child: Text(
                  nextLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (!showHeader) return bar;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DrawerSectionTitle(sectionTitle),
        bar,
      ],
    );
  }
}

/// Reusable subtitle character encoding selector row (`sub-codepage`) for the
/// Subtitle drawer, gracefully guarded when Android Media3 is active.
class SubtitleEncodingSelectorRow extends StatelessWidget {
  const SubtitleEncodingSelectorRow({
    super.key,
    required this.selected,
    required this.onChanged,
    this.isMedia3Active = false,
  });

  final FiraSubtitleEncoding selected;
  final ValueChanged<FiraSubtitleEncoding>? onChanged;
  final bool isMedia3Active;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';

    final (String sectionTitle, String media3Note) = switch (locale.languageCode) {
      'zh' when isHant => (
        '字幕文字編碼',
        'Media3 原生內核僅自動解碼 UTF-8；切換至 libmpv 可手動覆寫文字編碼。',
      ),
      'zh' => (
        '字幕文字编码',
        'Media3 原生内核仅自动解码 UTF-8；切换至 libmpv 可手动覆写文字编码。',
      ),
      'ja' => (
        '字幕文字コード',
        'Media3 ネイティブ再生では文字コード手動切替に非対応です（libmpv で利用可能）。',
      ),
      _ => (
        'Subtitle Encoding',
        'Character encoding override applies to libmpv playback.',
      ),
    };

    return Column(
      key: const Key('subtitle_encoding_selector_row'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DrawerSectionTitle(
          sectionTitle,
          trailing: PlayerTrackBadgePill(
            label: selected.localizedShortLabel(locale),
            tone: selected == FiraSubtitleEncoding.auto
                ? PlayerTrackBadgeTone.neutral
                : PlayerTrackBadgeTone.cyan,
          ),
        ),
        if (isMedia3Active)
          Padding(
            key: const Key('subtitle_encoding_media3_note'),
            padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
            child: Text(
              media3Note,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          )
        else
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final enc in FiraSubtitleEncoding.values)
                Tooltip(
                  message: enc.localizedDisplayLabel(locale),
                  child: ChoiceChip(
                    key: Key('subtitle_encoding_chip_${enc.name}'),
                    label: Text(enc.localizedShortLabel(locale)),
                    selected: selected == enc,
                    onSelected: onChanged == null
                        ? null
                        : (_) => onChanged!(enc),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
