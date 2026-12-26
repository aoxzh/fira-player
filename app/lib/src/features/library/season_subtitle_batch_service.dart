// 整季在线字幕批量搜索、下载与持久化编排服务（FNTV P1 #6）。
//
// 复用已验证的 `FiraCoreService` + `FiraPlayerBridgeExt`（`searchOnlineSubtitles` /
// `downloadOnlineSubtitle`）+ `materializeOnlineSubtitleTrack` + `DownloadedSubtitleStore`，
// 提供有界并发（默认 2、上限 3）、任务取消、已有字幕跳过、双语/热度/哈希优先排序、
// 逐集进度回调与 `firaTaskProgressProvider` 同步。

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../bridge/task_progress_provider.dart';
import '../player/player_online_subtitle_sheet.dart';
import '../player/player_subtitle_lifecycle.dart';

/// 整季批量字幕首选语言选项。
enum SeasonSubtitleLanguageOption {
  zhHans,
  zhHant,
  english,
  dualZhEn,
  japanese;

  /// 将语言选项映射为后端在线字幕聚合查询所需的规范语言代码列表。
  List<String> get queryLanguageCodes => switch (this) {
    SeasonSubtitleLanguageOption.zhHans => const ['zh-cn'],
    SeasonSubtitleLanguageOption.zhHant => const ['zh-tw'],
    SeasonSubtitleLanguageOption.english => const ['en'],
    SeasonSubtitleLanguageOption.dualZhEn => const ['zh-cn', 'en'],
    SeasonSubtitleLanguageOption.japanese => const ['ja'],
  };
}

/// 根据当前界面 Locale 计算默认勾选的批量字幕语言集合。
Set<SeasonSubtitleLanguageOption> defaultSeasonSubtitleLanguages(
  String languageCode, {
  String? scriptCode,
  String? countryCode,
}) {
  switch (languageCode.toLowerCase()) {
    case 'ja':
      return {SeasonSubtitleLanguageOption.japanese};
    case 'zh':
      final isHant =
          scriptCode == 'Hant' ||
          countryCode == 'TW' ||
          countryCode == 'HK' ||
          countryCode == 'MO';
      return {
        isHant
            ? SeasonSubtitleLanguageOption.zhHant
            : SeasonSubtitleLanguageOption.zhHans,
      };
    default:
      return {SeasonSubtitleLanguageOption.english};
  }
}

/// 将用户勾选的语言选项集合去重展开为按优先级排序的查询语言代码列表。
List<String> expandSeasonSubtitleQueryLanguages(
  Iterable<SeasonSubtitleLanguageOption> selected,
) {
  final out = <String>[];
  final seen = <String>{};
  for (final opt in selected) {
    for (final code in opt.queryLanguageCodes) {
      if (seen.add(code)) {
        out.add(code);
      }
    }
  }
  return out.isEmpty ? const ['zh-cn', 'en'] : out;
}

/// 整季批量字幕任务取消令牌。
class SeasonSubtitleBatchCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }
}

/// 单集在批量字幕任务中的状态。
enum EpisodeSubtitleBatchStatus {
  pending,
  running,
  matched,
  skipped,
  notFound,
  failed,
  cancelled,
}

/// 单集批量字幕处理结果。
@immutable
class EpisodeSubtitleBatchOutcome {
  const EpisodeSubtitleBatchOutcome({
    required this.episode,
    required this.status,
    this.subtitleTitle,
    this.provider,
    this.language,
    this.savedPath,
    this.message,
  });

  final FiraMediaItem episode;
  final EpisodeSubtitleBatchStatus status;
  final String? subtitleTitle;
  final String? provider;
  final String? language;
  final String? savedPath;
  final String? message;

  EpisodeSubtitleBatchOutcome copyWith({
    EpisodeSubtitleBatchStatus? status,
    String? subtitleTitle,
    String? provider,
    String? language,
    String? savedPath,
    String? message,
  }) => EpisodeSubtitleBatchOutcome(
    episode: episode,
    status: status ?? this.status,
    subtitleTitle: subtitleTitle ?? this.subtitleTitle,
    provider: provider ?? this.provider,
    language: language ?? this.language,
    savedPath: savedPath ?? this.savedPath,
    message: message ?? this.message,
  );
}

/// 整季批量字幕下载请求参数。
@immutable
class SeasonSubtitleBatchRequest {
  const SeasonSubtitleBatchRequest({
    required this.seriesId,
    required this.seriesTitle,
    required this.seasonNo,
    required this.episodes,
    this.languages = const {SeasonSubtitleLanguageOption.zhHans},
    this.skipExisting = true,
    this.maxConcurrency = 2,
    this.cacheDirOverride,
  });

  final int seriesId;
  final String seriesTitle;
  final int seasonNo;
  final List<FiraMediaItem> episodes;
  final Set<SeasonSubtitleLanguageOption> languages;
  final bool skipExisting;
  final int maxConcurrency;
  final Directory? cacheDirOverride;
}

/// 整季批量字幕下载实时快照。
@immutable
class SeasonSubtitleBatchSnapshot {
  const SeasonSubtitleBatchSnapshot({
    this.seriesId,
    this.seriesTitle = '',
    this.seasonNo,
    this.running = false,
    this.cancelled = false,
    this.total = 0,
    this.completed = 0,
    this.matched = 0,
    this.skipped = 0,
    this.failed = 0,
    this.currentEpisodeLabel = '',
    this.outcomes = const <EpisodeSubtitleBatchOutcome>[],
  });

  final int? seriesId;
  final String seriesTitle;
  final int? seasonNo;
  final bool running;
  final bool cancelled;
  final int total;
  final int completed;
  final int matched;
  final int skipped;
  final int failed;
  final String currentEpisodeLabel;
  final List<EpisodeSubtitleBatchOutcome> outcomes;

  double get fraction =>
      total <= 0 ? 0.0 : (completed / total).clamp(0.0, 1.0);

  int get percent => (fraction * 100).round().clamp(0, 100);

  bool get hasRun => total > 0;

  bool matchesSeason(int? targetSeriesId, int? targetSeasonNo) =>
      targetSeriesId != null &&
      targetSeasonNo != null &&
      seriesId == targetSeriesId &&
      seasonNo == targetSeasonNo;
}

/// 格式化单集标签（如 `S01E03 · Title`）。
String formatBatchEpisodeLabel(FiraMediaItem episode, int fallbackIndex) {
  final epNo = episode.episodeNo ?? fallbackIndex;
  final epTag = episode.seasonNo != null
      ? 'S${episode.seasonNo!.toString().padLeft(2, '0')}E${epNo.toString().padLeft(2, '0')}'
      : 'E${epNo.toString().padLeft(2, '0')}';
  final title = episode.title.trim();
  return title.isEmpty ? epTag : '$epTag · $title';
}

final RegExp _dualMarkerPattern = RegExp(
  r'(双语|雙語|中英|简英|繁英|bilingual|dual|chs[&._+\-\s]*eng|cht[&._+\-\s]*eng|sc[&._+\-\s]*en|tc[&._+\-\s]*en|zh[&._+\-\s]*en)',
  caseSensitive: false,
);

bool isDualSubtitleCandidate(FiraOnlineSubtitleResult candidate) {
  final combined =
      '${candidate.fileName} ${candidate.release ?? ''} ${candidate.language}';
  return _dualMarkerPattern.hasMatch(combined);
}

String _normalizeSubtitleLang(String raw) {
  final lower = raw.trim().toLowerCase().replaceAll('_', '-');
  if (lower.isEmpty) return '';
  if (lower.startsWith('zh-tw') ||
      lower.startsWith('zh-hk') ||
      lower.startsWith('zh-hant') ||
      lower == 'cht' ||
      lower == 'zht') {
    return 'zh-tw';
  }
  if (lower.startsWith('zh') || lower == 'chs' || lower == 'chi' || lower == 'zho') {
    return 'zh-cn';
  }
  if (lower.startsWith('en')) return 'en';
  if (lower.startsWith('ja') || lower == 'jpn' || lower == 'jp') return 'ja';
  return lower;
}

int _formatPreferenceScore(String format) => switch (format.trim().toLowerCase()) {
  'ass' => 30,
  'ssa' => 25,
  'srt' => 20,
  'vtt' => 10,
  _ => 0,
};

/// 根据用户选择的语言偏好、文件哈希命中、双语标记、信任来源、下载热度与格式挑选最佳字幕候选。
FiraOnlineSubtitleResult? pickBestBatchSubtitleCandidate(
  List<FiraOnlineSubtitleResult> candidates,
  Set<SeasonSubtitleLanguageOption> preferredLanguages,
) {
  if (candidates.isEmpty) return null;
  final effectivePrefs = preferredLanguages.isEmpty
      ? const {SeasonSubtitleLanguageOption.zhHans}
      : preferredLanguages;
  final wantDual = effectivePrefs.contains(SeasonSubtitleLanguageOption.dualZhEn);
  final queryOrder = expandSeasonSubtitleQueryLanguages(effectivePrefs);

  int langTier(FiraOnlineSubtitleResult item) {
    final norm = _normalizeSubtitleLang(item.language);
    final idx = queryOrder.indexOf(norm);
    if (idx >= 0) return idx;
    // Allow Simplified/Traditional Chinese soft fallback when any Chinese option is selected.
    final wantsChinese =
        queryOrder.contains('zh-cn') || queryOrder.contains('zh-tw');
    if (wantsChinese && (norm == 'zh-cn' || norm == 'zh-tw')) {
      return queryOrder.length;
    }
    return queryOrder.length + 10;
  }

  final sorted = List<FiraOnlineSubtitleResult>.of(candidates);
  sorted.sort((a, b) {
    // 1. Exact moviehash match first.
    if (a.moviehashMatch != b.moviehashMatch) {
      return a.moviehashMatch ? -1 : 1;
    }
    // 2. When Dual ZH+EN is requested, prefer explicit bilingual/dual candidates.
    if (wantDual) {
      final aDual = isDualSubtitleCandidate(a);
      final bDual = isDualSubtitleCandidate(b);
      if (aDual != bDual) return aDual ? -1 : 1;
    }
    // 3. Language preference order.
    final langCmp = langTier(a).compareTo(langTier(b));
    if (langCmp != 0) return langCmp;
    // 4. Trusted uploader flag.
    if (a.fromTrusted != b.fromTrusted) {
      return a.fromTrusted ? -1 : 1;
    }
    // 5. Popularity ranking (downloadCount descending).
    final dlCmp = b.downloadCount.compareTo(a.downloadCount);
    if (dlCmp != 0) return dlCmp;
    // 6. Rating descending.
    final aRating = a.rating ?? 0.0;
    final bRating = b.rating ?? 0.0;
    final ratingCmp = bRating.compareTo(aRating);
    if (ratingCmp != 0) return ratingCmp;
    // 7. Subtitle format preference (ASS > SSA > SRT > VTT).
    return _formatPreferenceScore(
      b.format,
    ).compareTo(_formatPreferenceScore(a.format));
  });
  return sorted.first;
}

/// 检测单集是否已经存在已下载持久化字幕、本地缓存字幕或本地/目标侧车字幕。
Future<bool> episodeHasExistingSubtitles({
  required FiraCoreService core,
  required FiraMediaItem episode,
  List<Directory>? cacheDirs,
}) async {
  // 1. Persisted DownloadedSubtitleStore records in SQLite settings.
  final persisted = await DownloadedSubtitleStore.loadPersisted(
    core,
    itemId: episode.id,
    itemUid: episode.uid,
  );
  if (persisted.isNotEmpty) return true;

  // 2. Cached `item_<id>.*` files in local subtitle directories.
  if (episode.id > 0 && cacheDirs != null && cacheDirs.isNotEmpty) {
    final cached = DownloadedSubtitleStore.scanCachedFilesForItem(
      itemId: episode.id,
      directories: cacheDirs,
    );
    if (cached.isNotEmpty) return true;
  }

  // 3. Target external subtitles or local sidecar files next to the episode video.
  if (episode.id > 0) {
    try {
      final target = await core.resolvePlayback(episode.id);
      if (target != null) {
        if (target.externalSubtitles.isNotEmpty) return true;
        if (!target.viaProxy &&
            DownloadedSubtitleStore.discoverLocalSidecarSubtitles(
              target.uri,
            ).isNotEmpty) {
          return true;
        }
      }
    } catch (_) {
      // Offline/stub cores may not resolve playback; continue gracefully.
    }
  }

  return false;
}

Future<List<Directory>> _resolveSubtitleCacheDirs(Directory? override) async {
  final dirs = <Directory>[];
  if (override != null) {
    dirs.add(
      await DownloadedSubtitleStore.resolvePersistentSubtitlesDir(
        baseDirOverride: override,
      ),
    );
    return dirs;
  }
  try {
    dirs.add(await DownloadedSubtitleStore.resolvePersistentSubtitlesDir());
  } catch (_) {}
  try {
    final support = await getApplicationSupportDirectory().timeout(
      const Duration(milliseconds: 500),
    );
    dirs.add(Directory('${support.path}${Platform.pathSeparator}subtitles'));
  } catch (_) {}
  return dirs;
}

/// 执行整季在线字幕有界并发批量下载，并自动落盘注册到 [DownloadedSubtitleStore]。
///
/// - 有界并发：`request.maxConcurrency.clamp(1, 3)`（默认 2）避免触发字幕源限流；
/// - 取消支持：通过 [cancelToken] 随时安全中止尚未开始的搜索/下载；
/// - 进度同步：每集状态变化即时通过 [onProgress] 与可选 [taskProgress] 推送。
Future<SeasonSubtitleBatchSnapshot> runSeasonSubtitleBatchDownload({
  required FiraCoreService core,
  required SeasonSubtitleBatchRequest request,
  SeasonSubtitleBatchCancelToken? cancelToken,
  ValueChanged<SeasonSubtitleBatchSnapshot>? onProgress,
  FiraTaskProgressNotifier? taskProgress,
  Future<bool> Function(FiraMediaItem episode)? hasExistingSubtitlesOverride,
  Duration? taskAutoHideAfter = FiraTaskProgressNotifier.defaultAutoHideDuration,
}) async {
  final token = cancelToken ?? SeasonSubtitleBatchCancelToken();
  final episodes = request.episodes;
  final total = episodes.length;
  final queryLangs = expandSeasonSubtitleQueryLanguages(request.languages);
  final concurrency = request.maxConcurrency.clamp(1, 3);
  final cacheDirs = await _resolveSubtitleCacheDirs(request.cacheDirOverride);

  final outcomes = List<EpisodeSubtitleBatchOutcome>.generate(
    total,
    (i) => EpisodeSubtitleBatchOutcome(
      episode: episodes[i],
      status: EpisodeSubtitleBatchStatus.pending,
    ),
  );

  var completed = 0;
  var matched = 0;
  var skipped = 0;
  var failed = 0;
  var currentLabel = '';

  SeasonSubtitleBatchSnapshot buildSnapshot({required bool running}) =>
      SeasonSubtitleBatchSnapshot(
        seriesId: request.seriesId,
        seriesTitle: request.seriesTitle,
        seasonNo: request.seasonNo,
        running: running,
        cancelled: token.isCancelled,
        total: total,
        completed: completed,
        matched: matched,
        skipped: skipped,
        failed: failed,
        currentEpisodeLabel: currentLabel,
        outcomes: List<EpisodeSubtitleBatchOutcome>.unmodifiable(outcomes),
      );

  void emitProgress({required bool running}) {
    final snap = buildSnapshot(running: running);
    onProgress?.call(snap);
    if (running) {
      taskProgress?.updateSubtitleBatch(
        done: completed,
        total: total,
        matched: matched,
        skipped: skipped,
        failed: failed,
        currentEpisodeLabel: currentLabel,
      );
    }
  }

  taskProgress?.startSubtitleBatch(
    seriesId: request.seriesId,
    seriesTitle: request.seriesTitle,
    seasonNo: request.seasonNo,
    total: total,
    currentEpisodeLabel: total > 0
        ? formatBatchEpisodeLabel(episodes.first, 1)
        : '',
    onCancel: token.cancel,
  );

  if (total == 0) {
    final emptySnap = buildSnapshot(running: false);
    onProgress?.call(emptySnap);
    taskProgress?.finishSubtitleBatch(
      done: 0,
      total: 0,
      matched: 0,
      skipped: 0,
      failed: 0,
      autoHideAfter: taskAutoHideAfter,
    );
    return emptySnap;
  }

  emitProgress(running: true);

  var nextIndex = 0;

  Future<void> worker() async {
    while (true) {
      if (token.isCancelled) return;
      final idx = nextIndex;
      if (idx >= total) return;
      nextIndex++;

      final ep = episodes[idx];
      final label = formatBatchEpisodeLabel(ep, idx + 1);
      currentLabel = label;
      outcomes[idx] = outcomes[idx].copyWith(
        status: EpisodeSubtitleBatchStatus.running,
      );
      emitProgress(running: true);

      try {
        if (request.skipExisting) {
          final hasSub = hasExistingSubtitlesOverride != null
              ? await hasExistingSubtitlesOverride(ep)
              : await episodeHasExistingSubtitles(
                  core: core,
                  episode: ep,
                  cacheDirs: cacheDirs,
                );
          if (token.isCancelled) {
            outcomes[idx] = outcomes[idx].copyWith(
              status: EpisodeSubtitleBatchStatus.cancelled,
            );
            return;
          }
          if (hasSub) {
            skipped++;
            completed++;
            outcomes[idx] = outcomes[idx].copyWith(
              status: EpisodeSubtitleBatchStatus.skipped,
            );
            emitProgress(running: true);
            continue;
          }
        }

        if (token.isCancelled) {
          outcomes[idx] = outcomes[idx].copyWith(
            status: EpisodeSubtitleBatchStatus.cancelled,
          );
          return;
        }

        final candidates = await core.searchOnlineSubtitles(
          itemId: ep.id > 0 ? ep.id : null,
          title: request.seriesTitle.trim().isNotEmpty
              ? request.seriesTitle.trim()
              : ep.title,
          season: ep.seasonNo ?? request.seasonNo,
          episode: ep.episodeNo ?? (idx + 1),
          languages: queryLangs,
        );

        if (token.isCancelled) {
          outcomes[idx] = outcomes[idx].copyWith(
            status: EpisodeSubtitleBatchStatus.cancelled,
          );
          return;
        }

        final best = pickBestBatchSubtitleCandidate(
          candidates,
          request.languages,
        );
        if (best == null) {
          failed++;
          completed++;
          outcomes[idx] = outcomes[idx].copyWith(
            status: EpisodeSubtitleBatchStatus.notFound,
          );
          emitProgress(running: true);
          continue;
        }

        final download = await core.downloadOnlineSubtitle(
          subtitle: best,
          saveNextToItemId: ep.id > 0 ? ep.id : null,
        );

        if (token.isCancelled) {
          outcomes[idx] = outcomes[idx].copyWith(
            status: EpisodeSubtitleBatchStatus.cancelled,
          );
          return;
        }

        if (download == null) {
          failed++;
          completed++;
          outcomes[idx] = outcomes[idx].copyWith(
            status: EpisodeSubtitleBatchStatus.failed,
            message: 'Download bridge unavailable',
          );
          emitProgress(running: true);
          continue;
        }

        final track = await materializeOnlineSubtitleTrack(
          download,
          language: best.language,
          itemId: ep.id > 0 ? ep.id : null,
          cacheDirOverride: request.cacheDirOverride,
        );
        final resolvedPath = track.uri ? track.id : (download.savedPath ?? '');
        if (resolvedPath.trim().isEmpty) {
          throw StateError('Failed to resolve saved subtitle path');
        }

        await DownloadedSubtitleStore.recordDownloaded(
          core,
          itemId: ep.id,
          itemUid: ep.uid,
          record: FiraDownloadedSubtitleRecord(
            path: resolvedPath,
            title: best.fileName.trim().isNotEmpty
                ? best.fileName.trim()
                : download.fileName,
            language: best.language,
            format: download.format.trim().isNotEmpty
                ? download.format.trim()
                : best.format,
            provider: best.provider,
            downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );

        matched++;
        completed++;
        outcomes[idx] = outcomes[idx].copyWith(
          status: EpisodeSubtitleBatchStatus.matched,
          subtitleTitle: best.fileName.trim().isNotEmpty
              ? best.fileName.trim()
              : download.fileName,
          provider: best.provider,
          language: best.language,
          savedPath: resolvedPath,
        );
        emitProgress(running: true);
      } catch (e) {
        if (token.isCancelled) {
          outcomes[idx] = outcomes[idx].copyWith(
            status: EpisodeSubtitleBatchStatus.cancelled,
          );
          return;
        }
        failed++;
        completed++;
        final cleanErr = '$e'.replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
        outcomes[idx] = outcomes[idx].copyWith(
          status: EpisodeSubtitleBatchStatus.failed,
          message: cleanErr,
        );
        emitProgress(running: true);
      }
    }
  }

  final workerCount = math.min(concurrency, total);
  await Future.wait([for (var w = 0; w < workerCount; w++) worker()]);

  if (token.isCancelled) {
    for (var i = 0; i < outcomes.length; i++) {
      if (outcomes[i].status == EpisodeSubtitleBatchStatus.pending ||
          outcomes[i].status == EpisodeSubtitleBatchStatus.running) {
        outcomes[i] = outcomes[i].copyWith(
          status: EpisodeSubtitleBatchStatus.cancelled,
        );
      }
    }
  }

  currentLabel = '';
  final finalSnap = buildSnapshot(running: false);
  onProgress?.call(finalSnap);
  taskProgress?.finishSubtitleBatch(
    done: completed,
    total: total,
    matched: matched,
    skipped: skipped,
    failed: failed,
    cancelled: token.isCancelled,
    autoHideAfter: taskAutoHideAfter,
  );
  return finalSnap;
}

/// 跨抽屉开关持久保存当前整季批量字幕任务会话的 Riverpod 控制器。
class SeasonSubtitleBatchController extends Notifier<SeasonSubtitleBatchSnapshot> {
  SeasonSubtitleBatchCancelToken? _activeToken;
  Future<SeasonSubtitleBatchSnapshot>? _activeFuture;
  int _generation = 0;

  @override
  SeasonSubtitleBatchSnapshot build() {
    ref.onDispose(() {
      _activeToken?.cancel();
      _activeToken = null;
      _activeFuture = null;
    });
    return const SeasonSubtitleBatchSnapshot();
  }

  /// 启动新的整季批量字幕任务（若当前已有运行中任务则先安全取消并等待退出）。
  Future<SeasonSubtitleBatchSnapshot> startBatch(
    SeasonSubtitleBatchRequest request, {
    Duration? taskAutoHideAfter = FiraTaskProgressNotifier.defaultAutoHideDuration,
  }) async {
    final prevToken = _activeToken;
    final prevFuture = _activeFuture;
    if (prevToken != null) {
      prevToken.cancel();
    }
    if (prevFuture != null) {
      try {
        await prevFuture;
      } catch (_) {}
    }
    if (!ref.mounted) return const SeasonSubtitleBatchSnapshot();

    final token = SeasonSubtitleBatchCancelToken();
    _activeToken = token;
    final gen = ++_generation;

    final core = ref.read(firaCoreProvider);
    final taskNotifier = ref.read(firaTaskProgressProvider.notifier);

    taskNotifier.startSubtitleBatch(
      seriesId: request.seriesId,
      seriesTitle: request.seriesTitle,
      seasonNo: request.seasonNo,
      total: request.episodes.length,
      currentEpisodeLabel: request.episodes.isNotEmpty
          ? formatBatchEpisodeLabel(request.episodes.first, 1)
          : '',
      onCancel: token.cancel,
    );

    final future = runSeasonSubtitleBatchDownload(
      core: core,
      request: request,
      cancelToken: token,
      taskAutoHideAfter: taskAutoHideAfter,
      onProgress: (snap) {
        if (!ref.mounted || gen != _generation) return;
        state = snap;
        if (snap.running) {
          ref.read(firaTaskProgressProvider.notifier).updateSubtitleBatch(
            done: snap.completed,
            total: snap.total,
            matched: snap.matched,
            skipped: snap.skipped,
            failed: snap.failed,
            currentEpisodeLabel: snap.currentEpisodeLabel,
          );
        }
      },
    );
    _activeFuture = future;

    final finalSnap = await future;
    if (ref.mounted && gen == _generation) {
      state = finalSnap;
      ref.read(firaTaskProgressProvider.notifier).finishSubtitleBatch(
        done: finalSnap.completed,
        total: finalSnap.total,
        matched: finalSnap.matched,
        skipped: finalSnap.skipped,
        failed: finalSnap.failed,
        cancelled: finalSnap.cancelled,
        autoHideAfter: taskAutoHideAfter,
      );
      if (identical(_activeToken, token)) {
        _activeToken = null;
        _activeFuture = null;
      }
    }
    return finalSnap;
  }

  /// 取消当前正在运行的批量字幕任务。
  void cancelActive() {
    _activeToken?.cancel();
  }

  /// 清空上次完成记录。
  void reset() {
    if (state.running) return;
    state = const SeasonSubtitleBatchSnapshot();
  }
}

final seasonSubtitleBatchProvider =
    NotifierProvider<SeasonSubtitleBatchController, SeasonSubtitleBatchSnapshot>(
      SeasonSubtitleBatchController.new,
    );
