// 设置页：4K HDR / 硬件解码 / libmpv 渲染与缓存引擎调优卡片。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../player/player_engine.dart';
import '../player/player_settings_sheet.dart';

/// 播放引擎与画质设置卡片（持久化至 SQLite `setting` 表，实时生效）。
class PlaybackEngineSettingsCard extends ConsumerWidget {
  const PlaybackEngineSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final settings = ref.watch(playerEngineSettingsProvider);
    final notifier = ref.read(playerEngineSettingsProvider.notifier);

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
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                isZh
                    ? 'HDMI / SPDIF 源码音频直通 (TrueHD / DTS / AC3)'
                    : 'HDMI / SPDIF Audio Passthrough',
              ),
              subtitle: Text(
                isZh
                    ? '连接功放或回音壁时透传多声道源码音轨，普通耳机/音箱保持关闭'
                    : 'Pass AC3/EAC3/DTS/TrueHD bitstreams directly to AVR/soundbar',
              ),
              value: settings.audioPassthrough,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(audioPassthrough: v)),
            ),
          ],
        ),
      ),
    );
  }
}
