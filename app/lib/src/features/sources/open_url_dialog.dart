// VLC-style "Open URL / Paste Website to Play" dialog (Ctrl+U / Cmd+U).
//
// Accepts direct media streams (mp4/mkv/m3u8/ts/flv/rtmp/rtsp/http) OR web page
// URLs (automatically runs `extractPlayableUrlFromWebPage` from anime extractor
// to resolve direct stream URL + Referer/User-Agent headers) and opens VideoPlayerPage.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../anime/kazumi_webview_sniffer.dart';
import '../player/video_player_page.dart';

/// Resolved URL playback payload ready for [VideoPlayerPage].
@immutable
class ResolvedUrlPlayback {
  const ResolvedUrlPlayback({
    required this.target,
    this.httpHeaders,
    this.extractedFromWebPage = false,
  });

  final FiraPlaybackTarget target;
  final Map<String, String>? httpHeaders;
  final bool extractedFromWebPage;
}

typedef WebUrlStreamExtractor =
    Future<ExtractedWebStream?> Function(
      Uri pageUrl, {
      Map<String, String>? headers,
    });

/// Resolves a pasted direct media URL or web page URL into a playable target.
Future<ResolvedUrlPlayback> resolvePastedUrlForPlayback({
  required String rawUrl,
  String? referer,
  String? userAgent,
  String? customTitle,
  WebUrlStreamExtractor? webExtractor,
}) async {
  final cleaned = rawUrl.trim();
  final uri = Uri.tryParse(cleaned);
  if (uri == null ||
      !uri.hasScheme ||
      !const {'http', 'https', 'rtsp', 'rtmp', 'rtmps', 'udp', 'rtp', 'file'}
          .contains(uri.scheme.toLowerCase())) {
    throw const FormatException(
      'Please enter a valid http(s) / rtsp / rtmp media or webpage URL.',
    );
  }

  final customHeaders = <String, String>{
    if (referer != null && referer.trim().isNotEmpty)
      'Referer': referer.trim(),
    if (userAgent != null && userAgent.trim().isNotEmpty)
      'User-Agent': userAgent.trim(),
  };

  var finalUrl = cleaned;
  var finalHeaders = customHeaders.isEmpty ? null : customHeaders;
  var extractedFromWeb = false;

  if ((uri.scheme == 'http' || uri.scheme == 'https') &&
      !isDirectPlayableMediaUri(uri)) {
    final extractor =
        webExtractor ??
        (Uri u, {Map<String, String>? headers}) =>
            extractPlayableUrlFromWebPage(u, headers: headers);
    final extracted = await extractor(
      uri,
      headers: customHeaders.isEmpty ? null : customHeaders,
    );
    if (extracted == null || extracted.streamUrl.trim().isEmpty) {
      throw const FormatException(
        'Could not extract a direct video stream from this webpage.',
      );
    }
    finalUrl = extracted.streamUrl.trim();
    extractedFromWeb = !extracted.wasDirectUrl;
    final merged = <String, String>{
      ...extracted.httpHeaders,
      ...customHeaders,
    };
    finalHeaders = merged.isEmpty ? null : merged;
  }

  final streamUri = Uri.tryParse(finalUrl) ?? uri;
  final inferredTitle = (customTitle != null && customTitle.trim().isNotEmpty)
      ? customTitle.trim()
      : (streamUri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ??
            streamUri.host);

  final container = _guessContainer(streamUri);
  final target = FiraPlaybackTarget(
    itemId: 0,
    itemUid: 'url:${finalUrl.hashCode.abs().toRadixString(16)}',
    title: inferredTitle.isEmpty ? 'Network Stream' : inferredTitle,
    subtitle: streamUri.host.isNotEmpty ? streamUri.host : null,
    uri: finalUrl,
    viaProxy: false,
    container: container,
    sizeBytes: 0,
    resumePositionMs: 0,
    durationMs: 0,
  );

  return ResolvedUrlPlayback(
    target: target,
    httpHeaders: finalHeaders,
    extractedFromWebPage: extractedFromWeb,
  );
}

String _guessContainer(Uri uri) {
  final p = uri.path.toLowerCase();
  for (final ext in const [
    'm3u8',
    'mpd',
    'mp4',
    'mkv',
    'webm',
    'ts',
    'm2ts',
    'flv',
    'mov',
    'avi',
  ]) {
    if (p.endsWith('.$ext')) return ext;
  }
  if (uri.scheme == 'rtsp' || uri.scheme == 'rtmp' || uri.scheme == 'rtmps') {
    return uri.scheme;
  }
  return 'stream';
}

/// Shows the VLC-style "Open URL / Paste Website to Play" dialog and pushes [VideoPlayerPage].
Future<bool> showOpenUrlPlaybackDialog(
  BuildContext context, {
  String? initialUrl,
  WebUrlStreamExtractor? webExtractor,
  Future<void> Function(ResolvedUrlPlayback resolved)? onResolvedPlayback,
}) async {
  final resolved = await showDialog<ResolvedUrlPlayback>(
    context: context,
    builder: (ctx) => _OpenUrlPlaybackDialog(
      initialUrl: initialUrl,
      webExtractor: webExtractor,
    ),
  );
  if (resolved == null || !context.mounted) return false;
  unawaited(
    AppDiagnosticLog.instance.info(
      'OpenUrl',
      'Playing ${resolved.target.container} url (webExtracted=${resolved.extractedFromWebPage})',
    ),
  );
  if (onResolvedPlayback != null) {
    await onResolvedPlayback(resolved);
    return true;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => VideoPlayerPage(
        target: resolved.target,
        httpHeaders: resolved.httpHeaders,
      ),
    ),
  );
  return true;
}

class _OpenUrlPlaybackDialog extends StatefulWidget {
  const _OpenUrlPlaybackDialog({this.initialUrl, this.webExtractor});

  final String? initialUrl;
  final WebUrlStreamExtractor? webExtractor;

  @override
  State<_OpenUrlPlaybackDialog> createState() => _OpenUrlPlaybackDialogState();
}

class _OpenUrlPlaybackDialogState extends State<_OpenUrlPlaybackDialog> {
  late final TextEditingController _urlCtrl;
  final TextEditingController _refererCtrl = TextEditingController();
  final TextEditingController _uaCtrl = TextEditingController();
  bool _showHeaders = false;
  bool _resolving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.initialUrl ?? '');
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _refererCtrl.dispose();
    _uaCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim();
      if (text != null && text.isNotEmpty && mounted) {
        _urlCtrl.text = text;
        setState(() => _error = null);
      }
    } catch (_) {}
  }

  Future<void> _submit() async {
    if (_resolving) return;
    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      final resolved = await resolvePastedUrlForPlayback(
        rawUrl: _urlCtrl.text,
        referer: _refererCtrl.text,
        userAgent: _uaCtrl.text,
        webExtractor: widget.webExtractor,
      );
      if (!mounted) return;
      Navigator.of(context).pop(resolved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resolving = false;
        _error = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;

    return AlertDialog(
      key: const Key('open_url_dialog'),
      title: Row(
        children: [
          Icon(Icons.link_rounded, color: colors.cinemaCyan),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(zh ? '打开链接 / 粘贴播放' : 'Open URL / Paste to Play'),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              zh
                  ? '支持直链（MP4 / MKV / M3U8 / RTSP / RTMP）或视频网页链接（自动提取播放地址）。'
                  : 'Paste any direct stream URL (MP4 / MKV / M3U8 / RTSP / RTMP) or video webpage URL for automatic stream extraction.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
            TextField(
              key: const Key('open_url_input'),
              controller: _urlCtrl,
              autofocus: true,
              enabled: !_resolving,
              onSubmitted: (_) => unawaited(_submit()),
              decoration: InputDecoration(
                labelText: zh ? '媒体或网页 URL' : 'Media or Webpage URL',
                hintText: 'https://example.com/video.m3u8',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  key: const Key('open_url_paste_btn'),
                  tooltip: zh ? '粘贴剪贴板' : 'Paste',
                  onPressed: _resolving ? null : _pasteClipboard,
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                ),
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            TextButton.icon(
              onPressed: () => setState(() => _showHeaders = !_showHeaders),
              icon: Icon(
                _showHeaders
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 18,
              ),
              label: Text(
                zh
                    ? '自定义 HTTP 请求头（Referer / User-Agent，可选）'
                    : 'Optional HTTP Headers (Referer / User-Agent)',
              ),
            ),
            if (_showHeaders) ...[
              const SizedBox(height: FiraSpacing.xs),
              TextField(
                key: const Key('open_url_referer_input'),
                controller: _refererCtrl,
                enabled: !_resolving,
                decoration: const InputDecoration(
                  labelText: 'Referer',
                  hintText: 'https://origin.example.com/',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('open_url_ua_input'),
                controller: _uaCtrl,
                enabled: !_resolving,
                decoration: const InputDecoration(
                  labelText: 'User-Agent',
                  hintText: 'Mozilla/5.0 ...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                _error!,
                key: const Key('open_url_error_text'),
                style: TextStyle(color: colors.danger, fontSize: 12.5),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _resolving ? null : () => Navigator.of(context).pop(),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton.icon(
          key: const Key('open_url_play_btn'),
          onPressed: _resolving ? null : () => unawaited(_submit()),
          icon: _resolving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.play_arrow_rounded, size: 18),
          label: Text(
            _resolving
                ? (zh ? '解析中…' : 'Resolving…')
                : (zh ? '立即播放' : 'Play Now'),
          ),
        ),
      ],
    );
  }
}
