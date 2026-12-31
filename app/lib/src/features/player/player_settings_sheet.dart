// 播放器内实时画质 / 4K HDR / 硬件解码 / 同步微调快捷抽屉。

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'anime4k_shaders.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'subtitle_style_sheet.dart';

/// 判断当前引擎配置是否处于最高硬件画质预设（HW Auto + Cinema + HDR BT.2446a + Bright + >=128MiB + Deband + AFR）。
bool isMaxQualityEnginePreset(PlayerEngineSettings s) =>
    s.hwdecMode == FiraHwdecMode.auto &&
    s.renderProfile == FiraRenderProfile.cinema &&
    s.hdrToneMapping == FiraHdrToneMapping.bt2446a &&
    s.hdrBrightnessPreset == FiraHdrBrightnessPreset.bright &&
    s.bufferSizeMb >= 128 &&
    s.deband &&
    s.autoFrameRateMatching;

/// 一键恢复最高硬件画质预设（保留用户语言、音频直通与自定义 mpv.conf 等个性化配置）。
PlayerEngineSettings buildMaxQualityEnginePreset(PlayerEngineSettings base) =>
    base.copyWith(
      hwdecMode: FiraHwdecMode.auto,
      renderProfile: FiraRenderProfile.cinema,
      hdrToneMapping: FiraHdrToneMapping.bt2446a,
      hdrBrightnessPreset: FiraHdrBrightnessPreset.bright,
      bufferSizeMb: base.bufferSizeMb < 128 ? 128 : base.bufferSizeMb,
      deband: true,
      autoFrameRateMatching: true,
    );

/// 播放器内实时画质与解码设置面板（无需退出播放即可切换 HDR 映射、硬解、Anime4K 与渲染档位）。
class PlayerSettingsSheet extends StatelessWidget {
  const PlayerSettingsSheet({
    super.key,
    required this.settings,
    required this.videoFit,
    required this.audioDelaySec,
    required this.subDelaySec,
    this.shaderPreset = FiraShaderPreset.off,
    this.shaderOnlySub4k = true,
    this.videoEq = const FiraVideoEqState(),
    this.videoZoom = 1.0,
    required this.onSettingsChanged,
    required this.onVideoFitChanged,
    required this.onAudioDelayChanged,
    required this.onSubDelayChanged,
    this.onShaderPresetChanged,
    this.onShaderOnlySub4kChanged,
    this.onImportCustomShader,
    this.onVideoEqChanged,
    this.onResetZoom,
    this.onOpenSubtitleStyle,
    this.onStepFrame,
  });

  final PlayerEngineSettings settings;
  final FiraVideoFit videoFit;
  final double audioDelaySec;
  final double subDelaySec;
  final FiraShaderPreset shaderPreset;
  final bool shaderOnlySub4k;
  final FiraVideoEqState videoEq;
  final double videoZoom;
  final ValueChanged<PlayerEngineSettings> onSettingsChanged;
  final ValueChanged<FiraVideoFit> onVideoFitChanged;
  final ValueChanged<double> onAudioDelayChanged;
  final ValueChanged<double> onSubDelayChanged;
  final ValueChanged<FiraShaderPreset>? onShaderPresetChanged;
  final ValueChanged<bool>? onShaderOnlySub4kChanged;
  final ValueChanged<String>? onImportCustomShader;
  final ValueChanged<FiraVideoEqState>? onVideoEqChanged;
  final VoidCallback? onResetZoom;
  final VoidCallback? onOpenSubtitleStyle;
  final ValueChanged<bool>? onStepFrame;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;

    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.sm,
          FiraSpacing.lg,
          FiraSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colors.cinemaCyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(FiraRadius.control),
                    border: Border.all(
                      color: colors.cinemaCyan.withValues(alpha: 0.28),
                      width: 0.75,
                    ),
                  ),
                  child: Icon(
                    Icons.tune_rounded,
                    color: colors.cinemaCyan,
                    size: 18,
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm + 2),
                Expanded(
                  child: Text(
                    l10n.playerSettingsTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (Navigator.of(context).canPop())
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _EngineActiveStatusStrip(
              settings: settings,
              zh: zh,
              onRestoreMaxQuality: () =>
                  onSettingsChanged(buildMaxQualityEnginePreset(settings)),
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(l10n.engineHwdecLabel),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraHwdecMode.values)
                  ChoiceChip(
                    label: Text(hwdecLabel(mode, l10n)),
                    selected: settings.hwdecMode == mode,
                    onSelected: (_) =>
                        onSettingsChanged(settings.copyWith(hwdecMode: mode)),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(l10n.engineRenderProfileLabel),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final profile in FiraRenderProfile.values)
                  ChoiceChip(
                    label: Text(renderProfileLabel(profile, l10n)),
                    selected: settings.renderProfile == profile,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(renderProfile: profile),
                    ),
                  ),
              ],
            ),
            _SectionLabel(l10n.enginePlaybackBackendLabel),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final backend in FiraPlaybackBackendMode.values)
                  ChoiceChip(
                    label: Text(playbackBackendLabel(backend, l10n)),
                    selected: settings.playbackBackendMode == backend,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(playbackBackendMode: backend),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              l10n.enginePlaybackBackendHint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),

            if (!kIsWeb && Platform.isAndroid) ...[
              const SizedBox(height: FiraSpacing.md),
              _SectionLabel(l10n.playerSettingsAndroidRendererReopen),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final renderer in FiraAndroidVideoRenderer.values)
                    ChoiceChip(
                      label: Text(androidRendererLabel(renderer, l10n)),
                      selected: settings.androidVideoRenderer == renderer,
                      onSelected: (_) => onSettingsChanged(
                        settings.copyWith(androidVideoRenderer: renderer),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(l10n.engineHdrToneMappingLabel),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final tm in FiraHdrToneMapping.values)
                  ChoiceChip(
                    label: Text(hdrToneMappingLabel(tm, l10n)),
                    selected: settings.hdrToneMapping == tm,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(hdrToneMapping: tm),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(l10n.engineHdrBrightnessLabel),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final preset in FiraHdrBrightnessPreset.values)
                  ChoiceChip(
                    label: Text(hdrBrightnessLabel(preset, l10n)),
                    selected: settings.hdrBrightnessPreset == preset,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(hdrBrightnessPreset: preset),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(l10n.enginePassthroughLabel),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraAudioPassthroughMode.values)
                  ChoiceChip(
                    label: Text(audioPassthroughLabel(mode, l10n)),
                    selected: settings.effectiveAudioPassthroughMode == mode,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(audioPassthroughMode: mode),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(l10n.playerSettingsAspectFit),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final fit in FiraVideoFit.values)
                  ChoiceChip(
                    label: Text(videoFitLabel(fit, l10n)),
                    selected: videoFit == fit,
                    onSelected: (_) => onVideoFitChanged(fit),
                  ),
                if ((videoZoom - 1.0).abs() > 0.02 && onResetZoom != null)
                  ActionChip(
                    key: const Key('settings_reset_zoom_chip'),
                    avatar: const Icon(Icons.zoom_out_map_rounded, size: 16),
                    label: Text(
                      l10n.playerSettingsResetZoom((videoZoom * 100).round()),
                    ),
                    onPressed: onResetZoom,
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(l10n.playerSettingsAspectRatio),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final ratio in FiraAspectRatioPreset.values)
                  ChoiceChip(
                    label: Text(aspectRatioLabel(ratio, l10n)),
                    selected: settings.aspectRatio == ratio,
                    onSelected: (_) {
                      onSettingsChanged(settings.copyWith(aspectRatio: ratio));
                      if (ratio == FiraAspectRatioPreset.fill) {
                        onVideoFitChanged(FiraVideoFit.fill);
                      } else if (videoFit == FiraVideoFit.fill) {
                        onVideoFitChanged(FiraVideoFit.contain);
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(l10n.engineDeinterlaceLabel),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraDeinterlaceMode.values)
                  ChoiceChip(
                    label: Text(deinterlaceLabel(mode, l10n)),
                    selected: settings.deinterlaceMode == mode,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(deinterlaceMode: mode),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.engineDebandTitle),
              value: settings.deband,
              onChanged: (v) =>
                  onSettingsChanged(settings.copyWith(deband: v)),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.engineLoudnormTitle),
              value: settings.audioLoudnorm,
              onChanged: (v) =>
                  onSettingsChanged(settings.copyWith(audioLoudnorm: v)),
            ),
            if (onStepFrame != null) ...[
              const SizedBox(height: FiraSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('osd_frame_step_back_btn'),
                      onPressed: () => onStepFrame!(false),
                      icon: const Icon(Icons.skip_previous_rounded, size: 18),
                      label: Text(l10n.playerSettingsPrevFrame),
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('osd_frame_step_fwd_btn'),
                      onPressed: () => onStepFrame!(true),
                      icon: const Icon(Icons.skip_next_rounded, size: 18),
                      label: Text(l10n.playerSettingsNextFrame),
                    ),
                  ),
                ],
              ),
            ],
            if (onShaderPresetChanged != null) ...[
              const SizedBox(height: FiraSpacing.md),
              _SectionLabel(l10n.playerSettingsShadersLabel),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final preset in FiraShaderPreset.values)
                    ChoiceChip(
                      label: Text(shaderPresetLabel(preset, zh)),
                      selected: shaderPreset == preset,
                      onSelected: (_) => onShaderPresetChanged!(preset),
                    ),
                  if (onImportCustomShader != null)
                    ActionChip(
                      avatar: const Icon(Icons.file_open_outlined, size: 16),
                      label: Text(l10n.playerSettingsCustomGlsl),
                      onPressed: () async {
                        final picked = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: const ['glsl'],
                        );
                        final p = picked.isEmpty ? null : picked.first.path;
                        if (p != null) onImportCustomShader!(p);
                      },
                    ),
                ],
              ),
              if (onShaderOnlySub4kChanged != null)
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.playerSettingsShaderBypass4k),
                  value: shaderOnlySub4k,
                  onChanged: onShaderOnlySub4kChanged,
                ),
            ],
            if (onVideoEqChanged != null) ...[
              const SizedBox(height: FiraSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _SectionLabel(l10n.playerSettingsPictureEq),
                  ),
                  if (!videoEq.isDefault)
                    TextButton.icon(
                      key: const Key('video_eq_reset_btn'),
                      onPressed: () =>
                          onVideoEqChanged!(const FiraVideoEqState()),
                      icon: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: Text(l10n.homeCustomizeReset),
                    ),
                ],
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_brightness_slider'),
                label: l10n.playerSettingsBrightness,
                value: videoEq.brightness,
                onChanged: (v) =>
                    onVideoEqChanged!(videoEq.copyWith(brightness: v)),
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_contrast_slider'),
                label: l10n.playerSettingsContrast,
                value: videoEq.contrast,
                onChanged: (v) =>
                    onVideoEqChanged!(videoEq.copyWith(contrast: v)),
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_saturation_slider'),
                label: l10n.playerSettingsSaturation,
                value: videoEq.saturation,
                onChanged: (v) =>
                    onVideoEqChanged!(videoEq.copyWith(saturation: v)),
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_gamma_slider'),
                label: l10n.playerSettingsGamma,
                value: videoEq.gamma,
                onChanged: (v) =>
                    onVideoEqChanged!(videoEq.copyWith(gamma: v)),
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_hue_slider'),
                label: l10n.playerSettingsHue,
                value: videoEq.hue,
                onChanged: (v) => onVideoEqChanged!(videoEq.copyWith(hue: v)),
              ),
            ],
            const SizedBox(height: FiraSpacing.md),

            _DelayRow(
              icon: Icons.audiotrack_rounded,
              label: l10n.playerSettingsAudioSync,
              valueSec: audioDelaySec,
              stepSec: 0.05,
              onChanged: onAudioDelayChanged,
            ),
            const SizedBox(height: FiraSpacing.xs),
            _DelayRow(
              icon: Icons.subtitles_rounded,
              label: l10n.playerSettingsSubtitleSync,
              valueSec: subDelaySec,
              stepSec: 0.1,
              onChanged: onSubDelayChanged,
            ),
            if (onOpenSubtitleStyle != null) ...[
              const SizedBox(height: FiraSpacing.md),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    onOpenSubtitleStyle!();
                  },
                  icon: const Icon(Icons.text_fields_rounded, size: 18),
                  label: Text(l10n.playerSettingsCustomizeSubtitle),
                ),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }
}

class _EngineActiveStatusStrip extends StatelessWidget {
  const _EngineActiveStatusStrip({
    required this.settings,
    required this.zh,
    required this.onRestoreMaxQuality,
  });

  final PlayerEngineSettings settings;
  final bool zh;
  final VoidCallback onRestoreMaxQuality;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isMax = isMaxQualityEnginePreset(settings);
    final hwPill = switch (settings.hwdecMode) {
      FiraHwdecMode.auto => 'HW Auto',
      FiraHwdecMode.gpuCopy => 'HW Copy',
      FiraHwdecMode.gpuDirect => 'HW Direct',
      FiraHwdecMode.software => 'SW CPU',
    };
    final profilePill = switch (settings.renderProfile) {
      FiraRenderProfile.cinema => 'Cinema',
      FiraRenderProfile.balanced => 'Balanced',
      FiraRenderProfile.smooth => 'Smooth',
    };
    final hdrPill = switch (settings.hdrToneMapping) {
      FiraHdrToneMapping.bt2446a => 'HDR BT.2446a',
      FiraHdrToneMapping.spline => 'HDR Spline',
      FiraHdrToneMapping.hable => 'HDR Hable',
      FiraHdrToneMapping.reinhard => 'HDR Reinhard',
      FiraHdrToneMapping.mobius => 'HDR Mobius',
      FiraHdrToneMapping.passthrough => 'HDR Direct',
    };
    final bufferPill = '${settings.bufferSizeMb} MiB';
    final afrPill = settings.autoFrameRateMatching ? 'AFR' : 'AFR Off';

    return FiraGlassSurface(
      key: const Key('settings_engine_status_strip'),
      tier: FiraGlassTier.bar,
      enableDesktopBlur: false,
      showSpecularRim: true,
      tintColor: colors.surfaceVariant,
      opacity: 0.72,
      borderRadius: BorderRadius.circular(FiraRadius.card),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isMax ? Icons.verified_rounded : Icons.memory_rounded,
                size: 15,
                color: isMax ? colors.cinemaCyan : colors.flameGold,
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
              Expanded(
                child: Text(
                  zh ? '当前引擎画质状态' : 'Active Engine Status',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (isMax)
                PlayerTrackBadgePill(
                  key: const Key('settings_max_quality_active_badge'),
                  label: zh ? '最高画质' : 'Max Quality',
                  tone: PlayerTrackBadgeTone.cyan,
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              PlayerTrackBadgePill(
                label: hwPill,
                tone: settings.hwdecMode == FiraHwdecMode.software
                    ? PlayerTrackBadgeTone.neutral
                    : PlayerTrackBadgeTone.cyan,
              ),
              PlayerTrackBadgePill(
                label: profilePill,
                tone: settings.renderProfile == FiraRenderProfile.cinema
                    ? PlayerTrackBadgeTone.gold
                    : PlayerTrackBadgeTone.neutral,
              ),
              PlayerTrackBadgePill(
                label: hdrPill,
                tone: settings.hdrToneMapping == FiraHdrToneMapping.bt2446a
                    ? PlayerTrackBadgeTone.gold
                    : PlayerTrackBadgeTone.neutral,
              ),
              PlayerTrackBadgePill(
                label: bufferPill,
                tone: settings.bufferSizeMb >= 128
                    ? PlayerTrackBadgeTone.accent
                    : PlayerTrackBadgeTone.neutral,
              ),
              PlayerTrackBadgePill(
                label: afrPill,
                tone: settings.autoFrameRateMatching
                    ? PlayerTrackBadgeTone.cyan
                    : PlayerTrackBadgeTone.neutral,
              ),
              if (settings.deband)
                const PlayerTrackBadgePill(
                  label: 'Deband',
                  tone: PlayerTrackBadgeTone.neutral,
                ),
            ],
          ),
          if (!isMax) ...[
            const SizedBox(height: FiraSpacing.sm + 2),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                key: const Key('settings_max_quality_restore_btn'),
                onPressed: onRestoreMaxQuality,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.xs + 2,
                  ),
                ),
                icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                label: Text(
                  zh ? '一键恢复最高画质预设' : 'Max Quality Preset',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: context.firaColors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _VideoEqSliderRow extends StatelessWidget {
  const _VideoEqSliderRow({
    required this.sliderKey,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final Key sliderKey;
  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = value > 0 ? '+$value' : '$value';
    return Row(
      children: [
        SizedBox(
          width: 84,
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        Expanded(
          child: FiraSlider(
            sliderKey: sliderKey,
            value: value.toDouble().clamp(-100.0, 100.0),
            min: -100,
            max: 100,
            divisions: 40,
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            text,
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

class _DelayRow extends StatelessWidget {
  const _DelayRow({
    required this.icon,
    required this.label,
    required this.valueSec,
    required this.stepSec,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final double valueSec;
  final double stepSec;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final ms = (valueSec * 1000).round();
    final formatted = ms == 0 ? '0 ms' : '${ms > 0 ? '+' : ''}$ms ms';
    return Row(
      children: [
        Icon(icon, size: 18, color: context.firaColors.onSurfaceVariant),
        const SizedBox(width: FiraSpacing.sm),
        Expanded(child: Text(label)),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => onChanged(valueSec - stepSec),
          icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
        ),
        SizedBox(
          width: 72,
          child: Text(
            formatted,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => onChanged(valueSec + stepSec),
          icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
        ),
        if (ms != 0)
          TextButton(
            onPressed: () => onChanged(0),
            child: const Text('0'),
          ),
      ],
    );
  }
}

String hwdecLabel(FiraHwdecMode mode, AppLocalizations l10n) => switch (mode) {
      FiraHwdecMode.auto => l10n.engineHwdecAuto,
      FiraHwdecMode.gpuCopy => l10n.engineHwdecGpuCopy,
      FiraHwdecMode.gpuDirect => l10n.engineHwdecGpuDirect,
      FiraHwdecMode.software => l10n.engineHwdecSoftware,
    };

String renderProfileLabel(FiraRenderProfile profile, AppLocalizations l10n) =>
    switch (profile) {
      FiraRenderProfile.smooth => l10n.engineRenderSmooth,
      FiraRenderProfile.balanced => l10n.engineRenderBalanced,
      FiraRenderProfile.cinema => l10n.engineRenderCinema,
    };

String playbackBackendLabel(
  FiraPlaybackBackendMode mode,
  AppLocalizations l10n,
) => switch (mode) {
  FiraPlaybackBackendMode.auto => l10n.enginePlaybackBackendAuto,
  FiraPlaybackBackendMode.nativeHdr => (!kIsWeb && Platform.isAndroid)
      ? l10n.enginePlaybackBackendNativeHdrAndroid
      : l10n.enginePlaybackBackendNativeHdrPc,
  FiraPlaybackBackendMode.libmpv => l10n.enginePlaybackBackendLibmpv,
};

String androidRendererLabel(
  FiraAndroidVideoRenderer renderer,
  AppLocalizations l10n,
) => switch (renderer) {
  FiraAndroidVideoRenderer.auto => l10n.engineAndroidRendererAuto,
  FiraAndroidVideoRenderer.gpuNext => 'gpu-next (Vulkan)',
  FiraAndroidVideoRenderer.gpu => 'gpu (OpenGL)',
  FiraAndroidVideoRenderer.mediacodecEmbed =>
    l10n.engineAndroidRendererMediacodec,
};

String hdrToneMappingLabel(FiraHdrToneMapping tm, AppLocalizations l10n) =>
    switch (tm) {
      FiraHdrToneMapping.bt2446a => 'BT.2446A',
      FiraHdrToneMapping.spline => 'Spline',
      FiraHdrToneMapping.hable => 'Hable',
      FiraHdrToneMapping.reinhard => 'Reinhard',
      FiraHdrToneMapping.mobius => 'Mobius',
      FiraHdrToneMapping.passthrough => l10n.engineHdrPassthrough,
    };

String hdrBrightnessLabel(
  FiraHdrBrightnessPreset p,
  AppLocalizations l10n,
) => switch (p) {
  FiraHdrBrightnessPreset.natural => l10n.engineHdrBrightNatural,
  FiraHdrBrightnessPreset.bright => l10n.engineHdrBrightBright,
  FiraHdrBrightnessPreset.vivid => l10n.engineHdrBrightVivid,
  FiraHdrBrightnessPreset.raw => l10n.engineHdrBrightRaw,
};

String audioPassthroughLabel(
  FiraAudioPassthroughMode m,
  AppLocalizations l10n,
) => switch (m) {
  FiraAudioPassthroughMode.off => l10n.enginePassthroughOff,
  FiraAudioPassthroughMode.all => l10n.enginePassthroughAll,
  FiraAudioPassthroughMode.dolbyOnly => l10n.enginePassthroughDolby,
  FiraAudioPassthroughMode.dtsOnly => l10n.enginePassthroughDts,
};

String videoFitLabel(FiraVideoFit fit, AppLocalizations l10n) => switch (fit) {
      FiraVideoFit.contain => l10n.playerVideoFitContain,
      FiraVideoFit.cover => l10n.playerVideoFitCover,
      FiraVideoFit.fill => l10n.playerVideoFitFill,
    };

String deinterlaceLabel(FiraDeinterlaceMode mode, AppLocalizations l10n) =>
    switch (mode) {
      FiraDeinterlaceMode.no => l10n.engineDeinterlaceOff,
      FiraDeinterlaceMode.auto => l10n.engineDeinterlaceAuto,
      FiraDeinterlaceMode.yes => l10n.engineDeinterlaceOn,
    };

String aspectRatioLabel(FiraAspectRatioPreset ratio, AppLocalizations l10n) =>
    switch (ratio) {
      FiraAspectRatioPreset.auto => l10n.engineDeinterlaceAuto,
      FiraAspectRatioPreset.r16x9 => '16:9',
      FiraAspectRatioPreset.r4x3 => '4:3',
      FiraAspectRatioPreset.r235x1 => '2.35:1',
      FiraAspectRatioPreset.fill => l10n.playerAspectFill,
    };

/// 弹出画质 / 解码 / Anime4K / 延迟微调抽屉。
Future<void> showPlayerEngineSettingsModal(
  BuildContext context, {
  Player? player,
  Player Function()? getPlayer,
  required FiraVideoFit Function() getVideoFit,
  required double Function() getAudioDelaySec,
  required double Function() getSubDelaySec,
  required FiraShaderPreset Function() getShaderPreset,
  required bool Function() getShaderOnlySub4k,
  FiraVideoEqState Function()? getVideoEq,
  double Function()? getVideoZoom,
  required ValueChanged<FiraVideoFit> onVideoFitChanged,
  required ValueChanged<double> onAudioDelayChanged,
  required ValueChanged<double> onSubDelayChanged,
  required ValueChanged<FiraShaderPreset> onShaderPresetChanged,
  required ValueChanged<bool> onShaderOnlySub4kChanged,
  required ValueChanged<String> onImportCustomShader,
  ValueChanged<FiraVideoEqState>? onVideoEqChanged,
  VoidCallback? onResetZoom,
  required VoidCallback onEngineApplied,
  VoidCallback? onOpenSubtitleStyle,
  ValueChanged<bool>? onStepFrame,
  bool Function()? getIsMedia3Active,
  bool Function()? getIsNativeHdrMpvActive,
  bool Function()? getIsPcNativeHdrActive,
  bool Function()? getIsAdrenoPcHdrActive,
}) {
  assert(player != null || getPlayer != null);
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (_) => Material(
      type: MaterialType.transparency,
      child: Consumer(
      builder: (ctx, sheetRef, _) {
        final settings = sheetRef.watch(playerEngineSettingsProvider);
        final subStyle = sheetRef.watch(subtitleStyleConfigProvider);
        return StatefulBuilder(
          builder: (ctx, setSheetState) => PlayerSettingsSheet(
            settings: settings,
            videoFit: getVideoFit(),
            audioDelaySec: getAudioDelaySec(),
            subDelaySec: getSubDelaySec(),
            shaderPreset: getShaderPreset(),
            shaderOnlySub4k: getShaderOnlySub4k(),
            videoEq: getVideoEq?.call() ?? const FiraVideoEqState(),
            videoZoom: getVideoZoom?.call() ?? 1.0,
            onSettingsChanged: (next) {
              unawaited(
                sheetRef.read(playerEngineSettingsProvider.notifier).update(next),
              );
              final activePlayer = getPlayer?.call() ?? player;
              if (!(getIsMedia3Active?.call() ?? false) && activePlayer != null) {
                final isPcHdr = getIsPcNativeHdrActive?.call() ?? false;
                final isAnyNativeHdr = getIsNativeHdrMpvActive?.call() ?? false;
                unawaited(
                  MpvEngineConfigurator.applySettings(
                    activePlayer,
                    next,
                    subtitleStyle: subStyle,
                    preserveNativeHdrSurfaceProps: isAnyNativeHdr && !isPcHdr,
                    preservePcNativeHdrSurfaceProps: isPcHdr,
                    preserveAdrenoHdrComputePeak:
                        getIsAdrenoPcHdrActive?.call() ?? false,
                  ),
                );
              }
              onEngineApplied();
            },
            onVideoFitChanged: (fit) {
              onVideoFitChanged(fit);
              setSheetState(() {});
            },
            onAudioDelayChanged: (sec) {
              onAudioDelayChanged(sec);
              setSheetState(() {});
            },
            onSubDelayChanged: (sec) {
              onSubDelayChanged(sec);
              setSheetState(() {});
            },
            onShaderPresetChanged: (preset) {
              onShaderPresetChanged(preset);
              setSheetState(() {});
            },
            onShaderOnlySub4kChanged: (v) {
              onShaderOnlySub4kChanged(v);
              setSheetState(() {});
            },
            onImportCustomShader: onImportCustomShader,
            onVideoEqChanged: onVideoEqChanged == null
                ? null
                : (eq) {
                    onVideoEqChanged(eq);
                    setSheetState(() {});
                  },
            onResetZoom: onResetZoom == null
                ? null
                : () {
                    onResetZoom();
                    setSheetState(() {});
                  },
            onOpenSubtitleStyle: onOpenSubtitleStyle,
            onStepFrame: onStepFrame,
          ),
        );
      },
      ),
    ),
  );
}
