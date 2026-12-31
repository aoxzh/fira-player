// 5-band Audio Equalizer (60Hz / 230Hz / 910Hz / 3.6kHz / 14kHz, -12..+12 dB),
// one-tap cinema presets, LGPL-safe libmpv `lavfi=[equalizer=...]` compiler,
// and Audio Drawer UI widgets (with 4-locale copy and passthrough pause notice).

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'player_cinema_drawers.dart';
import 'player_unified_drawer_copy.dart';

/// One-tap 5-band Audio Equalizer presets.
enum FiraAudioEqPreset {
  flat,
  cinema,
  dialogue,
  music,
  bassBoost,
}

/// Persisted 5-band parametric Audio Equalizer state (`-12.0` to `+12.0` dB).
@immutable
class FiraAudioEqState {
  const FiraAudioEqState({
    this.band60Hz = 0.0,
    this.band230Hz = 0.0,
    this.band910Hz = 0.0,
    this.band3600Hz = 0.0,
    this.band14000Hz = 0.0,
  });

  static const double minDb = -12.0;
  static const double maxDb = 12.0;
  static const List<int> bandFrequenciesHz = [60, 230, 910, 3600, 14000];
  static const List<String> bandLabels = [
    '60Hz',
    '230Hz',
    '910Hz',
    '3.6kHz',
    '14kHz',
  ];

  final double band60Hz;
  final double band230Hz;
  final double band910Hz;
  final double band3600Hz;
  final double band14000Hz;

  static double _clampDb(double db) {
    if (!db.isFinite) return 0.0;
    final clamped = db.clamp(minDb, maxDb).toDouble();
    return (clamped * 2).round() / 2.0;
  }

  /// Creates the canonical EQ curve for [preset].
  factory FiraAudioEqState.preset(FiraAudioEqPreset preset) => switch (preset) {
    FiraAudioEqPreset.flat => const FiraAudioEqState(),
    FiraAudioEqPreset.cinema => const FiraAudioEqState(
      band60Hz: 4.0,
      band230Hz: 2.0,
      band910Hz: 0.0,
      band3600Hz: 2.0,
      band14000Hz: 3.0,
    ),
    FiraAudioEqPreset.dialogue => const FiraAudioEqState(
      band60Hz: -3.0,
      band230Hz: -1.0,
      band910Hz: 4.0,
      band3600Hz: 5.0,
      band14000Hz: 1.0,
    ),
    FiraAudioEqPreset.music => const FiraAudioEqState(
      band60Hz: 3.0,
      band230Hz: 1.0,
      band910Hz: 0.0,
      band3600Hz: 2.0,
      band14000Hz: 4.0,
    ),
    FiraAudioEqPreset.bassBoost => const FiraAudioEqState(
      band60Hz: 6.0,
      band230Hz: 4.0,
      band910Hz: 1.0,
      band3600Hz: 0.0,
      band14000Hz: 0.0,
    ),
  };

  List<double> get bands => [
    _clampDb(band60Hz),
    _clampDb(band230Hz),
    _clampDb(band910Hz),
    _clampDb(band3600Hz),
    _clampDb(band14000Hz),
  ];

  bool get isFlat => bands.every((g) => g.abs() < 0.05);

  /// Returns the matching [FiraAudioEqPreset], or `null` for custom curves.
  FiraAudioEqPreset? get activePreset {
    final current = bands;
    for (final preset in FiraAudioEqPreset.values) {
      final ref = FiraAudioEqState.preset(preset).bands;
      var matched = true;
      for (var i = 0; i < current.length; i++) {
        if ((current[i] - ref[i]).abs() >= 0.05) {
          matched = false;
          break;
        }
      }
      if (matched) return preset;
    }
    return null;
  }

  FiraAudioEqState withBand(int index, double db) {
    final v = _clampDb(db);
    return switch (index) {
      0 => copyWith(band60Hz: v),
      1 => copyWith(band230Hz: v),
      2 => copyWith(band910Hz: v),
      3 => copyWith(band3600Hz: v),
      4 => copyWith(band14000Hz: v),
      _ => this,
    };
  }

  FiraAudioEqState copyWith({
    double? band60Hz,
    double? band230Hz,
    double? band910Hz,
    double? band3600Hz,
    double? band14000Hz,
  }) => FiraAudioEqState(
    band60Hz: _clampDb(band60Hz ?? this.band60Hz),
    band230Hz: _clampDb(band230Hz ?? this.band230Hz),
    band910Hz: _clampDb(band910Hz ?? this.band910Hz),
    band3600Hz: _clampDb(band3600Hz ?? this.band3600Hz),
    band14000Hz: _clampDb(band14000Hz ?? this.band14000Hz),
  );

  static String _formatGain(double db) {
    final rounded = (db * 10).round() / 10.0;
    if ((rounded - rounded.roundToDouble()).abs() < 0.05) {
      return rounded.round().toString();
    }
    return rounded.toStringAsFixed(1);
  }

  /// Compiles non-zero EQ bands into LGPL-safe FFmpeg `libavfilter`
  /// `equalizer=...` clauses (without the outer `lavfi=[...]` wrapper).
  List<String> toLavfiFilters() {
    final gains = bands;
    final out = <String>[];
    for (var i = 0; i < bandFrequenciesHz.length; i++) {
      final g = gains[i];
      if (g.abs() < 0.05) continue;
      final freq = bandFrequenciesHz[i];
      out.add('equalizer=f=$freq:width_type=o:width=1.4:g=${_formatGain(g)}');
    }
    return out;
  }

  /// Returns standalone `lavfi=[equalizer=...]` expression, or `''` when flat.
  String buildMpvLavfiFilter() {
    final parts = toLavfiFilters();
    if (parts.isEmpty) return '';
    return 'lavfi=[${parts.join(',')}]';
  }

  Map<String, dynamic> toJson() => {
    'band60Hz': _clampDb(band60Hz),
    'band230Hz': _clampDb(band230Hz),
    'band910Hz': _clampDb(band910Hz),
    'band3600Hz': _clampDb(band3600Hz),
    'band14000Hz': _clampDb(band14000Hz),
  };

  factory FiraAudioEqState.fromJson(Object? raw) {
    if (raw is! Map) return const FiraAudioEqState();
    double readBand(String key) {
      final v = raw[key];
      return v is num ? _clampDb(v.toDouble()) : 0.0;
    }

    return FiraAudioEqState(
      band60Hz: readBand('band60Hz'),
      band230Hz: readBand('band230Hz'),
      band910Hz: readBand('band910Hz'),
      band3600Hz: readBand('band3600Hz'),
      band14000Hz: readBand('band14000Hz'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FiraAudioEqState &&
      (other.band60Hz - band60Hz).abs() < 0.01 &&
      (other.band230Hz - band230Hz).abs() < 0.01 &&
      (other.band910Hz - band910Hz).abs() < 0.01 &&
      (other.band3600Hz - band3600Hz).abs() < 0.01 &&
      (other.band14000Hz - band14000Hz).abs() < 0.01;

  @override
  int get hashCode => Object.hash(
    (band60Hz * 10).round(),
    (band230Hz * 10).round(),
    (band910Hz * 10).round(),
    (band3600Hz * 10).round(),
    (band14000Hz * 10).round(),
  );
}

@immutable
class _AudioEqCopy {
  const _AudioEqCopy({
    required this.sectionTitle,
    required this.resetLabel,
    required this.customLabel,
    required this.flat,
    required this.cinema,
    required this.dialogue,
    required this.music,
    required this.bassBoost,
    required this.passthroughPauseNotice,
  });

  final String sectionTitle;
  final String resetLabel;
  final String customLabel;
  final String flat;
  final String cinema;
  final String dialogue;
  final String music;
  final String bassBoost;
  final String passthroughPauseNotice;

  static _AudioEqCopy of(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => const _AudioEqCopy(
        sectionTitle: '5 段音訊等化器 (EQ)',
        resetLabel: '重設',
        customLabel: '自訂',
        flat: '原聲',
        cinema: '劇院',
        dialogue: '人聲',
        music: '音樂',
        bassBoost: '重低音',
        passthroughPauseNotice: 'HDMI 源碼直通啟用時，音訊濾鏡、等化器與變調控制會自動暫停。',
      ),
      'zh' => const _AudioEqCopy(
        sectionTitle: '5 段音频均衡器 (EQ)',
        resetLabel: '重置',
        customLabel: '自定义',
        flat: '原声',
        cinema: '影院',
        dialogue: '人声',
        music: '音乐',
        bassBoost: '低音增强',
        passthroughPauseNotice: 'HDMI 源码直通开启时，音频 DSP 滤镜与均衡器会自动暂停。',
      ),
      'ja' => const _AudioEqCopy(
        sectionTitle: '5 バンドイコライザー (EQ)',
        resetLabel: 'リセット',
        customLabel: 'カスタム',
        flat: 'フラット',
        cinema: 'シネマ',
        dialogue: 'セリフ',
        music: '音楽',
        bassBoost: '重低音',
        passthroughPauseNotice: 'HDMI ビットストリーム出力中は、DSP フィルターと EQ が一時停止されます。',
      ),
      _ => const _AudioEqCopy(
        sectionTitle: '5-Band Equalizer (EQ)',
        resetLabel: 'Reset',
        customLabel: 'Custom',
        flat: 'Flat',
        cinema: 'Cinema',
        dialogue: 'Dialogue',
        music: 'Music',
        bassBoost: 'Bass Boost',
        passthroughPauseNotice:
            'DSP filters & Audio EQ pause while HDMI bitstream passthrough is active.',
      ),
    };
  }

  String presetLabel(FiraAudioEqPreset preset) => switch (preset) {
    FiraAudioEqPreset.flat => flat,
    FiraAudioEqPreset.cinema => cinema,
    FiraAudioEqPreset.dialogue => dialogue,
    FiraAudioEqPreset.music => music,
    FiraAudioEqPreset.bassBoost => bassBoost,
  };
}

/// Subtle Audio Drawer info pill shown when HDMI bitstream passthrough is active.
class AudioPassthroughDspNoticePill extends StatelessWidget {
  const AudioPassthroughDspNoticePill({super.key});

  @override
  Widget build(BuildContext context) {
    final copy = _AudioEqCopy.of(context);
    final colors = context.firaColors;
    return Container(
      key: const Key('drawer_audio_passthrough_dsp_notice'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: FiraSpacing.sm),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.flameGold.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(
          color: colors.flameGold.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.info_outline_rounded,
              size: 16,
              color: colors.flameGold,
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              copy.passthroughPauseNotice,
              style: TextStyle(
                color: colors.onSurface,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 5-Band Equalizer presets & sliders section for `AudioDrawerTab`.
class AudioEqualizerSection extends StatelessWidget {
  const AudioEqualizerSection({
    super.key,
    required this.audioEq,
    required this.onChanged,
    this.passthroughActive = false,
  });

  final FiraAudioEqState audioEq;
  final ValueChanged<FiraAudioEqState> onChanged;
  final bool passthroughActive;

  static String _formatDbLabel(double db) {
    final rounded = db.round();
    if (rounded == 0) return '0 dB';
    return '${rounded > 0 ? '+' : ''}$rounded dB';
  }

  @override
  Widget build(BuildContext context) {
    final copy = _AudioEqCopy.of(context);
    final colors = context.firaColors;
    final activePreset = audioEq.activePreset;
    final gains = audioEq.bands;

    return Opacity(
      opacity: passthroughActive ? 0.58 : 1.0,
      child: Column(
        key: const Key('drawer_audio_eq_section'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DrawerSectionTitle(
            copy.sectionTitle,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlayerTrackBadgePill(
                  label: activePreset != null
                      ? copy.presetLabel(activePreset)
                      : copy.customLabel,
                  tone: audioEq.isFlat
                      ? PlayerTrackBadgeTone.neutral
                      : PlayerTrackBadgeTone.gold,
                ),
                if (!audioEq.isFlat) ...[
                  const SizedBox(width: FiraSpacing.xs),
                  TextButton(
                    key: const Key('drawer_audio_eq_reset'),
                    onPressed: () => onChanged(const FiraAudioEqState()),
                    child: Text(copy.resetLabel),
                  ),
                ],
              ],
            ),
          ),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final preset in FiraAudioEqPreset.values)
                ChoiceChip(
                  key: Key('drawer_audio_eq_preset_${preset.name}'),
                  label: Text(copy.presetLabel(preset)),
                  selected: activePreset == preset,
                  onSelected: (_) => onChanged(FiraAudioEqState.preset(preset)),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          for (var i = 0; i < FiraAudioEqState.bandLabels.length; i++)
            Row(
              children: [
                SizedBox(
                  width: 46,
                  child: Text(
                    FiraAudioEqState.bandLabels[i],
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  child: FiraSlider(
                    sliderKey: Key('drawer_audio_eq_band_$i'),
                    value: gains[i].clamp(
                      FiraAudioEqState.minDb,
                      FiraAudioEqState.maxDb,
                    ),
                    min: FiraAudioEqState.minDb,
                    max: FiraAudioEqState.maxDb,
                    divisions: 24,
                    label: _formatDbLabel(gains[i]),
                    onChanged: (v) =>
                        onChanged(audioEq.withBand(i, v.roundToDouble())),
                  ),
                ),
                SizedBox(
                  width: 50,
                  child: Text(
                    _formatDbLabel(gains[i]),
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      color: gains[i].abs() >= 0.5
                          ? colors.flameGold
                          : colors.onSurfaceVariant,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
