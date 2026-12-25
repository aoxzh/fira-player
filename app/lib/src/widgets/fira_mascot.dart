// 焰狮影院（Fira Player）8 态烈焰小狮情绪插画与品牌徽标组件。

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'fira_motion.dart';

/// 烈焰小狮情绪姿势枚举（按语境而非页面选择）。
enum FiraMascotPose {
  /// 开心起舞：首次欢迎、添加片源引导。
  happy('happy'),

  /// 烈焰咆哮：硬解/超分开启、品牌高光、重试激励。
  roaring('roaring'),

  /// 展翅飞翔：扫描、刮削、加载缓冲中。
  flying('flying'),

  /// 托腮思考：搜索无结果、待确认刮削队列、帮助提示。
  thinking('thinking'),

  /// 蜷缩睡觉：睡眠定时、空观影历史、空闲状态。
  sleeping('sleeping'),

  /// 惊讶警觉：播放错误、网络中断、鉴权异常。
  shocked('shocked'),

  /// 星星眼欢呼：扫描完成、收藏、达成里程碑。
  cheering('cheering'),

  /// 失落叹气：空片库、文件移走或离线不可达。
  sad('sad');

  const FiraMascotPose(this.file);

  final String file;

  String get asset => 'assets/brand/mascot/$file.webp';
}

/// 透明底烈焰狮情绪插画（已做无灰影精修，适配浅色、深色与 OLED 纯黑）。
class FiraMascot extends StatelessWidget {
  const FiraMascot({
    super.key,
    required this.pose,
    this.size = 136,
    this.semanticLabel,
    this.excludeFromSemantics = true,
  });

  final FiraMascotPose pose;
  final double size;
  final String? semanticLabel;
  final bool excludeFromSemantics;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    return SizedBox.square(
      dimension: size,
      child: Image.asset(
        pose.asset,
        width: size,
        height: size,
        fit: BoxFit.contain,
        cacheWidth: (size * dpr).round().clamp(1, 512),
        filterQuality: FilterQuality.medium,
        semanticLabel: semanticLabel ?? 'Fira Mascot',
        excludeFromSemantics: excludeFromSemantics,
        errorBuilder: (context, error, stack) => DecoratedBox(
          decoration: BoxDecoration(
            color: colors.accentSoft,
            borderRadius: BorderRadius.circular(FiraRadius.lg),
          ),
          child: Icon(
            Icons.local_fire_department_rounded,
            size: size * 0.45,
            color: colors.accent,
          ),
        ),
      ),
    );
  }
}

/// 焰狮影院主品牌圆角图标。
class FiraBrandMark extends StatelessWidget {
  const FiraBrandMark({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    return SizedBox.square(
      dimension: size,
      child: Image.asset(
        'assets/brand/mark.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        cacheWidth: (size * dpr).round().clamp(1, 512),
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, error, stack) => Icon(
          Icons.play_circle_filled_rounded,
          size: size,
          color: context.firaColors.accent,
        ),
      ),
    );
  }
}

/// 统一空状态组件：烈焰小狮情绪插画 + 标题 + 说明 + 可选主次操作。
class FiraEmptyState extends StatelessWidget {
  const FiraEmptyState({
    super.key,
    required this.pose,
    required this.title,
    this.body,
    this.primaryAction,
    this.secondaryAction,
    this.mascotSize = 152,
  });

  final FiraMascotPose pose;
  final String title;
  final String? body;
  final Widget? primaryAction;
  final Widget? secondaryAction;
  final double mascotSize;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(FiraSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FiraEntrance(
                staggerIndex: 0,
                offset: const Offset(0, 12),
                beginScale: 0.94,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    IgnorePointer(
                      child: Container(
                        width: mascotSize * 1.15,
                        height: mascotSize * 1.15,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              colors.accentSoft.withValues(alpha: 0.65),
                              colors.accentSoft.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ),
                    FiraMascot(pose: pose, size: mascotSize),
                  ],
                ),
              ),
              const SizedBox(height: FiraSpacing.lg),
              FiraEntrance(
                staggerIndex: 1,
                offset: const Offset(0, 10),
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              if (body != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                FiraEntrance(
                  staggerIndex: 2,
                  offset: const Offset(0, 10),
                  child: Text(
                    body!,
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.55,
                    ),
                  ),
                ),
              ],
              if (primaryAction != null || secondaryAction != null) ...[
                const SizedBox(height: FiraSpacing.xl),
                FiraEntrance(
                  staggerIndex: 3,
                  offset: const Offset(0, 10),
                  child: Wrap(
                    spacing: FiraSpacing.md,
                    runSpacing: FiraSpacing.sm,
                    alignment: WrapAlignment.center,
                    children: [?primaryAction, ?secondaryAction],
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
