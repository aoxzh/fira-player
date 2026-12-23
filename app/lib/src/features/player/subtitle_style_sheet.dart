// IINA / PotPlayer-grade live subtitle appearance customizer with local JSON
// persistence and libmpv property mapping (`sub-font-size`, `sub-bold`,
// `sub-color`, `sub-border-size`, `sub-back-color`, `sub-pos`, `sub-delay`).
//
// All colors come strictly from tokens.dart (zero hardcoded hex colors).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'player_pro_controls.dart';

/// Preset subtitle text colors mapped exclusively from [FiraPalette] / Material.
enum SubtitleColorPreset {
  white,
  warmYellow,
  cyan,
  amber,
}

extension SubtitleColorPresetX on SubtitleColorPreset {
  Color get color => switch (this) {
    SubtitleColorPreset.white => Colors.white,
    SubtitleColorPreset.warmYellow => FiraPalette.darkFlameGold,
    SubtitleColorPreset.cyan => FiraPalette.darkCinemaCyan,
    SubtitleColorPreset.amber => FiraPalette.darkAccent,
  };

  String label(bool zh) => switch (this) {
    SubtitleColorPreset.white => zh ? '纯白' : 'White',
    SubtitleColorPreset.warmYellow => zh ? '暖黄' : 'Warm Yellow',
    SubtitleColorPreset.cyan => zh ? '影院青' : 'Cyan',
    SubtitleColorPreset.amber => zh ? '琥珀焰' : 'Amber',
  };
}

String _channelHex(double unit) =>
    (unit * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();

/// Formats a Flutter [Color] into libmpv `#AARRGGBB` (or `#RRGGBB`) syntax.
String formatMpvColor(Color color, {double? opacityOverride}) {
  final r = _channelHex(color.r);
  final g = _channelHex(color.g);
  final b = _channelHex(color.b);
  if (opacityOverride == null) {
    return '#$r$g$b';
  }
  final a = _channelHex(opacityOverride.clamp(0.0, 1.0));
  return '#$a$r$g$b';
}

/// Immutable subtitle appearance & timing configuration.
@immutable
class SubtitleStyleConfig {
  const SubtitleStyleConfig({
    this.fontSize = 48.0,
    this.bold = false,
    this.colorPreset = SubtitleColorPreset.white,
    this.outlineWidth = 2.5,
    this.bgOpacity = 0.0,
    this.verticalPos = 95,
    this.timeOffsetSec = 0.0,
  });

  /// Font size (`24`–`72`).
  final double fontSize;
  final bool bold;
  final SubtitleColorPreset colorPreset;

  /// Outline width (`0`–`5`).
  final double outlineWidth;

  /// Background box opacity (`0.0`–`0.8`).
  final double bgOpacity;

  /// Vertical position percent (`75`–`100`).
  final int verticalPos;

  /// Subtitle time offset in seconds (`±0.1s` steps).
  final double timeOffsetSec;

  SubtitleStyleConfig copyWith({
    double? fontSize,
    bool? bold,
    SubtitleColorPreset? colorPreset,
    double? outlineWidth,
    double? bgOpacity,
    int? verticalPos,
    double? timeOffsetSec,
  }) => SubtitleStyleConfig(
    fontSize: (fontSize ?? this.fontSize).clamp(24.0, 72.0),
    bold: bold ?? this.bold,
    colorPreset: colorPreset ?? this.colorPreset,
    outlineWidth: (outlineWidth ?? this.outlineWidth).clamp(0.0, 5.0),
    bgOpacity: (bgOpacity ?? this.bgOpacity).clamp(0.0, 0.8),
    verticalPos: (verticalPos ?? this.verticalPos).clamp(75, 100),
    timeOffsetSec: double.parse(
      (timeOffsetSec ?? this.timeOffsetSec).toStringAsFixed(2),
    ),
  );

  /// Maps configuration to exact libmpv property key/values.
  Map<String, String> toMpvProperties() => {
    'sub-font-size': fontSize.round().clamp(24, 72).toString(),
    'sub-bold': bold ? 'yes' : 'no',
    'sub-color': formatMpvColor(colorPreset.color),
    'sub-border-size': outlineWidth.clamp(0.0, 5.0).toStringAsFixed(1),
    'sub-back-color': formatMpvColor(
      FiraPalette.oledBackground,
      opacityOverride: bgOpacity.clamp(0.0, 0.8),
    ),
    'sub-pos': verticalPos.clamp(75, 100).toString(),
    'sub-delay': timeOffsetSec.toStringAsFixed(2),
  };

  /// Applies this configuration live to libmpv via [MpvProControls].
  Future<void> applyToPlayer(Player player) =>
      MpvProControls.applySubtitleProperties(player, toMpvProperties());

  Map<String, dynamic> toJson() => {
    'fontSize': fontSize,
    'bold': bold,
    'colorPreset': colorPreset.name,
    'outlineWidth': outlineWidth,
    'bgOpacity': bgOpacity,
    'verticalPos': verticalPos,
    'timeOffsetSec': timeOffsetSec,
  };

  factory SubtitleStyleConfig.fromJson(Map<String, dynamic> json) {
    final presetName = (json['colorPreset'] ?? '').toString();
    final preset = SubtitleColorPreset.values
            .where((p) => p.name == presetName)
            .firstOrNull ??
        SubtitleColorPreset.white;
    return SubtitleStyleConfig(
      fontSize: ((json['fontSize'] as num?)?.toDouble() ?? 48.0).clamp(
        24.0,
        72.0,
      ),
      bold: json['bold'] == true,
      colorPreset: preset,
      outlineWidth: ((json['outlineWidth'] as num?)?.toDouble() ?? 2.5).clamp(
        0.0,
        5.0,
      ),
      bgOpacity: ((json['bgOpacity'] as num?)?.toDouble() ?? 0.0).clamp(
        0.0,
        0.8,
      ),
      verticalPos: ((json['verticalPos'] as num?)?.toInt() ?? 95).clamp(
        75,
        100,
      ),
      timeOffsetSec: (json['timeOffsetSec'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Local atomic JSON store for subtitle appearance preferences.
class SubtitleStyleStore {
  const SubtitleStyleStore({this.directoryProvider, this.memoryOnly = false});

  final Future<Directory> Function()? directoryProvider;
  final bool memoryOnly;

  Future<File> _file() async {
    final dir = directoryProvider != null
        ? await directoryProvider!()
        : await getApplicationSupportDirectory();
    return File(
      '${dir.path}${Platform.pathSeparator}subtitle_style_config.json',
    );
  }

  Future<SubtitleStyleConfig> load() async {
    if (memoryOnly) return const SubtitleStyleConfig();
    try {
      final f = await _file();
      if (!await f.exists()) return const SubtitleStyleConfig();
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is Map<String, dynamic>) {
        return SubtitleStyleConfig.fromJson(decoded);
      }
    } catch (_) {}
    return const SubtitleStyleConfig();
  }

  Future<void> save(SubtitleStyleConfig config) async {
    if (memoryOnly) return;
    try {
      final f = await _file();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(config.toJson()), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }
}

final subtitleStyleStoreProvider = Provider<SubtitleStyleStore>(
  (ref) => const SubtitleStyleStore(),
);

final subtitleStyleConfigProvider =
    NotifierProvider<SubtitleStyleConfigNotifier, SubtitleStyleConfig>(
      SubtitleStyleConfigNotifier.new,
    );

class SubtitleStyleConfigNotifier extends Notifier<SubtitleStyleConfig> {
  @override
  SubtitleStyleConfig build() {
    unawaited(_hydrate());
    return const SubtitleStyleConfig();
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(subtitleStyleStoreProvider).load();
    state = loaded;
  }

  Future<void> update(SubtitleStyleConfig next) async {
    state = next;
    await ref.read(subtitleStyleStoreProvider).save(next);
  }

  Future<void> reset() => update(const SubtitleStyleConfig());
}

/// Opens the live subtitle appearance customizer bottom sheet.
Future<void> showSubtitleStyleSheet(
  BuildContext context, {
  required Player player,
  ValueChanged<SubtitleStyleConfig>? onConfigChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => Consumer(
      builder: (ctx, ref, _) {
        final config = ref.watch(subtitleStyleConfigProvider);
        return SubtitleStyleSheet(
          config: config,
          onChanged: (next) {
            unawaited(
              ref.read(subtitleStyleConfigProvider.notifier).update(next),
            );
            unawaited(next.applyToPlayer(player));
            onConfigChanged?.call(next);
          },
          onReset: () {
            const def = SubtitleStyleConfig();
            unawaited(ref.read(subtitleStyleConfigProvider.notifier).reset());
            unawaited(def.applyToPlayer(player));
            onConfigChanged?.call(def);
          },
        );
      },
    ),
  );
}

/// Interactive IINA / PotPlayer-style subtitle appearance sheet with live preview.
class SubtitleStyleSheet extends StatelessWidget {
  const SubtitleStyleSheet({
    super.key,
    required this.config,
    required this.onChanged,
    required this.onReset,
  });

  final SubtitleStyleConfig config;
  final ValueChanged<SubtitleStyleConfig> onChanged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final previewFontSize = (config.fontSize * 0.42).clamp(11.0, 30.0);
    final verticalAlignY = ((config.verticalPos - 75) / 25.0) * 1.4 - 0.5;
    final offsetMs = (config.timeOffsetSec * 1000).round();
    final offsetLabel =
        offsetMs == 0 ? '0.0s' : '${offsetMs > 0 ? '+' : ''}${config.timeOffsetSec.toStringAsFixed(1)}s';

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.md,
          FiraSpacing.lg,
          FiraSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.subtitles_rounded, color: colors.flameGold, size: 20),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    l10n.subtitleStyleTitle,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: onReset,
                  icon: const Icon(Icons.restart_alt_rounded, size: 16),
                  label: Text(l10n.subtitleResetDefaults),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),

            // Live subtitle preview box
            Container(
              key: const Key('subtitle_style_preview_box'),
              height: 112,
              width: double.infinity,
              padding: const EdgeInsets.all(FiraSpacing.sm),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    FiraPalette.darkSurfaceVariant,
                    FiraPalette.oledBackground,
                  ],
                ),
                borderRadius: BorderRadius.circular(FiraRadius.md),
                border: Border.all(color: colors.outline),
              ),
              child: Align(
                alignment: Alignment(0, verticalAlignY.clamp(-0.6, 0.9)),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.sm,
                    vertical: FiraSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    color: FiraPalette.oledBackground.withValues(
                      alpha: config.bgOpacity,
                    ),
                    borderRadius: BorderRadius.circular(FiraRadius.xs),
                  ),
                  child: Text(
                    l10n.subtitlePreviewSample,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: previewFontSize,
                      fontWeight:
                          config.bold ? FontWeight.w800 : FontWeight.w500,
                      color: config.colorPreset.color,
                      shadows: config.outlineWidth <= 0
                          ? null
                          : [
                              Shadow(
                                blurRadius: config.outlineWidth * 1.4,
                                color: FiraPalette.oledBackground,
                                offset: const Offset(0, 1),
                              ),
                              Shadow(
                                blurRadius: config.outlineWidth,
                                color: FiraPalette.oledBackground,
                                offset: const Offset(1, 0),
                              ),
                            ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: FiraSpacing.md),

            // Font size
            _SliderControlRow(
              label: l10n.subtitleFontSize,
              valueText: '${config.fontSize.round()}',
              value: config.fontSize,
              min: 24,
              max: 72,
              divisions: 48,
              onChanged: (v) => onChanged(config.copyWith(fontSize: v)),
            ),

            // Bold toggle
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.subtitleBold),
              value: config.bold,
              onChanged: (v) => onChanged(config.copyWith(bold: v)),
            ),

            // Color presets
            Text(
              l10n.subtitleColor,
              style: textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final preset in SubtitleColorPreset.values)
                  ChoiceChip(
                    avatar: CircleAvatar(
                      radius: 7,
                      backgroundColor: preset.color,
                    ),
                    label: Text(preset.label(zh)),
                    selected: config.colorPreset == preset,
                    onSelected: (_) =>
                        onChanged(config.copyWith(colorPreset: preset)),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),

            // Outline width
            _SliderControlRow(
              label: l10n.subtitleOutline,
              valueText: config.outlineWidth.toStringAsFixed(1),
              value: config.outlineWidth,
              min: 0,
              max: 5,
              divisions: 10,
              onChanged: (v) => onChanged(config.copyWith(outlineWidth: v)),
            ),

            // Background box opacity
            _SliderControlRow(
              label: l10n.subtitleBgOpacity,
              valueText: '${(config.bgOpacity * 100).round()}%',
              value: config.bgOpacity,
              min: 0,
              max: 0.8,
              divisions: 16,
              onChanged: (v) => onChanged(config.copyWith(bgOpacity: v)),
            ),

            // Vertical position
            _SliderControlRow(
              label: l10n.subtitleVerticalPos,
              valueText: '${config.verticalPos}%',
              value: config.verticalPos.toDouble(),
              min: 75,
              max: 100,
              divisions: 25,
              onChanged: (v) =>
                  onChanged(config.copyWith(verticalPos: v.round())),
            ),

            // Time offset (+/-0.1s)
            Row(
              children: [
                Expanded(child: Text(l10n.subtitleTimeOffset)),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => onChanged(
                    config.copyWith(timeOffsetSec: config.timeOffsetSec - 0.1),
                  ),
                  icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
                ),
                SizedBox(
                  width: 64,
                  child: Text(
                    offsetLabel,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => onChanged(
                    config.copyWith(timeOffsetSec: config.timeOffsetSec + 0.1),
                  ),
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                ),
                if (offsetMs != 0)
                  TextButton(
                    onPressed: () =>
                        onChanged(config.copyWith(timeOffsetSec: 0.0)),
                    child: const Text('0.0s'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SliderControlRow extends StatelessWidget {
  const _SliderControlRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 112,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
