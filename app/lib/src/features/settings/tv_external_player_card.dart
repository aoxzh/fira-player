// TV 10-Foot 大屏模式与外部播放器逃生舱（PLY-12）设置卡片。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../layout/tv_focus.dart';
import '../../platform/external_player.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

/// 用户偏好的外部播放器（null 表示自动选择检测到的第一个或弹出选择器）。
class PreferredExternalPlayerNotifier extends Notifier<ExternalPlayerId?> {
  @override
  ExternalPlayerId? build() => null;

  void set(ExternalPlayerId? id) => state = id;
}

final preferredExternalPlayerProvider =
    NotifierProvider<PreferredExternalPlayerNotifier, ExternalPlayerId?>(
      PreferredExternalPlayerNotifier.new,
    );

/// 用户自定义的外部播放器可执行文件路径。
class CustomExternalPlayerPathNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String path) => state = path.trim();
}

final customExternalPlayerPathProvider =
    NotifierProvider<CustomExternalPlayerPathNotifier, String>(
      CustomExternalPlayerPathNotifier.new,
    );

/// TV 10-Foot 模式与外部播放器设置卡片。
class TvAndExternalPlayerSettingsCard extends ConsumerStatefulWidget {
  const TvAndExternalPlayerSettingsCard({super.key, this.platformOverride});

  /// 测试中可选覆写平台以验证跨操作系统外部播放器列表。
  final ExternalPlayerPlatform? platformOverride;

  @override
  ConsumerState<TvAndExternalPlayerSettingsCard> createState() =>
      _TvAndExternalPlayerSettingsCardState();
}

class _TvAndExternalPlayerSettingsCardState
    extends ConsumerState<TvAndExternalPlayerSettingsCard> {
  late final TextEditingController _customPathController;

  @override
  void initState() {
    super.initState();
    _customPathController = TextEditingController(
      text: ref.read(customExternalPlayerPathProvider),
    );
  }

  @override
  void dispose() {
    _customPathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    final profileOverride = ref.watch(uiProfileOverrideProvider);
    final activeProfile = context.uiProfile;
    final preferredId = ref.watch(preferredExternalPlayerProvider);
    final customPath = ref.watch(customExternalPlayerPathProvider);

    final detected = detectInstalledPlayers(
      platform: widget.platformOverride,
      customExecutablePath: customPath.isEmpty ? null : customPath,
      includeUnavailable: true,
    );
    final anyAvailable = detected.any((p) => p.isAvailable);

    return Column(
      children: [
        // TV 10-Foot 遥控模式卡片
        Card(
          child: Padding(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.tv_rounded, color: colors.flameGold),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.tvModeTitle,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TechBadge(
                      label: activeProfile.name.toUpperCase(),
                      tone: activeProfile.isTv
                          ? TechBadgeTone.flame
                          : TechBadgeTone.cyan,
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  l10n.tvModeNote,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment<bool>(
                      value: false,
                      icon: const Icon(Icons.auto_mode_rounded, size: 18),
                      label: Text(l10n.tvModeAuto),
                    ),
                    ButtonSegment<bool>(
                      value: true,
                      icon: const Icon(Icons.live_tv_rounded, size: 18),
                      label: Text(l10n.tvModeEnabled),
                    ),
                  ],
                  selected: {profileOverride == UiProfile.tv},
                  onSelectionChanged: (selection) {
                    ref
                        .read(uiProfileOverrideProvider.notifier)
                        .setOverride(selection.first ? UiProfile.tv : null);
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: FiraSpacing.md),

        // 外部播放器逃生舱（PLY-12）卡片
        Card(
          child: Padding(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.open_in_new_rounded, color: colors.cinemaCyan),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.externalPlayerTitle,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const TechBadge(label: 'PLY-12', tone: TechBadgeTone.gold),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  l10n.externalPlayerNote,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                if (detected.isEmpty)
                  Text(
                    l10n.externalPlayerNoneDetected,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  )
                else ...[
                  Wrap(
                    spacing: FiraSpacing.sm,
                    runSpacing: FiraSpacing.sm,
                    children: [
                      ChoiceChip(
                        label: Text(l10n.tvModeAuto),
                        selected: preferredId == null,
                        onSelected: (_) => ref
                            .read(preferredExternalPlayerProvider.notifier)
                            .set(null),
                      ),
                      for (final item in detected)
                        ChoiceChip(
                          avatar: Icon(
                            item.isAvailable
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 16,
                            color: item.isAvailable
                                ? colors.cinemaCyan
                                : colors.onSurfaceVariant,
                          ),
                          label: Text(item.descriptor.displayName),
                          selected: preferredId == item.descriptor.id,
                          onSelected: (_) => ref
                              .read(preferredExternalPlayerProvider.notifier)
                              .set(item.descriptor.id),
                        ),
                    ],
                  ),
                  if (!anyAvailable) ...[
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      l10n.externalPlayerNoneDetected,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.flameGold,
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: FiraSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customPathController,
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: l10n.externalPlayerCustomPath,
                          hintText: r'mpv / PotPlayerMini64.exe / /usr/bin/vlc',
                        ),
                        onSubmitted: (value) {
                          ref
                              .read(customExternalPlayerPathProvider.notifier)
                              .set(value);
                        },
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    FilledButton.tonal(
                      onPressed: () {
                        ref
                            .read(customExternalPlayerPathProvider.notifier)
                            .set(_customPathController.text);
                      },
                      child: Text(l10n.serverSave),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
