// Segmented color-coded storage overview bar, legend & one-click Clear All
// Caches control (adapted from lekis-music `_StorageOverviewCard`).

import 'package:material_ui/material_ui.dart';

import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import 'storage_cache_helpers.dart';

/// Single category slice rendered inside [FiraStorageOverviewBar].
@immutable
class FiraStorageSegment {
  const FiraStorageSegment({
    required this.keyId,
    required this.label,
    required this.bytes,
    required this.color,
  });

  final String keyId;
  final String label;
  final int bytes;
  final Color color;
}

/// Visual proportional bar + dot legend + compact one-click Clear All Caches
/// action (clears image, preview, and GPU shader caches while keeping offline
/// downloads & library DB untouched).
class FiraStorageOverviewBar extends StatelessWidget {
  const FiraStorageOverviewBar({
    super.key,
    required this.imageCacheBytes,
    required this.shaderCacheBytes,
    this.blockCacheBytes = 0,
    this.offlineBytes = 0,
    this.loading = false,
    this.clearingAll = false,
    this.onClearAllCaches,
  });

  final int imageCacheBytes;
  final int shaderCacheBytes;
  final int blockCacheBytes;
  final int offlineBytes;
  final bool loading;
  final bool clearingAll;
  final VoidCallback? onClearAllCaches;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    final safeImage = imageCacheBytes > 0 ? imageCacheBytes : 0;
    final safeShader = shaderCacheBytes > 0 ? shaderCacheBytes : 0;
    final safeBlock = blockCacheBytes > 0 ? blockCacheBytes : 0;
    final safeOffline = offlineBytes > 0 ? offlineBytes : 0;
    final clearableBytes = safeImage + safeShader + safeBlock;
    final totalBytes = clearableBytes + safeOffline;

    final segments = <FiraStorageSegment>[
      FiraStorageSegment(
        keyId: 'image_cache',
        label: FiraLocaleText.resolve(
          locale,
          en: 'Image & Preview',
          zhHans: '封面与预览缓存',
          zhHant: '封面與預覽快取',
          ja: '画像・プレビュー',
        ),
        bytes: safeImage,
        color: colors.accent,
      ),
      FiraStorageSegment(
        keyId: 'shader_cache',
        label: FiraLocaleText.resolve(
          locale,
          en: 'GPU Shaders',
          zhHans: 'GPU 着色器',
          zhHant: 'GPU 著色器',
          ja: 'GPU シェーダー',
        ),
        bytes: safeShader,
        color: colors.cinemaCyan,
      ),
      FiraStorageSegment(
        keyId: 'block_cache',
        label: FiraLocaleText.resolve(
          locale,
          en: 'Disk Block Cache',
          zhHans: '磁盘块缓存',
          zhHant: '磁碟區塊快取',
          ja: 'ディスクブロックキャッシュ',
        ),
        bytes: safeBlock,
        color: colors.success,
      ),
      FiraStorageSegment(
        keyId: 'offline_downloads',
        label: FiraLocaleText.resolve(
          locale,
          en: 'Offline Downloads',
          zhHans: '离线下载',
          zhHant: '離線下載',
          ja: 'オフライン保存',
        ),
        bytes: safeOffline,
        color: colors.flameGold,
      ),
    ];

    final totalValueText = loading
        ? '…'
        : FiraLocaleText.resolve(
            locale,
            en: 'Total ${formatCacheSize(totalBytes)}',
            zhHans: '总计 ${formatCacheSize(totalBytes)}',
            zhHant: '總計 ${formatCacheSize(totalBytes)}',
            ja: '合計 ${formatCacheSize(totalBytes)}',
          );

    final clearAllTooltip = FiraLocaleText.resolve(
      locale,
      en: 'Clear image, preview, GPU shader & disk block caches (keeps offline downloads & DB)',
      zhHans: '一键清理图片、预览、着色器与磁盘块缓存（保留离线下载与片库数据库）',
      zhHant: '一鍵清理圖片、預覽、著色器與磁碟區塊快取（保留離線下載與片庫資料庫）',
      ja: '画像・プレビュー・シェーダー・ディスクブロックキャッシュを一括削除（オフライン保存と DB は保持）',
    );
    final clearAllLabel = FiraLocaleText.resolve(
      locale,
      en: 'Clear All Caches',
      zhHans: '一键清理缓存',
      zhHant: '一鍵清理快取',
      ja: 'キャッシュ一括削除',
    );
    final canClearAll =
        onClearAllCaches != null && !clearingAll && clearableBytes > 0;

    return Container(
      key: const Key('settings_storage_overview_bar'),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: colors.hairlineBorder, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  totalValueText,
                  key: const Key('settings_storage_overview_total'),
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (onClearAllCaches != null)
                Tooltip(
                  message: clearAllTooltip,
                  child: TextButton.icon(
                    key: const Key('settings_clear_all_caches_btn'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.sm,
                        vertical: FiraSpacing.xs,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      foregroundColor: canClearAll
                          ? colors.accent
                          : colors.onSurfaceVariant,
                    ),
                    onPressed: canClearAll ? onClearAllCaches : null,
                    icon: clearingAll
                        ? const SizedBox.square(
                            dimension: 13,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.delete_sweep_outlined, size: 15),
                    label: Text(
                      clearAllLabel,
                      style: textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs + 2),
          ClipRRect(
            borderRadius: BorderRadius.circular(FiraRadius.xs),
            child: SizedBox(
              key: const Key('settings_storage_overview_track'),
              height: 8,
              child: totalBytes <= 0
                  ? ColoredBox(color: colors.outline)
                  : Row(
                      children: [
                        for (final seg in segments)
                          if (seg.bytes > 0)
                            Expanded(
                              flex: (seg.bytes * 1000 / totalBytes)
                                  .round()
                                  .clamp(1, 1000),
                              child: ColoredBox(
                                key: Key('storage_bar_seg_${seg.keyId}'),
                                color: seg.color,
                              ),
                            ),
                      ],
                    ),
            ),
          ),
          if (totalBytes > 0) ...[
            const SizedBox(height: FiraSpacing.xs + 2),
            Wrap(
              spacing: FiraSpacing.md,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final seg in segments)
                  if (seg.bytes > 0)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: seg.color,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '${seg.label} · ${formatCacheSize(seg.bytes)}',
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
