// 媒体库健康检查与重复片源清理页（重复版本 / 缺失海报 / 未匹配元数据 / 失效文件）。

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../player/bluray_runtime.dart';
import '../sources/bluray_folder_opener.dart';
import 'enrich_review_sheet.dart';
import 'fix_match_dialog.dart';
import 'match_workbench_page.dart';

String _healthL10n(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => switch (locale.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};

String _inferHealthIssueKind(FiraHealthIssueItem item) {
  final combined = '${item.title} ${item.path}'.toLowerCase();
  if (RegExp(r'\bs\d{1,2}\s*e\d{1,3}\b|season\s*\d+|第\s*\d+\s*季').hasMatch(
    combined,
  )) {
    return 'series';
  }
  return 'movie';
}

class LibraryHealthPage extends ConsumerStatefulWidget {
  const LibraryHealthPage({super.key});

  @override
  ConsumerState<LibraryHealthPage> createState() => _LibraryHealthPageState();
}

class _LibraryHealthPageState extends ConsumerState<LibraryHealthPage> {
  bool _busy = false;

  String _formatSize(int bytes) {
    if (bytes <= 0) return '—';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    return '${(bytes / mb).toStringAsFixed(0)} MB';
  }

  void _refreshAll() {
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(healthSummaryProvider);
    ref.invalidate(healthDuplicatesProvider);
    ref.invalidate(healthIssuesProvider('missing_poster'));
    ref.invalidate(healthIssuesProvider('unmatched_metadata'));
    ref.invalidate(healthIssuesProvider('missing_file'));
    ref.invalidate(healthIssuesProvider('optical_disc'));
  }

  Future<void> _removeDuplicate(
    FiraDuplicateVideoEntry entry, {
    required bool deleteFromDisk,
  }) async {
    final l10n = AppLocalizations.of(context);
    if (deleteFromDisk) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.healthDeleteConfirmTitle),
          content: Text('${l10n.healthDeleteConfirmBody}\n\n${entry.path}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.connectCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l10n.healthDeleteFile),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(firaCoreProvider)
          .healthRemoveFile(
            fileId: entry.fileId,
            deleteFromDisk: deleteFromDisk,
          );
      _refreshAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pruneMissing() async {
    setState(() => _busy = true);
    try {
      final removed = await ref.read(firaCoreProvider).healthPruneMissing();
      _refreshAll();
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context).healthPruneMissing}: $removed')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enrichItem(int itemId) async {
    setState(() => _busy = true);
    try {
      await ref.read(firaCoreProvider).enrichMediaItem(itemId);
      _refreshAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openMatchWorkbench() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const MatchWorkbenchPage()),
    );
    if (mounted) _refreshAll();
  }

  Future<void> _pickMatchForIssue(FiraHealthIssueItem item) async {
    FiraMediaItem targetItem;
    try {
      final detail = await ref.read(firaCoreProvider).getMediaDetail(item.itemId);
      if (detail != null) {
        targetItem = detail.summary;
      } else {
        targetItem = FiraMediaItem(
          id: item.itemId,
          uid: 'health-${item.itemId}',
          kind: _inferHealthIssueKind(item),
          title: item.title,
          year: item.year,
          durationMs: 0,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
      }
    } catch (_) {
      targetItem = FiraMediaItem(
        id: item.itemId,
        uid: 'health-${item.itemId}',
        kind: _inferHealthIssueKind(item),
        title: item.title,
        year: item.year,
        durationMs: 0,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );
    }
    if (!mounted) return;
    final res = await showFixMatchDialog(
      context,
      item: targetItem,
      initialKind: targetItem.kind,
      rawFilePath: item.path,
      autoSearchOnOpen: true,
    );
    if (res != null && mounted) _refreshAll();
  }

  Future<void> _enrichAllPending() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final stats = await ref.read(firaCoreProvider).enrichLibrary();
      _refreshAll();
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              l10n.healthBatchScrapeDone(
                stats.autoApplied,
                stats.pendingReview,
                stats.noMatch,
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final canPop = Navigator.of(context).canPop();
    final summary =
        ref.watch(healthSummaryProvider).asData?.value ??
        const FiraHealthSummary();
    final opticalItems =
        ref.watch(healthIssuesProvider('optical_disc')).asData?.value ??
        const <FiraHealthIssueItem>[];

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FiraPageHeader(
                leading: canPop
                    ? IconButton(
                        key: const Key('library_health_back_btn'),
                        tooltip: l10n.playerBack,
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded),
                      )
                    : null,
                title: l10n.healthTitle,
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.lg,
                  gutter,
                  FiraSpacing.sm,
                ),
                actions: [
                  IconButton(
                    key: const Key('library_health_refresh_btn'),
                    tooltip: l10n.connectRefresh,
                    onPressed: _busy ? null : _refreshAll,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                child: TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerColor: colors.hairlineBorder,
                  tabs: [
                    Tab(
                      text:
                          '${l10n.healthDuplicates} (${summary.duplicateGroupCount})',
                    ),
                    Tab(
                      text:
                          '${l10n.healthMissingPosters} (${summary.missingPosterCount + summary.unmatchedMetadataCount})',
                    ),
                    Tab(
                      text:
                          '${l10n.healthMissingFiles} (${summary.missingFileCount})',
                    ),
                    Tab(
                      key: const Key('health_tab_optical_disc'),
                      text: _healthL10n(
                        locale,
                        en: 'Optical / BDMV (${opticalItems.length})',
                        zhHans: '光盘 / BDMV (${opticalItems.length})',
                        zhHant: '光碟 / BDMV (${opticalItems.length})',
                        ja: '光ディスク / BDMV (${opticalItems.length})',
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.md,
                  gutter,
                  FiraSpacing.sm,
                ),
                child: Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.sm,
                  children: [
                    FiraMetaTag(
                      label:
                          '${l10n.healthDuplicates}: ${summary.duplicateGroupCount}',
                    ),
                    FiraMetaTag(
                      label:
                          '${l10n.healthMissingPosters}: ${summary.missingPosterCount}',
                    ),
                    FiraMetaTag(
                      label:
                          '${l10n.healthUnmatched}: ${summary.unmatchedMetadataCount}',
                    ),
                    FiraMetaTag(
                      label:
                          '${l10n.healthMissingFiles}: ${summary.missingFileCount}',
                      tone: summary.missingFileCount > 0
                          ? FiraMetaTagTone.danger
                          : FiraMetaTagTone.neutral,
                    ),
                    FiraMetaTag(
                      label: _healthL10n(
                        locale,
                        en: 'Optical / BDMV: ${opticalItems.length}',
                        zhHans: '蓝光 / 光盘: ${opticalItems.length}',
                        zhHant: '藍光 / 光碟: ${opticalItems.length}',
                        ja: 'Blu-ray / ディスク: ${opticalItems.length}',
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.hairlineBorder),
              Expanded(
                child: TabBarView(
                  children: [
                    _buildDuplicatesTab(l10n, colors),
                    _buildMetadataTab(l10n, colors),
                    _buildMissingFilesTab(l10n, colors),
                    _buildOpticalDiscTab(colors, locale, opticalItems),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDuplicatesTab(AppLocalizations l10n, FiraColors colors) {
    final dupsAsync = ref.watch(healthDuplicatesProvider);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return dupsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (groups) {
        final Widget content = groups.isEmpty
            ? Center(
                key: const ValueKey('health_dups_empty'),
                child: Text(
                  l10n.healthAllGood,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            : ListView.builder(
                key: ValueKey('health_dups_${groups.length}'),
                padding: const EdgeInsets.all(FiraSpacing.lg),
                itemCount: groups.length,
                itemBuilder: (context, index) {
                  final group = groups[index];
                  return FiraSurfaceCard(
                    margin: const EdgeInsets.only(bottom: FiraSpacing.md),
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            group.year != null
                                ? '${group.title} (${group.year})'
                                : group.title,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: FiraSpacing.sm),
                          for (final entry in group.entries)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Wrap(
                                spacing: FiraSpacing.xs,
                                runSpacing: FiraSpacing.xs,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (entry.suggestedKeep)
                                    FiraMetaTag(
                                      label: l10n.healthRecommendedKeep,
                                      tone: FiraMetaTagTone.success,
                                    ),
                                  if (entry.resolutionBadge != null)
                                    FiraMetaTag(label: entry.resolutionBadge!),
                                  if (entry.hdrBadge != null)
                                    FiraMetaTag(label: entry.hdrBadge!),
                                  if (entry.videoCodec != null)
                                    FiraMetaTag(
                                      label: entry.videoCodec!.toUpperCase(),
                                    ),
                                  Text(_formatSize(entry.sizeBytes)),
                                ],
                              ),
                              subtitle: Text(
                                '${entry.sourceName} · ${entry.path}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Wrap(
                                spacing: 0,
                                children: [
                                  TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _removeDuplicate(
                                            entry,
                                            deleteFromDisk: false,
                                          ),
                                    child: Text(l10n.healthRemoveEntry),
                                  ),
                                  if (!entry.suggestedKeep)
                                    TextButton(
                                      onPressed: _busy
                                          ? null
                                          : () => _removeDuplicate(
                                              entry,
                                              deleteFromDisk: true,
                                            ),
                                      child: Text(
                                        l10n.healthDeleteFile,
                                        style: TextStyle(color: colors.danger),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              );
        return AnimatedSwitcher(
          duration: disableAnimations ? Duration.zero : FiraDurations.fast,
          switchInCurve: Curves.easeOutCubic,
          child: content,
        );
      },
    );
  }

  Widget _buildMetadataTab(AppLocalizations l10n, FiraColors colors) {
    final posters =
        ref.watch(healthIssuesProvider('missing_poster')).asData?.value ??
        const <FiraHealthIssueItem>[];
    final unmatched =
        ref.watch(healthIssuesProvider('unmatched_metadata')).asData?.value ??
        const <FiraHealthIssueItem>[];
    final pendingCount =
        ref.watch(enrichCandidatesProvider).asData?.value.length ?? 0;
    final combined = <int, FiraHealthIssueItem>{};
    for (final item in [...posters, ...unmatched]) {
      combined.putIfAbsent(item.itemId, () => item);
    }
    final list = combined.values.toList();
    if (list.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.healthAllGood,
              style: Theme.of(
                context,
              ).textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: FiraSpacing.md),
            OutlinedButton.icon(
              key: const Key('health_open_match_workbench_btn'),
              onPressed: _busy ? null : _openMatchWorkbench,
              icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
              label: Text(l10n.workbenchOpenButton),
            ),
          ],
        ),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            FiraSpacing.lg,
            FiraSpacing.md,
            FiraSpacing.lg,
            FiraSpacing.xs,
          ),
          child: Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            alignment: WrapAlignment.end,
            children: [
              FilledButton.icon(
                key: const Key('health_batch_enrich_btn'),
                onPressed: _busy ? null : _enrichAllPending,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(l10n.healthBatchScrapeAll),
              ),
              OutlinedButton.icon(
                key: const Key('health_open_match_workbench_btn'),
                onPressed: _busy ? null : _openMatchWorkbench,
                icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
                label: Text(l10n.workbenchOpenButton),
              ),
              if (pendingCount > 0)
                OutlinedButton.icon(
                  key: const Key('health_open_review_queue_btn'),
                  onPressed: _busy
                      ? null
                      : () => showEnrichReviewSheet(context),
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: Text(l10n.healthReviewQueueCount(pendingCount)),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            itemCount: list.length,
            separatorBuilder: (_, _) =>
                Divider(height: 1, color: colors.hairlineBorder),
            itemBuilder: (context, index) {
              final item = list[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  item.year != null
                      ? '${item.title} (${item.year})'
                      : item.title,
                ),
                subtitle: Text(
                  item.path.isEmpty
                      ? item.detail
                      : '${item.detail} · ${item.path}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Wrap(
                  spacing: FiraSpacing.xs,
                  children: [
                    OutlinedButton(
                      key: Key('health_pick_match_${item.itemId}'),
                      onPressed: _busy ? null : () => _pickMatchForIssue(item),
                      child: Text(l10n.workbenchPickMatch),
                    ),
                    FilledButton.tonal(
                      onPressed: _busy ? null : () => _enrichItem(item.itemId),
                      child: Text(l10n.healthEnrichItem),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildOpticalDiscTab(
    FiraColors colors,
    Locale locale,
    List<FiraHealthIssueItem> items,
  ) {
    final bdStatus = BlurayRuntimeManager.instance.lastStatus;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            FiraSpacing.lg,
            FiraSpacing.md,
            FiraSpacing.lg,
            FiraSpacing.xs,
          ),
          child: FiraSurfaceCard(
            padding: EdgeInsets.zero,
            child: Material(
              type: MaterialType.transparency,
              borderRadius: BorderRadius.circular(FiraRadius.card),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: Icon(Icons.album_rounded, color: colors.onSurfaceVariant),
                title: Text(
                  _healthL10n(
                    locale,
                    en: 'Blu-ray / ISO Disc Menu Runtime',
                    zhHans: '蓝光原盘 / ISO 导航菜单状态',
                    zhHant: '藍光原盤 / ISO 導覽選單狀態',
                    ja: 'Blu-ray / ISO ディスクメニューランタイム',
                  ),
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  bdStatus == null
                      ? _healthL10n(
                          locale,
                          en: 'Supports local BDMV folders and .iso full interactive disc menus (see Settings for JRE 21 runtime status)',
                          zhHans: '支持本地 BDMV 文件夹与 .iso 原盘完整交互菜单（可在设置中查看 JRE 21 运行时详情）',
                          zhHant: '支援本機 BDMV 資料夾與 .iso 原盤完整互動選單（可在設定中檢視 JRE 21 執行環境詳情）',
                          ja: 'ローカル BDMV フォルダーと .iso フルメニュー再生に対応（設定で JRE 21 の状態を確認）',
                        )
                      : bdStatus.hasBundledJre
                      ? _healthL10n(
                          locale,
                          en: 'Built-in JRE ${bdStatus.activeJava?.majorVersion ?? 21} · HDMV & BD-J ready',
                          zhHans: '内置极简 JRE ${bdStatus.activeJava?.majorVersion ?? 21} (免配置) · HDMV & BD-J 已就绪',
                          zhHant: '內建精簡 JRE ${bdStatus.activeJava?.majorVersion ?? 21}（免設定）· HDMV & BD-J 已就緒',
                          ja: '内蔵 JRE ${bdStatus.activeJava?.majorVersion ?? 21} · HDMV & BD-J 利用可能',
                        )
                      : bdStatus.canPlayBdjMenu
                      ? _healthL10n(
                          locale,
                          en: 'HDMV & BD-J full disc menus ready',
                          zhHans: 'HDMV & BD-J 完整导航菜单已就绪',
                          zhHant: 'HDMV & BD-J 完整導覽選單已就緒',
                          ja: 'HDMV & BD-J フルディスクメニュー利用可能',
                        )
                      : _healthL10n(
                          locale,
                          en: 'HDMV menus & native BDMV Title/Chapter navigation available',
                          zhHans: 'HDMV 菜单与原生 BDMV 标题/章节导航可用',
                          zhHant: 'HDMV 選單與原生 BDMV 標題/章節導覽可用',
                          ja: 'HDMV メニューおよび BDMV タイトル/チャプター選択が利用可能',
                        ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: OutlinedButton.icon(
                  key: const Key('health_open_disc_picker_btn'),
                  onPressed: _busy
                      ? null
                      : () => showOpticalDiscPickerAndOpen(context),
                  icon: const Icon(Icons.folder_special_rounded, size: 16),
                  label: Text(
                    _healthL10n(
                      locale,
                      en: 'Open Disc',
                      zhHans: '打开光盘',
                      zhHant: '開啟光碟',
                      ja: 'ディスクを開く',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    _healthL10n(
                      locale,
                      en: 'No BDMV folders or optical disc ISO images indexed yet',
                      zhHans: '当前片库暂无已入库的 BDMV 原盘或 ISO 镜像',
                      zhHant: '目前片庫尚無已入庫的 BDMV 原盤或 ISO 映像檔',
                      ja: 'インデックス済みの BDMV フォルダーや ISO イメージはありません',
                    ),
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(FiraSpacing.lg),
                  itemCount: items.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: colors.hairlineBorder),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final lowerPath = item.path.toLowerCase();
                    final isIso = lowerPath.endsWith('.iso');
                    final canLaunchLocal =
                        item.path.isNotEmpty &&
                        (File(item.path).existsSync() ||
                            Directory(item.path).existsSync());
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.album_rounded,
                        color: colors.onSurfaceVariant,
                      ),
                      title: Wrap(
                        spacing: FiraSpacing.xs,
                        runSpacing: FiraSpacing.xxs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            item.year != null
                                ? '${item.title} (${item.year})'
                                : item.title,
                          ),
                          FiraMetaTag(label: isIso ? 'BD-ISO' : 'BDMV'),
                        ],
                      ),
                      subtitle: Text(
                        item.path.isEmpty
                            ? item.detail
                            : '${item.detail} · ${item.path}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: canLaunchLocal
                          ? FilledButton.tonalIcon(
                              onPressed: _busy
                                  ? null
                                  : () => openLocalOpticalDisc(
                                      context,
                                      item.path,
                                    ),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                              ),
                              label: Text(
                                _healthL10n(
                                  locale,
                                  en: 'Disc Menu',
                                  zhHans: '原盘菜单',
                                  zhHant: '原盤選單',
                                  ja: 'ディスクメニュー',
                                ),
                              ),
                            )
                          : null,
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMissingFilesTab(AppLocalizations l10n, FiraColors colors) {
    final missingAsync = ref.watch(healthIssuesProvider('missing_file'));
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return missingAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (items) {
        final Widget content = items.isEmpty
            ? Center(
                key: const ValueKey('health_missing_empty'),
                child: Text(
                  l10n.healthAllGood,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            : Column(
                key: ValueKey('health_missing_${items.length}'),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _pruneMissing,
                        icon: const Icon(
                          Icons.cleaning_services_rounded,
                          size: 18,
                        ),
                        label: Text(l10n.healthPruneMissing),
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.lg,
                      ),
                      itemCount: items.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: colors.hairlineBorder),
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.broken_image_outlined,
                            color: colors.danger,
                          ),
                          title: Text(item.title),
                          subtitle: Text(
                            item.path.isEmpty ? item.detail : item.path,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
        return AnimatedSwitcher(
          duration: disableAnimations ? Duration.zero : FiraDurations.fast,
          switchInCurve: Curves.easeOutCubic,
          child: content,
        );
      },
    );
  }
}