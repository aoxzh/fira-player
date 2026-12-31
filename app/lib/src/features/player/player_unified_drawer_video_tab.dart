// Tab 2 (Video) body for the Unified 4-Tab Cinema Player Drawer, extracted from
// player_unified_drawer_tabs.dart to keep every player module well <= 1000 lines.

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'anime4k_shaders.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_pro_controls.dart';
import 'player_settings_sheet.dart';
import 'player_unified_drawer_copy.dart';
import 'player_video_dsp.dart';

/// Tab 2: Video (Live 50%–200% Zoom, Fit/Aspect Ratio, Anime4K Shaders, HDR Tone Mapping & Video EQ).
class VideoDrawerTab extends StatelessWidget {
  const VideoDrawerTab({
    super.key,
    required this.copy,
    required this.settings,
    required this.videoZoom,
    required this.videoFit,
    required this.shaderPreset,
    required this.shaderOnlySub4k,
    required this.videoEq,
    required this.onVideoZoomChanged,
    required this.onVideoFitChanged,
    required this.onSettingsChanged,
    required this.onShaderPresetChanged,
    required this.onShaderOnlySub4kChanged,
    this.onVideoEqChanged,
    this.sharpen = 0.0,
    this.onSharpenChanged,
    this.cropPreset = FiraVideoCropPreset.none,
    this.onCropPresetChanged,
    this.videoTransform = const PlayerVideoTransform(),
    this.onVideoTransformChanged,
    this.videoPan = const FiraVideoPanState(),
    this.onResetPan,
    this.deinterlaceMode = FiraDeinterlaceMode.auto,
    this.onDeinterlaceModeChanged,
    this.media3DspNotice,
    this.onSwitchToLibmpv,
    this.onOpenAdvancedEngine,
    this.onOpenShaderStudio,
    this.customShaderCount = 0,
  });

  final PlayerDrawerCopy copy;
  final PlayerEngineSettings settings;
  final double videoZoom;
  final FiraVideoFit videoFit;
  final FiraShaderPreset shaderPreset;
  final bool shaderOnlySub4k;
  final FiraVideoEqState videoEq;
  final ValueChanged<double> onVideoZoomChanged;
  final ValueChanged<FiraVideoFit> onVideoFitChanged;
  final ValueChanged<PlayerEngineSettings> onSettingsChanged;
  final ValueChanged<FiraShaderPreset> onShaderPresetChanged;
  final ValueChanged<bool> onShaderOnlySub4kChanged;
  final ValueChanged<FiraVideoEqState>? onVideoEqChanged;
  final double sharpen;
  final ValueChanged<double>? onSharpenChanged;
  final FiraVideoCropPreset cropPreset;
  final ValueChanged<FiraVideoCropPreset>? onCropPresetChanged;
  final PlayerVideoTransform videoTransform;
  final ValueChanged<PlayerVideoTransform>? onVideoTransformChanged;
  final FiraVideoPanState videoPan;
  final VoidCallback? onResetPan;
  final FiraDeinterlaceMode deinterlaceMode;
  final ValueChanged<FiraDeinterlaceMode>? onDeinterlaceModeChanged;
  final FiraMedia3DspPolicyResult? media3DspNotice;
  final VoidCallback? onSwitchToLibmpv;
  final VoidCallback? onOpenAdvancedEngine;
  final VoidCallback? onOpenShaderStudio;
  final int customShaderCount;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final clampedZoom = videoZoom.clamp(0.5, 2.0);
    final zoomPct = (clampedZoom * 100).round();
    final isZhLocale = Localizations.localeOf(context).languageCode == 'zh';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DrawerSectionTitle(
          copy.zoomSection,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerTrackBadgePill(
                label: '$zoomPct%',
                tone: zoomPct == 100
                    ? PlayerTrackBadgeTone.neutral
                    : PlayerTrackBadgeTone.accent,
              ),
              if (zoomPct != 100) ...[
                const SizedBox(width: FiraSpacing.xs),
                TextButton(
                  key: const Key('drawer_video_zoom_reset_btn'),
                  onPressed: () => onVideoZoomChanged(1.0),
                  child: const Text('100%'),
                ),
              ],
            ],
          ),
        ),
        Row(
          children: [
            const Text('50%', style: TextStyle(fontSize: 11.5)),
            Expanded(
              child: FiraSlider(
                sliderKey: const Key('drawer_video_zoom_slider'),
                value: clampedZoom,
                min: 0.5,
                max: 2.0,
                divisions: 30,
                label: '$zoomPct%',
                onChanged: onVideoZoomChanged,
              ),
            ),
            const Text('200%', style: TextStyle(fontSize: 11.5)),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),

        DrawerSectionTitle(l10n.playerSettingsAspectFit),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final fit in FiraVideoFit.values)
              ChoiceChip(
                key: Key('drawer_fit_${fit.name}'),
                label: Text(videoFitLabel(fit, l10n)),
                selected: videoFit == fit,
                onSelected: (_) => onVideoFitChanged(fit),
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.md),

        DrawerSectionTitle(l10n.playerSettingsAspectRatio),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final ratio in FiraAspectRatioPreset.values)
              ChoiceChip(
                key: Key('drawer_aspect_${ratio.name}'),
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

        DrawerSectionTitle(l10n.playerSettingsShadersLabel),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final preset in FiraShaderPreset.values)
              ChoiceChip(
                key: Key('drawer_shader_${preset.name}'),
                label: Text(shaderPresetLabel(preset, isZhLocale)),
                selected: shaderPreset == preset,
                onSelected: (_) => onShaderPresetChanged(preset),
              ),
          ],
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.playerSettingsShaderBypass4k),
          value: shaderOnlySub4k,
          onChanged: onShaderOnlySub4kChanged,
        ),
        if (onOpenShaderStudio != null)
          Padding(
            padding: const EdgeInsets.only(top: FiraSpacing.xs),
            child: OutlinedButton.icon(
              key: const Key('drawer_open_shader_studio_btn'),
              onPressed: onOpenShaderStudio,
              icon: const Icon(Icons.auto_fix_high_outlined, size: 17),
              label: Text(
                customShaderCount > 0
                    ? '${l10n.shaderStudioTitle} ($customShaderCount)'
                    : l10n.shaderStudioTitle,
              ),
            ),
          ),
        const SizedBox(height: FiraSpacing.sm),

        DrawerSectionTitle(l10n.engineHdrToneMappingLabel),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final tm in FiraHdrToneMapping.values)
              ChoiceChip(
                key: Key('drawer_hdr_${tm.name}'),
                label: Text(hdrToneMappingLabel(tm, l10n)),
                selected: settings.hdrToneMapping == tm,
                onSelected: (_) =>
                    onSettingsChanged(settings.copyWith(hdrToneMapping: tm)),
              ),
          ],
        ),
        if (onVideoEqChanged != null) ...[
          const SizedBox(height: FiraSpacing.md),
          VideoDspQuickControlsSection(
            videoEq: videoEq,
            onVideoEqChanged: onVideoEqChanged!,
            sharpen: sharpen,
            onSharpenChanged: onSharpenChanged,
            cropPreset: cropPreset,
            onCropPresetChanged: onCropPresetChanged,
            transform: videoTransform,
            onTransformChanged: onVideoTransformChanged,
            pan: videoPan,
            videoZoom: videoZoom,
            onResetPan: onResetPan,
            deinterlaceMode: deinterlaceMode,
            onDeinterlaceModeChanged: onDeinterlaceModeChanged,
            media3Notice: media3DspNotice,
            onSwitchToLibmpv: onSwitchToLibmpv,
          ),
        ],
        if (onOpenAdvancedEngine != null) ...[
          const SizedBox(height: FiraSpacing.md),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              key: const Key('drawer_open_video_eq_btn'),
              onPressed: onOpenAdvancedEngine,
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: Text(
                videoEq.isDefault
                    ? copy.videoEqQuickEntry
                    : '${copy.videoEqQuickEntry} · EQ',
              ),
            ),
          ),
        ],
      ],
    );
  }
}
