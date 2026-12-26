// IINA / PotPlayer-grade live subtitle appearance customizer with local JSON
// persistence and libmpv property mapping (`sub-font`, `sub-font-size`, `sub-bold`,
// `sub-color`, `sub-border-size`, `sub-shadow-offset`, `sub-back-color`,
// `sub-pos`, `sub-ass-override`).
//
// Per-file subtitle delay (`sub-delay`) is intentionally NOT stored in global
// subtitle style JSON — it belongs strictly to per-item track preferences.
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
import '../../widgets/fira_adaptive_sheet.dart';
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

  String localizedLabel(AppLocalizations l10n) => switch (this) {
    SubtitleColorPreset.white => l10n.subtitleColorWhite,
    SubtitleColorPreset.warmYellow => l10n.subtitleColorWarmYellow,
    SubtitleColorPreset.cyan => l10n.subtitleColorCyan,
    SubtitleColorPreset.amber => l10n.subtitleColorAmber,
  };
}

String _channelHex(double unit) =>
    (unit * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();

/// Formats a Flutter [Color] into libmpv `#AARRGGBB` (or `#RRGGBB`) syntax,
/// optionally dimming RGB luminance for HDR/DV viewing (`luminance` in `0.5..1.0`).
String formatMpvColor(
  Color color, {
  double? opacityOverride,
  double luminance = 1.0,
}) {
  final lum = luminance.isFinite ? luminance.clamp(0.5, 1.0) : 1.0;
  final r = _channelHex((color.r * lum).clamp(0.0, 1.0));
  final g = _channelHex((color.g * lum).clamp(0.0, 1.0));
  final b = _channelHex((color.b * lum).clamp(0.0, 1.0));
  if (opacityOverride == null) {
    return '#$r$g$b';
  }
  final a = _channelHex(opacityOverride.clamp(0.0, 1.0));
  return '#$a$r$g$b';
}

/// ASS/SSA subtitle style override mode (`sub-ass-override`).
enum SubtitleAssOverrideMode {
  no,
  scale,
  force,
}

extension SubtitleAssOverrideModeX on SubtitleAssOverrideMode {
  String get mpvValue => name;

  String localizedLabel(AppLocalizations l10n) => switch (this) {
    SubtitleAssOverrideMode.no => l10n.subtitleAssOverrideNo,
    SubtitleAssOverrideMode.scale => l10n.subtitleAssOverrideScale,
    SubtitleAssOverrideMode.force => l10n.subtitleAssOverrideForce,
  };
}

/// Immutable subtitle appearance configuration (unified across all player entry points).
@immutable
class SubtitleStyleConfig {
  const SubtitleStyleConfig({
    this.fontFamily = '',
    this.fontSize = defaultFontSize,
    this.subScale = defaultSubScale,
    this.bold = false,
    this.colorPreset = SubtitleColorPreset.white,
    this.luminance = defaultLuminance,
    this.outlineWidth = 2.5,
    this.shadowOffset = 0.0,
    this.bgOpacity = 0.0,
    this.verticalPos = 95,
    this.assOverride = SubtitleAssOverrideMode.no,
  });

  /// Calibrated libmpv 720p virtual base font size (prevents oversized screen-filling subtitles).
  static const double defaultFontSize = 38.0;
  static const double minFontSize = 20.0;
  static const double maxFontSize = 64.0;

  /// Safe libmpv `sub-scale` bounds (prevents runaway magnification).
  static const double defaultSubScale = 1.0;
  static const double minSubScale = 0.5;
  static const double maxSubScale = 1.8;

  /// HDR subtitle luminance dimming bounds (`0.5` = 50%, `1.0` = 100% peak).
  static const double defaultLuminance = 1.0;
  static const double minLuminance = 0.5;
  static const double maxLuminance = 1.0;

  /// Ceiling on `sub-font-size * sub-scale` so font size and scale never compound
  /// into giant text that occupies the entire viewport.
  static const double maxEffectiveFontSize = 68.0;

  static const List<String> fontFamilyPresets = [
    '',
    'Noto Sans CJK SC',
    'Microsoft YaHei',
    'PingFang SC',
    'Roboto',
    'sans-serif',
  ];

  /// Optional subtitle font family (`''` uses system/mpv default).
  final String fontFamily;

  /// Font size (`20`–`64`, calibrated in libmpv's 720p virtual coordinate space).
  final double fontSize;

  /// Live libmpv subtitle scale multiplier (`0.5`–`1.8`, mapped to `sub-scale`).
  final double subScale;
  final bool bold;
  final SubtitleColorPreset colorPreset;

  /// HDR subtitle brightness/luminance multiplier (`0.5`–`1.0`) to avoid peak-nit glare on HDR/OLED screens.
  final double luminance;

  /// Returns [colorPreset.color] scaled by [luminance] for live preview and rendering.
  Color get effectiveTextColor {
    final base = colorPreset.color;
    final lum = _sanitizeDouble(
      luminance,
      defaultLuminance,
      minLuminance,
      maxLuminance,
    );
    if ((lum - 1.0).abs() < 0.001) return base;
    return Color.from(
      alpha: base.a,
      red: (base.r * lum).clamp(0.0, 1.0),
      green: (base.g * lum).clamp(0.0, 1.0),
      blue: (base.b * lum).clamp(0.0, 1.0),
    );
  }

  /// Outline width (`0`–`5`).
  final double outlineWidth;

  /// Drop shadow offset (`0`–`5`, mapped to `sub-shadow-offset`).
  final double shadowOffset;

  /// Background box opacity (`0.0`–`0.8`).
  final double bgOpacity;

  /// Vertical position percent (`75`–`100`).
  final int verticalPos;

  /// ASS/SSA style override policy (`sub-ass-override`: `no` / `scale` / `force`).
  final SubtitleAssOverrideMode assOverride;

  static double _sanitizeDouble(
    Object? raw,
    double fallback,
    double min,
    double max,
  ) {
    if (raw is! num) return fallback;
    final value = raw.toDouble();
    if (!value.isFinite) return fallback;
    return value.clamp(min, max).toDouble();
  }

  static int _sanitizeInt(Object? raw, int fallback, int min, int max) {
    if (raw is! num) return fallback;
    final value = raw.toDouble();
    if (!value.isFinite) return fallback;
    return value.round().clamp(min, max);
  }

  /// Returns a sanitized copy with every numeric field clamped to safe visible bounds.
  SubtitleStyleConfig sanitized() => SubtitleStyleConfig(
    fontFamily: fontFamily.trim(),
    fontSize: _sanitizeDouble(fontSize, defaultFontSize, minFontSize, maxFontSize),
    subScale: _sanitizeDouble(subScale, defaultSubScale, minSubScale, maxSubScale),
    bold: bold,
    colorPreset: colorPreset,
    luminance: _sanitizeDouble(luminance, defaultLuminance, minLuminance, maxLuminance),
    outlineWidth: _sanitizeDouble(outlineWidth, 2.5, 0.0, 5.0),
    shadowOffset: _sanitizeDouble(shadowOffset, 0.0, 0.0, 5.0),
    bgOpacity: _sanitizeDouble(bgOpacity, 0.0, 0.0, 0.8),
    verticalPos: verticalPos.clamp(75, 100),
    assOverride: assOverride,
  );

  SubtitleStyleConfig copyWith({
    String? fontFamily,
    double? fontSize,
    double? subScale,
    bool? bold,
    SubtitleColorPreset? colorPreset,
    double? luminance,
    double? outlineWidth,
    double? shadowOffset,
    double? bgOpacity,
    int? verticalPos,
    SubtitleAssOverrideMode? assOverride,
  }) => SubtitleStyleConfig(
    fontFamily: (fontFamily ?? this.fontFamily).trim(),
    fontSize: _sanitizeDouble(
      fontSize ?? this.fontSize,
      defaultFontSize,
      minFontSize,
      maxFontSize,
    ),
    subScale: _sanitizeDouble(
      subScale ?? this.subScale,
      defaultSubScale,
      minSubScale,
      maxSubScale,
    ),
    bold: bold ?? this.bold,
    colorPreset: colorPreset ?? this.colorPreset,
    luminance: _sanitizeDouble(
      luminance ?? this.luminance,
      defaultLuminance,
      minLuminance,
      maxLuminance,
    ),
    outlineWidth: _sanitizeDouble(outlineWidth ?? this.outlineWidth, 2.5, 0.0, 5.0),
    shadowOffset: _sanitizeDouble(shadowOffset ?? this.shadowOffset, 0.0, 0.0, 5.0),
    bgOpacity: _sanitizeDouble(bgOpacity ?? this.bgOpacity, 0.0, 0.0, 0.8),
    verticalPos: (verticalPos ?? this.verticalPos).clamp(75, 100),
    assOverride: assOverride ?? this.assOverride,
  );

  /// Maps configuration to exact libmpv property key/values.
  ///
  /// - Omits `sub-font` when [fontFamily] is empty so platform fallbacks stay intact.
  /// - Decouples `sub-font-size` and `sub-scale` via [maxEffectiveFontSize] so combined
  ///   scaling NEVER blows up plain-text subtitles to fill the screen.
  /// - Sets `sub-scale-by-window=yes`, `sub-ass-scale-with-window=no`, `sub-scale-signs=no`,
  ///   `sub-use-margins=yes`, and (optionally) `sub-visibility=yes`.
  Map<String, String> toMpvProperties({bool includeVisibility = true}) {
    final safeFontSize = _sanitizeDouble(
      fontSize,
      defaultFontSize,
      minFontSize,
      maxFontSize,
    );
    final safeScale = _sanitizeDouble(
      subScale,
      defaultSubScale,
      minSubScale,
      maxSubScale,
    );
    final effectiveSize = (safeFontSize * safeScale).clamp(
      16.0,
      maxEffectiveFontSize,
    );
    final calibratedFontSize = (effectiveSize / safeScale).round().clamp(
      16,
      maxFontSize.round(),
    );
    final safeOutline = _sanitizeDouble(outlineWidth, 2.5, 0.0, 5.0);
    final safeShadow = _sanitizeDouble(shadowOffset, 0.0, 0.0, 5.0);
    final safeBg = _sanitizeDouble(bgOpacity, 0.0, 0.0, 0.8);
    final safeLum = _sanitizeDouble(
      luminance,
      defaultLuminance,
      minLuminance,
      maxLuminance,
    );
    final safePos = verticalPos.clamp(75, 100);

    return {
      if (fontFamily.trim().isNotEmpty) 'sub-font': fontFamily.trim(),
      'sub-font-size': calibratedFontSize.toString(),
      'sub-scale': safeScale.toStringAsFixed(2),
      'sub-scale-by-window': 'yes',
      'sub-ass-scale-with-window': 'no',
      'sub-scale-signs': 'no',
      'sub-use-margins': 'yes',
      'sub-bold': bold ? 'yes' : 'no',
      'sub-color': formatMpvColor(colorPreset.color, luminance: safeLum),
      'sub-border-size': safeOutline.toStringAsFixed(1),
      'sub-shadow-offset': safeShadow.toStringAsFixed(1),
      'sub-back-color': formatMpvColor(
        FiraPalette.oledBackground,
        opacityOverride: safeBg,
      ),
      'sub-pos': safePos.toString(),
      'sub-ass-override': assOverride.mpvValue,
      if (includeVisibility) 'sub-visibility': 'yes',
    };
  }

  /// Applies this configuration live to libmpv via [MpvProControls].
  Future<void> applyToPlayer(Player player, {bool ensureVisible = true}) =>
      MpvProControls.applySubtitleProperties(
        player,
        toMpvProperties(includeVisibility: ensureVisible),
      );

  Map<String, dynamic> toJson() => {
    'fontFamily': fontFamily,
    'fontSize': fontSize,
    'subScale': subScale,
    'bold': bold,
    'colorPreset': colorPreset.name,
    'luminance': luminance,
    'outlineWidth': outlineWidth,
    'shadowOffset': shadowOffset,
    'bgOpacity': bgOpacity,
    'verticalPos': verticalPos,
    'assOverride': assOverride.name,
  };

  factory SubtitleStyleConfig.fromJson(Map<String, dynamic> json) {
    final presetName = (json['colorPreset'] ?? '').toString();
    final preset = SubtitleColorPreset.values
            .where((p) => p.name == presetName)
            .firstOrNull ??
        SubtitleColorPreset.white;
    final assName = (json['assOverride'] ?? '').toString();
    final assMode = SubtitleAssOverrideMode.values
            .where((m) => m.name == assName)
            .firstOrNull ??
        SubtitleAssOverrideMode.no;
    return SubtitleStyleConfig(
      fontFamily: (json['fontFamily'] is String)
          ? (json['fontFamily'] as String).trim()
          : '',
      fontSize: _sanitizeDouble(
        json['fontSize'],
        defaultFontSize,
        minFontSize,
        maxFontSize,
      ),
      subScale: _sanitizeDouble(
        json['subScale'],
        defaultSubScale,
        minSubScale,
        maxSubScale,
      ),
      bold: json['bold'] == true,
      colorPreset: preset,
      luminance: _sanitizeDouble(
        json['luminance'],
        defaultLuminance,
        minLuminance,
        maxLuminance,
      ),
      outlineWidth: _sanitizeDouble(json['outlineWidth'], 2.5, 0.0, 5.0),
      shadowOffset: _sanitizeDouble(json['shadowOffset'], 0.0, 0.0, 5.0),
      bgOpacity: _sanitizeDouble(json['bgOpacity'], 0.0, 0.0, 0.8),
      verticalPos: _sanitizeInt(json['verticalPos'], 95, 75, 100),
      assOverride: assMode,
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
  Future<SubtitleStyleConfig>? _hydrateFuture;

  @override
  SubtitleStyleConfig build() {
    _hydrateFuture ??= _hydrate();
    return const SubtitleStyleConfig();
  }

  /// Ensures persisted subtitle style JSON is loaded before applying on video open.
  Future<SubtitleStyleConfig> ensureLoaded() => _hydrateFuture ??= _hydrate();

  Future<SubtitleStyleConfig> _hydrate() async {
    final loaded = await ref.read(subtitleStyleStoreProvider).load();
    state = loaded;
    return loaded;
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
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (_) => Material(
      type: MaterialType.transparency,
      child: Consumer(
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
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final previewFontSize = (config.fontSize * 0.42).clamp(11.0, 30.0);
    final verticalAlignY = ((config.verticalPos - 75) / 25.0) * 1.4 - 0.5;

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
                      fontFamily: config.fontFamily.isEmpty ? null : config.fontFamily,
                      fontSize: previewFontSize,
                      fontWeight:
                          config.bold ? FontWeight.w800 : FontWeight.w500,
                      color: config.effectiveTextColor,
                      shadows: (config.outlineWidth <= 0 && config.shadowOffset <= 0)
                          ? null
                          : [
                              if (config.outlineWidth > 0) ...[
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
                              if (config.shadowOffset > 0)
                                Shadow(
                                  blurRadius: config.shadowOffset * 1.2,
                                  color: FiraPalette.oledBackground.withValues(alpha: 0.9),
                                  offset: Offset(
                                    config.shadowOffset,
                                    config.shadowOffset,
                                  ),
                                ),
                            ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: FiraSpacing.md),

            // Font family selector (`sub-font`)
            Text(
              l10n.subtitleFontFamilyLabel,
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
                for (final font in SubtitleStyleConfig.fontFamilyPresets)
                  ChoiceChip(
                    key: Key('subtitle_font_${font.isEmpty ? "default" : font}'),
                    label: Text(font.isEmpty ? l10n.subtitleFontDefault : font),
                    selected: config.fontFamily == font,
                    onSelected: (_) =>
                        onChanged(config.copyWith(fontFamily: font)),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),

            // Font size
            _SliderControlRow(
              label: l10n.subtitleFontSize,
              valueText: '${config.fontSize.round()}',
              value: config.fontSize.clamp(
                SubtitleStyleConfig.minFontSize,
                SubtitleStyleConfig.maxFontSize,
              ),
              min: SubtitleStyleConfig.minFontSize,
              max: SubtitleStyleConfig.maxFontSize,
              divisions: 44,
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
                    label: Text(preset.localizedLabel(l10n)),
                    selected: config.colorPreset == preset,
                    onSelected: (_) =>
                        onChanged(config.copyWith(colorPreset: preset)),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),

            // HDR subtitle luminance dimming (`sub-color` 50%–100%)
            _SliderControlRow(
              sliderKey: const Key('subtitle_luminance_slider'),
              label: _hdrLuminanceLabel(Localizations.localeOf(context)),
              valueText: '${(config.luminance * 100).round()}%',
              value: config.luminance.clamp(
                SubtitleStyleConfig.minLuminance,
                SubtitleStyleConfig.maxLuminance,
              ),
              min: SubtitleStyleConfig.minLuminance,
              max: SubtitleStyleConfig.maxLuminance,
              divisions: 10,
              onChanged: (v) => onChanged(
                config.copyWith(luminance: (v * 20).round() / 20.0),
              ),
            ),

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

            // Shadow offset (`sub-shadow-offset`)
            _SliderControlRow(
              label: l10n.subtitleShadowOffset,
              valueText: config.shadowOffset.toStringAsFixed(1),
              value: config.shadowOffset,
              min: 0,
              max: 5,
              divisions: 10,
              onChanged: (v) => onChanged(config.copyWith(shadowOffset: v)),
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
            const SizedBox(height: FiraSpacing.xs),

            // ASS style override (`sub-ass-override`)
            Text(
              l10n.subtitleAssOverrideLabel,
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
                for (final mode in SubtitleAssOverrideMode.values)
                  ChoiceChip(
                    key: Key('subtitle_ass_override_${mode.name}'),
                    label: Text(mode.localizedLabel(l10n)),
                    selected: config.assOverride == mode,
                    onSelected: (_) =>
                        onChanged(config.copyWith(assOverride: mode)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _hdrLuminanceLabel(Locale locale) {
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => 'HDR 字幕亮度',
    'zh' => 'HDR 字幕亮度',
    'ja' => 'HDR 字幕輝度',
    _ => 'HDR Luminance',
  };
}

class _SliderControlRow extends StatelessWidget {
  const _SliderControlRow({
    this.sliderKey,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final Key? sliderKey;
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
            key: sliderKey,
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
