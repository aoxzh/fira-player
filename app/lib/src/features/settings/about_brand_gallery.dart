// Collapsible Brand Icons & 8-Pose Flame Lion Mascot Gallery (PRD 4.5.2) plus
// Open Source & Third-Party Licenses and Runtime Diagnostics modals for About.
// Strictly uses `tokens.dart` (zero hardcoded hex colors) and finite animations.

import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import 'app_updater.dart';
import 'settings_card_primitives.dart';

/// Opens the structured Runtime Diagnostics preview modal.
Future<void> showAboutDiagnosticsModal(
  BuildContext context, {
  required bool isZh,
  required int? proxyPort,
}) async {
  final tail = await AppDiagnosticLog.instance.readCombinedTail(
    maxChars: 16000,
  );
  final dir = await AppDiagnosticLog.instance.getLogDir();
  if (!context.mounted) return;
  final osLabel = kIsWeb ? 'Web' : Platform.operatingSystem.toUpperCase();
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final colors = ctx.firaColors;
      final textTheme = Theme.of(ctx).textTheme;
      final contentText = tail.isEmpty
          ? (isZh
                ? '暂无运行时诊断日志记录（当前运行环境干净）。'
                : 'No diagnostic log entries recorded yet.')
          : tail;
      return AlertDialog(
        key: const Key('about_diagnostics_dialog'),
        title: Row(
          children: [
            SettingsIconBadge(
              icon: Icons.terminal_rounded,
              tint: colors.cinemaCyan,
              size: 32,
              iconSize: 16,
            ),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(isZh ? '运行诊断信息' : 'Runtime Diagnostics'),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: FiraSpacing.xs + 2,
                runSpacing: FiraSpacing.xs,
                children: [
                  const TechBadge(
                    label: 'v$kFiraAppVersion',
                    tone: TechBadgeTone.flame,
                  ),
                  TechBadge(label: osLabel, tone: TechBadgeTone.cyan),
                  if (proxyPort != null)
                    TechBadge(label: 'PROXY 127.0.0.1:$proxyPort'),
                ],
              ),
              if (dir != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  dir.path,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
              const SizedBox(height: FiraSpacing.md),
              Flexible(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.surfaceVariant,
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
                    border: Border.all(
                      color: colors.hairlineBorder,
                      width: 0.75,
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      contentText,
                      style: textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: contentText));
              if (ctx.mounted) {
                ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
                  SnackBar(
                    content: Text(isZh ? '已复制诊断内容' : 'Diagnostics copied'),
                  ),
                );
              }
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: Text(isZh ? '复制' : 'Copy'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(isZh ? '关闭' : 'Close'),
          ),
        ],
      );
    },
  );
}

/// Opens the structured Open Source & Third-Party Licenses modal.
Future<void> showAboutLicensesModal(
  BuildContext context, {
  required bool isZh,
}) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final colors = ctx.firaColors;
      final textTheme = Theme.of(ctx).textTheme;
      final entries = [
        (
          'Fira Player (焰狮影院)',
          'MPL-2.0',
          TechBadgeTone.flame,
          isZh
              ? '应用主程序、UI、片库与 Rust 核心模块（core/crates）。'
              : 'Application shell, UI, media library, and Rust core crates.',
        ),
        (
          'libmpv · FFmpeg · libplacebo · libbluray',
          'LGPLv2.1+',
          TechBadgeTone.cyan,
          isZh
              ? '采用 -Dgpl=false / --disable-gpl 动态链接构建；完整支持 4K HDR、硬解与蓝光原盘 HDMV / BD-J 菜单。'
              : 'Dynamically linked LGPL builds (-Dgpl=false / --disable-gpl) powering 4K HDR, HW decode, and Blu-ray HDMV/BD-J menus.',
        ),
        (
          'libass',
          'ISC',
          TechBadgeTone.neutral,
          isZh
              ? '高精度 ASS / SSA 特效字幕与内嵌字体原生渲染引擎。'
              : 'Native ASS/SSA styled subtitle and embedded font renderer.',
        ),
        (
          'OpenJDK 21 LTS (Isolated BD-J JRE)',
          'GPLv2+CE',
          TechBadgeTone.gold,
          isZh
              ? '独立存放于 bdj/jre/ 目录的最小化 jlink 运行时（附原始 legal/ 声明），仅在开启 BD-J 蓝光交互菜单时由 LGPL libbluray 动态加载。'
              : 'Minimal jlink JRE isolated inside bdj/jre/ with unmodified legal/ notices, dynamically loaded only by LGPL libbluray for BD-J menus.',
        ),
        (
          'Flutter · Riverpod · media_kit · Anime4K · Rust Crates',
          'MIT / BSD / Apache-2.0',
          TechBadgeTone.neutral,
          isZh
              ? '全部依赖均通过 cargo-deny 许可白名单审计（axum、tokio、rusqlite、rquickjs、wasmi、Anime4K GLSL 着色器等）。'
              : 'Permissive dependencies audited via cargo-deny (axum, tokio, rusqlite, rquickjs, wasmi, Anime4K GLSL shaders).',
        ),
      ];

      return AlertDialog(
        key: const Key('about_licenses_dialog'),
        title: Row(
          children: [
            SettingsIconBadge(
              icon: Icons.balance_rounded,
              tint: colors.flameGold,
              size: 32,
              iconSize: 16,
            ),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(
                isZh ? '开源许可与第三方声明' : 'Open Source & Third-Party Licenses',
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isZh
                      ? 'Fira Player 严格遵守开源许可协议边界，客户端零 GPL 静态链接依赖。'
                      : 'Fira Player maintains strict open-source license boundaries with zero GPL static dependencies.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0) const SizedBox(height: FiraSpacing.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(FiraRadius.md),
                      border: Border.all(
                        color: colors.hairlineBorder,
                        width: 0.75,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: FiraSpacing.xs + 2,
                          runSpacing: FiraSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              entries[i].$1,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            TechBadge(
                              label: entries[i].$2,
                              tone: entries[i].$3,
                            ),
                          ],
                        ),
                        const SizedBox(height: FiraSpacing.xs),
                        Text(
                          entries[i].$4,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              showLicensePage(
                context: context,
                applicationName: 'Fira Player · 焰狮影院',
                applicationVersion: 'v$kFiraAppVersion',
                applicationIcon: const Padding(
                  padding: EdgeInsets.all(FiraSpacing.sm),
                  child: FiraBrandMark(size: 48),
                ),
              );
            },
            child: Text(isZh ? '完整组件许可列表' : 'Full Package Licenses'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(isZh ? '关闭' : 'Close'),
          ),
        ],
      );
    },
  );
}

/// Interactive collapsible Brand Icons & 8-Pose Flame Lion Mascot Gallery (PRD 4.5.2).
class AboutBrandGalleryDrawer extends StatelessWidget {
  const AboutBrandGalleryDrawer({
    super.key,
    required this.isZh,
    required this.selectedIconIndex,
    required this.selectedPose,
    required this.onSelectIcon,
    required this.onSelectPose,
  });

  final bool isZh;
  final int selectedIconIndex;
  final FiraMascotPose selectedPose;
  final ValueChanged<int> onSelectIcon;
  final ValueChanged<FiraMascotPose> onSelectPose;

  static const _brandIcons = [
    (
      'assets/brand/mark.png',
      '经典焰狮',
      'Classic Flame',
      '主品牌标志：深邃影院黑曜石背景中的金色火焰雄狮。',
      'Primary mark: flaming lion emblem in Obsidian cinema contrast.',
    ),
    (
      'assets/brand/alt_ready_to_play.webp',
      '蓄势开映',
      'Ready to Play',
      '备选徽标：影院开场瞬间，象征即点即播的丝滑体验。',
      'Alternate icon: poised for instant cinema playback.',
    ),
    (
      'assets/brand/alt_headphones.webp',
      '声临其境',
      'Cinema Audio',
      '备选徽标：致敬无损源码直通与杜比全景声沉浸听感。',
      'Alternate icon: celebrating lossless passthrough & spatial audio.',
    ),
  ];

  static (String zh, String en, String noteZh, String noteEn) _poseMeta(
    FiraMascotPose pose,
  ) => switch (pose) {
    FiraMascotPose.happy => (
      '开心起舞',
      'Happy',
      '欢迎光临与添加新片源时的欢快引导。',
      'Warm welcome & adding your first media source.',
    ),
    FiraMascotPose.roaring => (
      '烈焰咆哮',
      'Roaring',
      '开启 4K HDR 硬解与高光时刻的满燃状态。',
      '4K HDR hardware acceleration & peak cinema hype.',
    ),
    FiraMascotPose.flying => (
      '展翅飞翔',
      'Flying',
      '扫描片库、免 Key 自动刮削与缓冲加载中。',
      'Scanning folders, scraping artwork & loading streams.',
    ),
    FiraMascotPose.thinking => (
      '托腮思考',
      'Thinking',
      '搜索无结果或待确认刮削队列时的贴心提示。',
      'Empty search results & metadata review guidance.',
    ),
    FiraMascotPose.sleeping => (
      '蜷缩打盹',
      'Sleeping',
      '睡眠定时与观影历史空闲时的静谧陪伴。',
      'Sleep timer & quiet idle library states.',
    ),
    FiraMascotPose.shocked => (
      '惊讶警觉',
      'Shocked',
      '网络中断、文件失联或鉴权异常时的即时提醒。',
      'Network interruption or playback error alert.',
    ),
    FiraMascotPose.cheering => (
      '星星眼欢呼',
      'Cheering',
      '扫库完成、收藏影片与解锁观影里程碑。',
      'Scan complete, favorites & viewing milestones.',
    ),
    FiraMascotPose.sad => (
      '失落叹气',
      'Sad',
      '空片库或离线媒体不可达时的温柔提示。',
      'Empty library or unreachable offline file.',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnim ? Duration.zero : FiraDurations.fast;
    final selectedIcon = _brandIcons[selectedIconIndex.clamp(0, 2)];
    final poseInfo = _poseMeta(selectedPose);

    return Container(
      key: const Key('about_brand_gallery_content'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.md,
        FiraSpacing.xs,
        FiraSpacing.md,
        FiraSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: colors.hairlineBorder),
          const SizedBox(height: FiraSpacing.md),
          Text(
            isZh ? '应用徽标系列 (3 款)' : 'App Icon Editions (3)',
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (var i = 0; i < _brandIcons.length; i++)
                _GalleryTile(
                  selected: i == selectedIconIndex,
                  duration: duration,
                  onTap: () => onSelectIcon(i),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(FiraRadius.sm),
                        child: Image.asset(
                          _brandIcons[i].$1,
                          width: 48,
                          height: 48,
                          fit: BoxFit.cover,
                          cacheWidth: 128,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.local_fire_department_rounded,
                            size: 36,
                            color: colors.accent,
                          ),
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs + 2),
                      Text(
                        isZh ? _brandIcons[i].$2 : _brandIcons[i].$3,
                        style: textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs + 2),
          Text(
            isZh ? selectedIcon.$4 : selectedIcon.$5,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          Text(
            isZh ? '8 态烈焰小狮情绪插画' : '8-Pose Flame Lion Mascot',
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (final pose in FiraMascotPose.values)
                _GalleryTile(
                  selected: pose == selectedPose,
                  duration: duration,
                  onTap: () => onSelectPose(pose),
                  child: SizedBox(
                    width: 66,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FiraMascot(pose: pose, size: 46),
                        const SizedBox(height: FiraSpacing.xs),
                        Text(
                          isZh ? _poseMeta(pose).$1 : _poseMeta(pose).$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: textTheme.labelSmall?.copyWith(
                            fontWeight: pose == selectedPose
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(FiraRadius.sm),
              border: Border.all(
                color: colors.accent.withValues(alpha: 0.2),
                width: 0.75,
              ),
            ),
            child: Row(
              children: [
                FiraMascot(pose: selectedPose, size: 36),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    '${isZh ? poseInfo.$1 : poseInfo.$2} · ${isZh ? poseInfo.$3 : poseInfo.$4}',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurface,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    required this.selected,
    required this.duration,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final Duration duration;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(FiraRadius.md),
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.sm + 2,
          vertical: FiraSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: selected
              ? colors.accent.withValues(alpha: 0.12)
              : colors.surfaceElevated,
          borderRadius: BorderRadius.circular(FiraRadius.md),
          border: Border.all(
            color: selected ? colors.accent : colors.hairlineBorder,
            width: selected ? 1.2 : 0.75,
          ),
        ),
        child: child,
      ),
    );
  }
}
