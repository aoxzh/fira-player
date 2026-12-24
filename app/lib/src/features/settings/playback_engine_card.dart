// 设置页：4K HDR / 硬件解码 / libmpv 渲染与缓存引擎调优卡片。

import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../player/player_engine.dart';
import '../player/player_settings_sheet.dart';

/// 播放引擎与画质设置卡片（持久化至 SQLite `setting` 表，实时生效）。
class PlaybackEngineSettingsCard extends ConsumerStatefulWidget {
  const PlaybackEngineSettingsCard({super.key});

  @override
  ConsumerState<PlaybackEngineSettingsCard> createState() =>
      _PlaybackEngineSettingsCardState();
}

class _PlaybackEngineSettingsCardState
    extends ConsumerState<PlaybackEngineSettingsCard> {
  final TextEditingController _mpvConfCtrl = TextEditingController();
  bool _userEditedConf = false;
  String? _lastSyncedConf;

  @override
  void dispose() {
    _mpvConfCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final settings = ref.watch(playerEngineSettingsProvider);
    final notifier = ref.read(playerEngineSettingsProvider.notifier);
    if (!_userEditedConf && _lastSyncedConf != settings.customMpvConf) {
      _mpvConfCtrl.text = settings.customMpvConf;
      _lastSyncedConf = settings.customMpvConf;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.high_quality_rounded, color: colors.cinemaCyan),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    isZh
                        ? '视频引擎 · 4K HDR 与硬解调优'
                        : 'Video Engine · 4K HDR & Hardware Decode',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              isZh
                  ? '基于开源 libmpv + FFmpeg + libplacebo + libass，支持 4K 10bit HEVC/AV1 硬解、HDR10/HLG/杜比视界色域映射、16 MiB 代理预读与完整 ASS 特效字幕。'
                  : 'Powered by open-source libmpv + FFmpeg + libplacebo + libass for 4K 10-bit HEVC/AV1 HW decode, HDR10/HLG/Dolby Vision tone mapping, and native ASS subtitles.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),

            Text(
              isZh ? '硬件解码模式' : 'Hardware Decoding',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraHwdecMode.values)
                  ChoiceChip(
                    label: Text(hwdecLabel(mode, isZh)),
                    selected: settings.hwdecMode == mode,
                    onSelected: (_) =>
                        notifier.update(settings.copyWith(hwdecMode: mode)),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            Text(
              isZh ? '流畅度与渲染档位' : 'Smoothness & Render Profile',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final profile in FiraRenderProfile.values)
                  ChoiceChip(
                    label: Text(renderProfileLabel(profile, isZh)),
                    selected: settings.renderProfile == profile,
                    onSelected: (_) => notifier.update(
                      settings.copyWith(renderProfile: profile),
                    ),
                  ),
              ],
            ),
            if (!kIsWeb && Platform.isAndroid) ...[
              const SizedBox(height: FiraSpacing.md),
              Text(
                isZh
                    ? 'Android 渲染后端（骁龙旗舰推荐自动 / gpu-next）'
                    : 'Android Video Renderer (gpu-next recommended)',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: FiraSpacing.xs),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final renderer in FiraAndroidVideoRenderer.values)
                    ChoiceChip(
                      label: Text(androidRendererLabel(renderer, isZh)),
                      selected: settings.androidVideoRenderer == renderer,
                      onSelected: (_) => notifier.update(
                        settings.copyWith(androidVideoRenderer: renderer),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: FiraSpacing.md),

            Text(
              isZh ? 'HDR / 杜比视界 色调映射' : 'HDR Tone Mapping',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final tm in FiraHdrToneMapping.values)
                  ChoiceChip(
                    label: Text(hdrToneMappingLabel(tm, isZh)),
                    selected: settings.hdrToneMapping == tm,
                    onSelected: (_) => notifier.update(
                      settings.copyWith(hdrToneMapping: tm),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            Text(
              isZh
                  ? 'HDR→SDR 亮度预设（改善普通显示器发灰偏暗）'
                  : 'HDR→SDR Brightness Preset',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final preset in FiraHdrBrightnessPreset.values)
                  ChoiceChip(
                    label: Text(hdrBrightnessLabel(preset, isZh)),
                    selected: settings.hdrBrightnessPreset == preset,
                    onSelected: (_) => notifier.update(
                      settings.copyWith(hdrBrightnessPreset: preset),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),

            Text(
              isZh ? '解封装缓冲上限（推荐 4K 设为 150 MB）' : 'Demuxer Cache Size',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mb in PlayerEngineSettings.bufferOptionsMb)
                  ChoiceChip(
                    label: Text('$mb MB'),
                    selected: settings.bufferSizeMb == mb,
                    onSelected: (_) =>
                        notifier.update(settings.copyWith(bufferSizeMb: mb)),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),

            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                isZh
                    ? '原生 libass 特效字幕与内嵌字体渲染'
                    : 'Native libass ASS/SSA & embedded fonts',
              ),
              subtitle: Text(
                isZh
                    ? '桌面端 GPU 原生渲染复杂番剧 ASS 屏幕字、卡拉 OK 特效与 MKV 内嵌字体'
                    : 'Render complex ASS/SSA animations and embedded MKV fonts natively via libass',
              ),
              value: settings.enableLibass,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(enableLibass: v)),
            ),
            Text(
              isZh
                  ? 'HDMI / SPDIF 源码音频直通（含 Atmos / DTS:X / TrueHD）'
                  : 'HDMI / SPDIF Audio Passthrough',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraAudioPassthroughMode.values)
                  ChoiceChip(
                    label: Text(audioPassthroughLabel(mode, isZh)),
                    selected: settings.effectiveAudioPassthroughMode == mode,
                    onSelected: (_) => notifier.update(
                      settings.copyWith(audioPassthroughMode: mode),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(isZh ? '去色带滤镜 (Deband)' : 'Deband Filter'),
              subtitle: Text(
                isZh
                    ? '平滑低码率番剧暗部色阶断层（轻度增加 GPU 负载）'
                    : 'Smooth color banding in dark scenes',
              ),
              value: settings.deband,
              onChanged: (v) => notifier.update(settings.copyWith(deband: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                isZh ? '音频响度均衡 (Loudnorm)' : 'Audio Loudnorm (EBU R128)',
              ),
              subtitle: Text(
                isZh
                    ? '自动平衡不同片源音量差异，防止爆炸声过响或人声过小'
                    : 'Normalize perceived loudness across movies and episodes',
              ),
              value: settings.audioLoudnorm,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(audioLoudnorm: v)),
            ),
            const SizedBox(height: FiraSpacing.sm),
            Text(
              isZh ? '去隔行扫描 (Deinterlace)' : 'Deinterlace',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final mode in FiraDeinterlaceMode.values)
                  ChoiceChip(
                    label: Text(deinterlaceLabel(mode, isZh)),
                    selected: settings.deinterlaceMode == mode,
                    onSelected: (_) => notifier.update(
                      settings.copyWith(deinterlaceMode: mode),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
            Text(
              isZh
                  ? '自定义 mpv.conf 原始参数（每行一条 key=value）'
                  : 'Custom mpv.conf overrides (one key=value per line)',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            TextField(
              key: const Key('settings_custom_mpv_conf_input'),
              controller: _mpvConfCtrl,
              onChanged: (_) => _userEditedConf = true,
              maxLines: 4,
              minLines: 2,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
              decoration: InputDecoration(
                hintText: '# e.g.\nsub-auto=all\naudio-channels=stereo',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                key: const Key('settings_custom_mpv_conf_save_btn'),
                onPressed: () {
                  final parsed = parseCustomMpvConf(_mpvConfCtrl.text);
                  _userEditedConf = false;
                  _lastSyncedConf = _mpvConfCtrl.text;
                  notifier.update(
                    settings.copyWith(customMpvConf: _mpvConfCtrl.text),
                  );
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Text(
                        isZh
                            ? '已保存自定义 mpv.conf（有效项 ${parsed.length} 条）'
                            : 'Saved custom mpv.conf (${parsed.length} valid entries)',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.save_outlined, size: 16),
                label: Text(isZh ? '应用 mpv.conf' : 'Apply mpv.conf'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
