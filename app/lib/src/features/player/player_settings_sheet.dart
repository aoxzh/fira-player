// 播放器内实时画质 / 4K HDR / 硬件解码 / 同步微调快捷抽屉。

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import 'anime4k_shaders.dart';
import 'player_engine.dart';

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
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;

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
                Icon(Icons.tune_rounded, color: colors.cinemaCyan, size: 20),
                const SizedBox(width: FiraSpacing.sm),
                Text(
                  zh ? '画质 · 4K HDR 与解码设置' : 'Video, 4K HDR & Decoder',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(zh ? '硬件解码 (libmpv / FFmpeg)' : 'Hardware Decoding'),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraHwdecMode.values)
                  ChoiceChip(
                    label: Text(hwdecLabel(mode, zh)),
                    selected: settings.hwdecMode == mode,
                    onSelected: (_) =>
                        onSettingsChanged(settings.copyWith(hwdecMode: mode)),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(zh ? '流畅度与渲染档位' : 'Performance & Render Profile'),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final profile in FiraRenderProfile.values)
                  ChoiceChip(
                    label: Text(renderProfileLabel(profile, zh)),
                    selected: settings.renderProfile == profile,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(renderProfile: profile),
                    ),
                  ),
              ],
            ),
            if (!kIsWeb && Platform.isAndroid) ...[
              const SizedBox(height: FiraSpacing.md),
              _SectionLabel(
                zh
                    ? 'Android 渲染后端（重新打开视频生效）'
                    : 'Android Video Renderer (reopen video)',
              ),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final renderer in FiraAndroidVideoRenderer.values)
                    ChoiceChip(
                      label: Text(androidRendererLabel(renderer, zh)),
                      selected: settings.androidVideoRenderer == renderer,
                      onSelected: (_) => onSettingsChanged(
                        settings.copyWith(androidVideoRenderer: renderer),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(
              zh ? 'HDR10 / 杜比视界 色调映射 (libplacebo)' : 'HDR Tone Mapping',
            ),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final tm in FiraHdrToneMapping.values)
                  ChoiceChip(
                    label: Text(hdrToneMappingLabel(tm, zh)),
                    selected: settings.hdrToneMapping == tm,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(hdrToneMapping: tm),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(
              zh
                  ? 'HDR→SDR 亮度预设（自然 / 明亮 / 更亮 / 原始）'
                  : 'HDR→SDR Brightness Preset',
            ),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final preset in FiraHdrBrightnessPreset.values)
                  ChoiceChip(
                    label: Text(hdrBrightnessLabel(preset, zh)),
                    selected: settings.hdrBrightnessPreset == preset,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(hdrBrightnessPreset: preset),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(
              zh ? '音频源码直通 (Atmos / DTS:X / TrueHD)' : 'Audio Passthrough',
            ),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraAudioPassthroughMode.values)
                  ChoiceChip(
                    label: Text(audioPassthroughLabel(mode, zh)),
                    selected: settings.effectiveAudioPassthroughMode == mode,
                    onSelected: (_) => onSettingsChanged(
                      settings.copyWith(audioPassthroughMode: mode),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(zh ? '画面比例填充' : 'Aspect Fit'),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final fit in FiraVideoFit.values)
                  ChoiceChip(
                    label: Text(videoFitLabel(fit, zh)),
                    selected: videoFit == fit,
                    onSelected: (_) => onVideoFitChanged(fit),
                  ),
                if ((videoZoom - 1.0).abs() > 0.02 && onResetZoom != null)
                  ActionChip(
                    key: const Key('settings_reset_zoom_chip'),
                    avatar: const Icon(Icons.zoom_out_map_rounded, size: 16),
                    label: Text(
                      zh
                          ? '重置缩放 (${(videoZoom * 100).round()}%)'
                          : 'Reset Zoom (${(videoZoom * 100).round()}%)',
                    ),
                    onPressed: onResetZoom,
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            _SectionLabel(zh ? '画面纵横比 (mpv aspect)' : 'Aspect Ratio'),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final ratio in FiraAspectRatioPreset.values)
                  ChoiceChip(
                    label: Text(aspectRatioLabel(ratio, zh)),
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

            _SectionLabel(zh ? '去隔行 (Deinterlace)' : 'Deinterlace'),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraDeinterlaceMode.values)
                  ChoiceChip(
                    label: Text(deinterlaceLabel(mode, zh)),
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
              title: Text(zh ? '去色带滤镜 (Deband)' : 'Deband Filter'),
              value: settings.deband,
              onChanged: (v) =>
                  onSettingsChanged(settings.copyWith(deband: v)),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                zh ? '音频响度均衡 (Loudnorm)' : 'Audio Loudnorm (EBU R128)',
              ),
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
                      label: Text(zh ? '上一帧 (,)' : 'Prev Frame (,)'),
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('osd_frame_step_fwd_btn'),
                      onPressed: () => onStepFrame!(true),
                      icon: const Icon(Icons.skip_next_rounded, size: 18),
                      label: Text(zh ? '下一帧 (.)' : 'Next Frame (.)'),
                    ),
                  ),
                ],
              ),
            ],
            if (onShaderPresetChanged != null) ...[
              const SizedBox(height: FiraSpacing.md),
              _SectionLabel(
                zh ? 'Anime4K / GLSL 超分着色器' : 'Anime4K / GLSL Shaders',
              ),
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
                      label: Text(zh ? '导入 .glsl' : 'Custom .glsl'),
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
                  title: Text(
                    zh
                        ? '仅对 ≤1080p 视频自动开启（4K 自动旁路）'
                        : 'Auto-bypass on 4K (apply to ≤1080p only)',
                  ),
                  value: shaderOnlySub4k,
                  onChanged: onShaderOnlySub4kChanged,
                ),
            ],
            if (onVideoEqChanged != null) ...[
              const SizedBox(height: FiraSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _SectionLabel(
                      zh ? '画面色彩均衡器 (Picture EQ)' : 'Video Picture EQ',
                    ),
                  ),
                  if (!videoEq.isDefault)
                    TextButton.icon(
                      key: const Key('video_eq_reset_btn'),
                      onPressed: () =>
                          onVideoEqChanged!(const FiraVideoEqState()),
                      icon: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: Text(zh ? '重置' : 'Reset'),
                    ),
                ],
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_brightness_slider'),
                label: zh ? '亮度' : 'Brightness',
                value: videoEq.brightness,
                onChanged: (v) =>
                    onVideoEqChanged!(videoEq.copyWith(brightness: v)),
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_contrast_slider'),
                label: zh ? '对比度' : 'Contrast',
                value: videoEq.contrast,
                onChanged: (v) =>
                    onVideoEqChanged!(videoEq.copyWith(contrast: v)),
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_saturation_slider'),
                label: zh ? '饱和度' : 'Saturation',
                value: videoEq.saturation,
                onChanged: (v) =>
                    onVideoEqChanged!(videoEq.copyWith(saturation: v)),
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_gamma_slider'),
                label: zh ? '伽马' : 'Gamma',
                value: videoEq.gamma,
                onChanged: (v) =>
                    onVideoEqChanged!(videoEq.copyWith(gamma: v)),
              ),
              _VideoEqSliderRow(
                sliderKey: const Key('video_eq_hue_slider'),
                label: zh ? '色调' : 'Hue',
                value: videoEq.hue,
                onChanged: (v) => onVideoEqChanged!(videoEq.copyWith(hue: v)),
              ),
            ],
            const SizedBox(height: FiraSpacing.md),

            _DelayRow(
              icon: Icons.audiotrack_rounded,
              label: zh ? '音画同步偏移' : 'Audio Sync',
              valueSec: audioDelaySec,
              stepSec: 0.05,
              onChanged: onAudioDelayChanged,
            ),
            const SizedBox(height: FiraSpacing.xs),
            _DelayRow(
              icon: Icons.subtitles_rounded,
              label: zh ? '字幕时间微调' : 'Subtitle Sync',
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
                  label: Text(zh ? '字幕外观定制（字号 / 描边 / 背景 / 预览）' : 'Customize Subtitle Appearance'),
                ),
              ),
            ],
          ],
        ),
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
          child: Slider(
            key: sliderKey,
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

String hwdecLabel(FiraHwdecMode mode, bool zh) => switch (mode) {
      FiraHwdecMode.auto => zh ? '自动硬解 (推荐)' : 'Auto HW (Safe)',
      FiraHwdecMode.gpuCopy => zh ? 'GPU 拷贝硬解' : 'GPU Copy',
      FiraHwdecMode.gpuDirect => zh ? 'GPU 直通硬解' : 'GPU Direct',
      FiraHwdecMode.software => zh ? '纯软解 (CPU)' : 'Software (CPU)',
    };

String renderProfileLabel(FiraRenderProfile profile, bool zh) => switch (profile) {
      FiraRenderProfile.smooth => zh ? '极致流畅 (4K60)' : 'Smooth (4K60)',
      FiraRenderProfile.balanced => zh ? '均衡画质 (推荐)' : 'Balanced',
      FiraRenderProfile.cinema => zh ? '影院高画质' : 'Cinema HDR',
    };

String androidRendererLabel(FiraAndroidVideoRenderer renderer, bool zh) =>
    switch (renderer) {
      FiraAndroidVideoRenderer.auto => zh ? '自动 (推荐)' : 'Auto (Recommended)',
      FiraAndroidVideoRenderer.gpuNext => 'gpu-next (Vulkan)',
      FiraAndroidVideoRenderer.gpu => 'gpu (OpenGL)',
      FiraAndroidVideoRenderer.mediacodecEmbed =>
        zh ? 'mediacodec 直出' : 'mediacodec_embed',
    };

String hdrToneMappingLabel(FiraHdrToneMapping tm, bool zh) => switch (tm) {
      FiraHdrToneMapping.bt2446a => 'BT.2446A',
      FiraHdrToneMapping.spline => 'Spline',
      FiraHdrToneMapping.hable => 'Hable',
      FiraHdrToneMapping.reinhard => 'Reinhard',
      FiraHdrToneMapping.mobius => 'Mobius',
      FiraHdrToneMapping.passthrough => zh ? 'HDR 直出' : 'HDR Passthrough',
    };

String hdrBrightnessLabel(FiraHdrBrightnessPreset p, bool zh) => switch (p) {
      FiraHdrBrightnessPreset.natural => zh ? '自然' : 'Natural',
      FiraHdrBrightnessPreset.bright => zh ? '明亮 (推荐)' : 'Bright',
      FiraHdrBrightnessPreset.vivid => zh ? '更亮' : 'Vivid',
      FiraHdrBrightnessPreset.raw => zh ? '原始映射' : 'Raw Clip',
    };

String audioPassthroughLabel(FiraAudioPassthroughMode m, bool zh) =>
    switch (m) {
      FiraAudioPassthroughMode.off => zh ? '关闭 (PCM)' : 'Off (PCM)',
      FiraAudioPassthroughMode.all => zh ? '全部直通' : 'All Bitstream',
      FiraAudioPassthroughMode.dolbyOnly => zh ? '仅 Dolby' : 'Dolby Only',
      FiraAudioPassthroughMode.dtsOnly => zh ? '仅 DTS' : 'DTS Only',
    };

String videoFitLabel(FiraVideoFit fit, bool zh) => switch (fit) {
      FiraVideoFit.contain => zh ? '原始比例' : 'Fit',
      FiraVideoFit.cover => zh ? '铺满裁剪' : 'Fill Crop',
      FiraVideoFit.fill => zh ? '拉伸全屏' : 'Stretch',
    };

String deinterlaceLabel(FiraDeinterlaceMode mode, bool zh) => switch (mode) {
      FiraDeinterlaceMode.no => zh ? '关闭' : 'Off',
      FiraDeinterlaceMode.auto => zh ? '自动' : 'Auto',
      FiraDeinterlaceMode.yes => zh ? '强制开启' : 'On',
    };

String aspectRatioLabel(FiraAspectRatioPreset ratio, bool zh) => switch (ratio) {
      FiraAspectRatioPreset.auto => zh ? '默认' : 'Auto',
      FiraAspectRatioPreset.r16x9 => '16:9',
      FiraAspectRatioPreset.r4x3 => '4:3',
      FiraAspectRatioPreset.r235x1 => '2.35:1',
      FiraAspectRatioPreset.fill => zh ? '拉伸填充' : 'Fill',
    };

/// 弹出画质 / 解码 / Anime4K / 延迟微调抽屉。
Future<void> showPlayerEngineSettingsModal(
  BuildContext context, {
  required Player player,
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
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => Consumer(
      builder: (ctx, sheetRef, _) {
        final settings = sheetRef.watch(playerEngineSettingsProvider);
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
                sheetRef
                    .read(playerEngineSettingsProvider.notifier)
                    .update(next),
              );
              unawaited(MpvEngineConfigurator.applySettings(player, next));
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
  );
}
