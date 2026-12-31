// Thin isolated NSFW SurfSave tab delegating to the shared `WebSnifferWorkspace`
// while keeping strict NSFW isolation:
// - Cookies: `nsfwOriginCookieJarProvider`
// - Bookmarks & History: `surfSaveStoreProvider` (`fira_nsfw_online/surfsave_state.json`)
// - Downloads: `nsfwDownloadManagerProvider` (`fira_nsfw_online/downloads/`, `sourceId: 'surfsave'`)
// - Playback UID prefix: `'surfsave:'` (NSFW-isolated session)
// - Widget test keys: `Key('nsfw_surfsave_*')`

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../downloads/web_sniffer_webview_bridge.dart';
import '../downloads/web_sniffer_workspace.dart';
import '../downloads/web_video_sniffer_session.dart';
import 'nsfw_cf_challenge_sheet.dart';
import 'nsfw_download_manager.dart';
import 'nsfw_online_models.dart';
import 'nsfw_online_store.dart' show nsfwOriginCookieJarProvider;
import 'nsfw_online_widgets.dart';
import 'nsfw_surfsave_engine.dart';
import 'nsfw_surfsave_store.dart';
import 'nsfw_surfsave_tray.dart';

export 'nsfw_surfsave_session.dart' show SurfSaveOriginCookieJar;

typedef SurfSaveSniffPageFn = Future<SurfSaveSniffResult> Function({
  required String pageUrl,
  String? userAgent,
  String? cookie,
  bool adBlocker,
});

typedef SurfSaveProbeCandidateFn = Future<SurfSaveProbeResult> Function(
  SurfSaveDetectedMedia candidate,
  CancelToken? cancelToken,
);

class NsfwSurfSaveTab extends ConsumerWidget {
  const NsfwSurfSaveTab({
    super.key,
    required this.gutter,
    this.bottomPadding = FiraSpacing.xxxl,
    this.sniffPageOverride,
    this.probeCandidateOverride,
    this.openCfChallengeOverride,
  });

  final double gutter;
  final double bottomPadding;
  final SurfSaveSniffPageFn? sniffPageOverride;
  final SurfSaveProbeCandidateFn? probeCandidateOverride;
  final Future<NsfwCfVerificationResult?> Function(
    BuildContext context, {
    required String url,
  })?
  openCfChallengeOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeDownloads = ref
        .watch(nsfwDownloadManagerProvider)
        .where(
          (t) =>
              t.status == NsfwDownloadStatus.downloading ||
              t.status == NsfwDownloadStatus.queued,
        )
        .length;

    return WebSnifferWorkspace(
      gutter: gutter,
      bottomPadding: bottomPadding,
      cookieJarProvider: nsfwOriginCookieJarProvider,
      storeProvider: surfSaveStoreProvider,
      activeDownloadsCount: activeDownloads,
      itemUidPrefix: 'surfsave:',
      keyPrefix: 'nsfw_surfsave',
      stringsBuilder: nsfwWebSnifferStrings,
      failureBannerBuilder: (ctx, failure, onOpenBrowser, onRetry) =>
          NsfwFailureBanner(
            key: const Key('nsfw_surfsave_failure_banner'),
            failure: mapWebFailureToNsfw(failure),
            onOpenBrowser: onOpenBrowser,
            onRetry: onRetry,
          ),
      sniffPageOverride: sniffPageOverride == null
          ? null
          : ({
              required String pageUrl,
              String? userAgent,
              String? cookie,
              bool adBlocker = true,
            }) async {
              final r = await sniffPageOverride!(
                pageUrl: pageUrl,
                userAgent: userAgent,
                cookie: cookie,
                adBlocker: adBlocker,
              );
              return WebSniffResult(
                pageUrl: r.pageUrl,
                pageTitle: r.pageTitle,
                candidates: r.candidates,
                posterUrl: r.posterUrl,
                usedNativeWebView: r.usedNativeWebView,
                error: r.error,
                failure: r.failure != null
                    ? mapNsfwFailureToWeb(r.failure!)
                    : null,
              );
            },
      probeCandidateOverride: probeCandidateOverride,
      openCfChallengeOverride: (ctx, {required String url}) async {
        final res = openCfChallengeOverride != null
            ? await openCfChallengeOverride!(ctx, url: url)
            : await showNsfwCfChallengeSheet(ctx, url: url);
        if (res == null) return null;
        return WebCfVerificationResult(
          completed: res.completed,
          originUrl: res.originUrl,
          cookie: res.cookie,
          userAgent: res.userAgent,
        );
      },
      onSaveCandidate: (media, headers) async {
        final summary = NsfwVideoSummary(
          sourceId: 'surfsave',
          itemId: 'ss_${media.url.hashCode.abs()}',
          title: media.title,
          coverUrl: media.posterUrl,
          detailUrl: media.pageUrl,
        );
        final stream = NsfwStreamOption(
          label: '${media.kind.badge}_${media.qualityLabel}',
          url: media.url,
          format: media.kind.defaultExt,
          headers: headers,
        );
        await ref
            .read(nsfwDownloadManagerProvider.notifier)
            .enqueueDownload(summary: summary, stream: stream);
      },
    );
  }
}
