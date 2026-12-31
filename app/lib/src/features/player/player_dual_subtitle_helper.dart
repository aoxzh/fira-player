// Dual-subtitle external track pre-registration (`sub-add <path> auto`),
// deduplication, secondary position (`secondary-sub-pos`) & delay
// (`secondary-sub-delay`) libmpv controls, and shared UI section.

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'player_cinema_drawers.dart';
import 'player_subtitle_lifecycle.dart';
import 'player_track_selection.dart';
import 'player_unified_drawer_copy.dart';

typedef MpvCommandRunner = Future<void> Function(List<String> args);
typedef MpvPropertySetter = Future<void> Function(String key, String value);

/// Pre-registers external/downloaded subtitles with libmpv via `sub-add <path> auto`
/// so embedded+external and external+external pairs appear as selectable `secondary-sid`
/// tracks while cleanly avoiding duplicate registrations.
///
/// Returns the number of newly registered subtitle tracks.
Future<int> preRegisterExternalSubtitlesOnPlayer({
  Player? player,
  required Iterable<FiraExternalSubtitle> externalSubtitles,
  required Set<String> registeredKeys,
  Iterable<SubtitleTrack> existingTracks = const [],
  MpvCommandRunner? commandRunnerOverride,
}) async {
  Future<void> runCommand(List<String> args) async {
    if (commandRunnerOverride != null) {
      await commandRunnerOverride(args);
      return;
    }
    final platform = player?.platform;
    if (platform is NativePlayer) {
      try {
        await platform.command(args);
      } catch (_) {}
    }
  }

  // Seed existing track titles/URIs to avoid re-registering already-added external tracks.
  final existingTrackKeys = <String>{};
  for (final t in existingTracks) {
    if (t.id == 'auto' || t.id == 'no') continue;
    final idNorm = t.id.trim().toLowerCase();
    if (idNorm.isNotEmpty) existingTrackKeys.add(idNorm);
    final titleNorm = (t.title ?? '').trim().toLowerCase();
    if (titleNorm.isNotEmpty) existingTrackKeys.add(titleNorm);
  }

  var addedCount = 0;
  for (final sub in externalSubtitles) {
    final raw = sub.uri.trim();
    if (raw.isEmpty) continue;

    final String resolvedPath;
    if (isRemoteSubtitleUri(raw)) {
      resolvedPath = raw;
    } else {
      resolvedPath = normalizeSubtitleLocalPath(raw);
      if (commandRunnerOverride == null) {
        try {
          final file = File(resolvedPath);
          if (!file.existsSync() || file.lengthSync() <= 0) continue;
          sanitizeLocalAssFileIfNeeded(file);
        } catch (_) {
          continue;
        }
      }
    }

    final dedupeKey = resolvedPath.toLowerCase();
    if (registeredKeys.contains(dedupeKey)) continue;
    if (existingTrackKeys.contains(dedupeKey)) {
      registeredKeys.add(dedupeKey);
      continue;
    }

    final title = sub.title.trim();
    final lang = (sub.language ?? '').trim();
    final args = <String>[
      'sub-add',
      resolvedPath,
      'auto',
      if (title.isNotEmpty) title,
      if (title.isNotEmpty && lang.isNotEmpty) lang,
    ];
    await runCommand(args);
    registeredKeys.add(dedupeKey);
    addedCount++;
  }

  return addedCount;
}

/// ASS/SSA style override policy for the secondary (dual) subtitle track,
/// mapped directly to libmpv `secondary-sub-ass-override` (`no` | `scale` | `force`).
///
/// Using [scale] or [force] prevents ASS/SSA dual subtitles with hardcoded
/// bottom-center positioning from colliding on top of the primary subtitle.
enum FiraSecondarySubAssOverride {
  no,
  scale,
  force;

  /// Exact libmpv property value for `secondary-sub-ass-override`.
  String get mpvValue => name;

  /// Parses a persisted or libmpv string into [FiraSecondarySubAssOverride].
  static FiraSecondarySubAssOverride fromMpvValue(
    String? raw, {
    FiraSecondarySubAssOverride fallback = FiraSecondarySubAssOverride.no,
  }) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final value in FiraSecondarySubAssOverride.values) {
      if (value.name == norm) return value;
    }
    return fallback;
  }

  /// Localized concise label for dual-subtitle drawer chips.
  String localizedLabel(Locale locale) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (this) {
      FiraSecondarySubAssOverride.no => switch (locale.languageCode) {
        'zh' when isHant => '保留 ASS',
        'zh' => '保留 ASS',
        'ja' => 'ASS 維持',
        _ => 'Keep ASS',
      },
      FiraSecondarySubAssOverride.scale => switch (locale.languageCode) {
        'zh' when isHant => '縮放對齊',
        'zh' => '缩放对齐',
        'ja' => 'スケール',
        _ => 'Scale',
      },
      FiraSecondarySubAssOverride.force => switch (locale.languageCode) {
        'zh' when isHant => '強制防重疊',
        'zh' => '强制防重叠',
        'ja' => '強制上書き',
        _ => 'Force',
      },
    };
  }
}

/// Applies secondary subtitle track (`secondary-sid` + `secondary-sub-visibility`),
/// position (`secondary-sub-pos`), delay (`secondary-sub-delay`), and ASS override
/// (`secondary-sub-ass-override`) on libmpv.
abstract final class DualSubtitleMpvControls {
  static const int defaultSecondaryPos = 0;
  static const int minSecondaryPos = 0;
  static const int maxSecondaryPos = 100;

  static const double minSecondaryDelaySec = -5.0;
  static const double maxSecondaryDelaySec = 5.0;

  static const FiraSecondarySubAssOverride defaultSecondaryAssOverride =
      FiraSecondarySubAssOverride.no;

  static Future<void> _setProp(
    Player? player,
    String key,
    String value, {
    MpvPropertySetter? override,
  }) async {
    if (override != null) {
      await override(key, value);
      return;
    }
    final platform = player?.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty(key, value);
    } catch (_) {}
  }

  static Future<void> setSecondaryTrack(
    Player? player,
    String? secondarySubId, {
    MpvPropertySetter? propertySetterOverride,
  }) async {
    final hasTrack = secondarySubId != null && secondarySubId.trim().isNotEmpty;
    await _setProp(
      player,
      'secondary-sid',
      hasTrack ? secondarySubId.trim() : 'no',
      override: propertySetterOverride,
    );
    await _setProp(
      player,
      'secondary-sub-visibility',
      hasTrack ? 'yes' : 'no',
      override: propertySetterOverride,
    );
  }

  static Future<void> setSecondaryPosition(
    Player? player,
    int posPercent, {
    MpvPropertySetter? propertySetterOverride,
  }) async {
    final clamped = posPercent.clamp(minSecondaryPos, maxSecondaryPos);
    await _setProp(
      player,
      'secondary-sub-pos',
      clamped.toString(),
      override: propertySetterOverride,
    );
  }

  static Future<void> setSecondaryDelay(
    Player? player,
    double delaySec, {
    MpvPropertySetter? propertySetterOverride,
  }) async {
    final safe = delaySec.isFinite
        ? delaySec.clamp(minSecondaryDelaySec, maxSecondaryDelaySec)
        : 0.0;
    await _setProp(
      player,
      'secondary-sub-delay',
      safe.toStringAsFixed(3),
      override: propertySetterOverride,
    );
  }

  /// Sets libmpv `secondary-sub-ass-override` (`no` | `scale` | `force`) so
  /// ASS/SSA secondary subtitles do not overlap primary subtitles.
  static Future<void> setSecondaryAssOverride(
    Player? player,
    FiraSecondarySubAssOverride mode, {
    MpvPropertySetter? propertySetterOverride,
  }) async {
    await _setProp(
      player,
      'secondary-sub-ass-override',
      mode.mpvValue,
      override: propertySetterOverride,
    );
  }
}

/// Option entry presented in the secondary subtitle selector (covering both
/// libmpv-registered tracks and external/downloaded subtitles).
@immutable
class SecondarySubtitleOption {
  const SecondarySubtitleOption({
    required this.id,
    required this.label,
    this.isExternal = false,
  });

  final String id;
  final String label;
  final bool isExternal;
}

/// Builds deduplicated secondary subtitle options combining libmpv `tracks.subtitle`
/// (embedded + pre-registered external tracks) and any not-yet-reflected
/// `externalSubtitles`, enabling embedded+external and external+external pairing.
List<SecondarySubtitleOption> buildSecondarySubtitleOptions({
  required List<SubtitleTrack> selectableTracks,
  required List<FiraExternalSubtitle> externalSubtitles,
  AppLocalizations? l10n,
}) {
  final options = <SecondarySubtitleOption>[];
  final seenTitles = <String>{};
  final seenIds = <String>{};

  for (final t in selectableTracks) {
    if (t.id == 'auto' || t.id == 'no') continue;
    final info = describeSubtitleTrackForPicker(t, l10n: l10n);
    if (seenIds.add(t.id.toLowerCase())) {
      options.add(SecondarySubtitleOption(id: t.id, label: info.title));
      seenTitles.add(info.title.trim().toLowerCase());
    }
  }

  for (final ext in externalSubtitles) {
    final normUri = ext.uri.trim();
    if (normUri.isEmpty) continue;
    final normTitle = ext.title.trim().toLowerCase();
    if (seenIds.contains(normUri.toLowerCase()) ||
        (normTitle.isNotEmpty && seenTitles.contains(normTitle))) {
      continue;
    }
    seenIds.add(normUri.toLowerCase());
    if (normTitle.isNotEmpty) seenTitles.add(normTitle);
    options.add(
      SecondarySubtitleOption(
        id: normUri,
        label: ext.title.trim().isEmpty
            ? normUri.split(RegExp(r'[/\\]')).last
            : ext.title.trim(),
        isExternal: true,
      ),
    );
  }

  return options;
}

/// Reusable banner displayed when Android `Media3` is active so users get a
/// clear 1-tap **"Switch to libmpv for Dual Subtitles"** action instead of
/// silently disabled dual-subtitle controls.
class Media3DualSubtitleSwitchBanner extends StatelessWidget {
  const Media3DualSubtitleSwitchBanner({
    super.key,
    this.onSwitchToLibmpv,
  });

  final VoidCallback? onSwitchToLibmpv;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';

    final (String message, String actionLabel) = switch (locale.languageCode) {
      'zh' when isHant => (
        'Media3 原生 HDR 內核不支援雙字幕，切換至 libmpv 可啟用副字幕與獨立位置/延遲。',
        '切換至 libmpv 啟用雙字幕',
      ),
      'zh' => (
        'Media3 原生 HDR 内核暂不支持双字幕，切换至 libmpv 可启用副字幕与独立位置/延迟。',
        '切换至 libmpv 启用双字幕',
      ),
      'ja' => (
        'Media3 ネイティブ HDR 再生では副字幕を利用できません。libmpv に切り替えると利用できます。',
        'libmpv に切り替えてデュアル字幕を有効化',
      ),
      _ => (
        'Dual subtitles require libmpv and are unavailable while Android Media3 is active.',
        'Switch to libmpv for Dual Subtitles',
      ),
    };

    return Container(
      key: const Key('media3_dual_sub_switch_banner'),
      width: double.infinity,
      padding: const EdgeInsets.all(FiraSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: colors.hairlineBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.subtitles_outlined,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: FiraSpacing.xs),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (onSwitchToLibmpv != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                key: const Key('media3_dual_sub_switch_libmpv_btn'),
                onPressed: onSwitchToLibmpv,
                icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                label: Text(
                  actionLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Reusable dual-subtitle selector + secondary position (`secondary-sub-pos`),
/// delay (`secondary-sub-delay`), and ASS override (`secondary-sub-ass-override`)
/// controls, with a 1-tap libmpv switch banner when Media3 is active.
class SecondarySubtitleControlsSection extends StatelessWidget {
  const SecondarySubtitleControlsSection({
    super.key,
    required this.selectableTracks,
    required this.externalSubtitles,
    required this.secondarySubId,
    required this.onSecondarySubChanged,
    this.secondarySubPos = DualSubtitleMpvControls.defaultSecondaryPos,
    this.secondarySubDelaySec = 0.0,
    this.onSecondarySubPosChanged,
    this.onSecondarySubDelayChanged,
    this.secondarySubAssOverride =
        DualSubtitleMpvControls.defaultSecondaryAssOverride,
    this.onSecondarySubAssOverrideChanged,
    this.isMedia3Active = false,
    this.onSwitchToLibmpv,
  });

  final List<SubtitleTrack> selectableTracks;
  final List<FiraExternalSubtitle> externalSubtitles;
  final String? secondarySubId;
  final ValueChanged<String?>? onSecondarySubChanged;
  final int secondarySubPos;
  final double secondarySubDelaySec;
  final ValueChanged<int>? onSecondarySubPosChanged;
  final ValueChanged<double>? onSecondarySubDelayChanged;
  final FiraSecondarySubAssOverride secondarySubAssOverride;
  final ValueChanged<FiraSecondarySubAssOverride>?
  onSecondarySubAssOverrideChanged;
  final bool isMedia3Active;
  final VoidCallback? onSwitchToLibmpv;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';

    final options = buildSecondarySubtitleOptions(
      selectableTracks: selectableTracks,
      externalSubtitles: externalSubtitles,
      l10n: l10n,
    );

    if (onSecondarySubChanged == null && !isMedia3Active) {
      return const SizedBox.shrink();
    }
    if (!isMedia3Active && options.length < 2 && (secondarySubId?.isEmpty ?? true)) {
      return const SizedBox.shrink();
    }

    final (
      String sectionTitle,
      String offLabel,
      String posLabel,
      String delayLabel,
      String assOverrideLabel,
    ) = switch (locale.languageCode) {
      'zh' when isHant => (
        '雙語副字幕（第 2 軌道）',
        '關閉',
        '副字幕位置',
        '副字幕延遲',
        '副字幕 ASS 樣式覆寫',
      ),
      'zh' => (
        '双语副字幕（第 2 轨道）',
        '关闭',
        '副字幕位置',
        '副字幕延迟',
        '副字幕 ASS 样式覆写',
      ),
      'ja' => (
        'デュアル字幕（副字幕）',
        'オフ',
        '副字幕の位置',
        '副字幕の同期',
        '副字幕 ASS 上書き',
      ),
      _ => (
        'Secondary Subtitle (Dual)',
        'Off',
        'Secondary Position',
        'Secondary Delay',
        'Secondary ASS Override',
      ),
    };

    if (isMedia3Active) {
      return Padding(
        key: const Key('secondary_sub_media3_guard'),
        padding: const EdgeInsets.only(top: FiraSpacing.sm),
        child: Media3DualSubtitleSwitchBanner(
          onSwitchToLibmpv: onSwitchToLibmpv,
        ),
      );
    }

    final hasSecondary = secondarySubId != null && secondarySubId!.trim().isNotEmpty;
    final clampedPos = secondarySubPos.clamp(
      DualSubtitleMpvControls.minSecondaryPos,
      DualSubtitleMpvControls.maxSecondaryPos,
    );
    final clampedDelay = secondarySubDelaySec.clamp(
      DualSubtitleMpvControls.minSecondaryDelaySec,
      DualSubtitleMpvControls.maxSecondaryDelaySec,
    );
    final delayMs = (clampedDelay * 1000).round();

    return Column(
      key: const Key('secondary_sub_controls_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: FiraSpacing.sm),
        DrawerSectionTitle(
          sectionTitle,
          trailing: hasSecondary
              ? const PlayerTrackBadgePill(
                  label: 'DUAL',
                  tone: PlayerTrackBadgeTone.cyan,
                )
              : null,
        ),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            ChoiceChip(
              key: const Key('secondary_sub_chip_off'),
              label: Text('2nd: $offLabel'),
              selected: !hasSecondary,
              onSelected: onSecondarySubChanged == null
                  ? null
                  : (_) => onSecondarySubChanged!(null),
            ),
            for (final opt in options)
              ChoiceChip(
                key: Key('secondary_sub_chip_${opt.id}'),
                label: Text('2nd: ${opt.label}'),
                selected: secondarySubId == opt.id,
                onSelected: onSecondarySubChanged == null
                    ? null
                    : (_) => onSecondarySubChanged!(opt.id),
              ),
          ],
        ),
        if (hasSecondary && onSecondarySubPosChanged != null) ...[
          const SizedBox(height: FiraSpacing.sm),
          DrawerSectionTitle(
            posLabel,
            trailing: PlayerTrackBadgePill(
              label: '$clampedPos%',
              tone: clampedPos == 0
                  ? PlayerTrackBadgeTone.neutral
                  : PlayerTrackBadgeTone.cyan,
            ),
          ),
          FiraSlider(
            sliderKey: const Key('secondary_sub_pos_slider'),
            value: clampedPos.toDouble(),
            min: DualSubtitleMpvControls.minSecondaryPos.toDouble(),
            max: DualSubtitleMpvControls.maxSecondaryPos.toDouble(),
            divisions: 20,
            onChanged: (v) => onSecondarySubPosChanged!(v.round()),
          ),
        ],
        if (hasSecondary && onSecondarySubDelayChanged != null) ...[
          DrawerSectionTitle(
            delayLabel,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlayerTrackBadgePill(
                  label: delayMs == 0
                      ? '0 ms'
                      : '${delayMs > 0 ? '+' : ''}$delayMs ms',
                  tone: delayMs == 0
                      ? PlayerTrackBadgeTone.neutral
                      : PlayerTrackBadgeTone.accent,
                ),
                if (delayMs != 0) ...[
                  const SizedBox(width: FiraSpacing.xs),
                  TextButton(
                    key: const Key('secondary_sub_delay_reset'),
                    onPressed: () => onSecondarySubDelayChanged!(0.0),
                    child: const Text('0'),
                  ),
                ],
              ],
            ),
          ),
          Row(
            children: [
              IconButton(
                key: const Key('secondary_sub_delay_minus'),
                tooltip: '-100 ms',
                visualDensity: VisualDensity.compact,
                onPressed: () => onSecondarySubDelayChanged!(
                  (clampedDelay - 0.1).clamp(
                    DualSubtitleMpvControls.minSecondaryDelaySec,
                    DualSubtitleMpvControls.maxSecondaryDelaySec,
                  ),
                ),
                icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
              ),
              Expanded(
                child: FiraSlider(
                  sliderKey: const Key('secondary_sub_delay_slider'),
                  value: clampedDelay,
                  min: DualSubtitleMpvControls.minSecondaryDelaySec,
                  max: DualSubtitleMpvControls.maxSecondaryDelaySec,
                  divisions: 100,
                  onChanged: (v) =>
                      onSecondarySubDelayChanged!((v * 10).round() / 10.0),
                ),
              ),
              IconButton(
                key: const Key('secondary_sub_delay_plus'),
                tooltip: '+100 ms',
                visualDensity: VisualDensity.compact,
                onPressed: () => onSecondarySubDelayChanged!(
                  (clampedDelay + 0.1).clamp(
                    DualSubtitleMpvControls.minSecondaryDelaySec,
                    DualSubtitleMpvControls.maxSecondaryDelaySec,
                  ),
                ),
                icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
              ),
            ],
          ),
        ],
        if (hasSecondary && onSecondarySubAssOverrideChanged != null) ...[
          const SizedBox(height: FiraSpacing.xs),
          DrawerSectionTitle(
            assOverrideLabel,
            trailing: PlayerTrackBadgePill(
              label: secondarySubAssOverride.mpvValue.toUpperCase(),
              tone: secondarySubAssOverride == FiraSecondarySubAssOverride.no
                  ? PlayerTrackBadgeTone.neutral
                  : PlayerTrackBadgeTone.cyan,
            ),
          ),
          Wrap(
            key: const Key('secondary_sub_ass_override_row'),
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final mode in FiraSecondarySubAssOverride.values)
                ChoiceChip(
                  key: Key('secondary_sub_ass_override_${mode.name}'),
                  label: Text(mode.localizedLabel(locale)),
                  selected: secondarySubAssOverride == mode,
                  onSelected: (_) => onSecondarySubAssOverrideChanged!(mode),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
