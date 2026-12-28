// VLC-style "Open URL / Paste Website to Play" dialog (Ctrl+U / Cmd+U).
//
// Accepts direct media streams (mp4/mkv/m3u8/ts/flv/rtmp/rtsp/http) OR web page
// URLs (automatically runs `extractPlayableUrlFromWebPage` from anime extractor
// to resolve direct stream URL + Referer/User-Agent headers) and opens VideoPlayerPage.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_plugin_rpc_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../anime/kazumi_webview_sniffer.dart';
import '../player/video_player_page.dart';

/// Reverse-domain plugin ID of the opt-in Desktop `yt-dlp` Companion plugin.
const String kYtdlpCompanionPluginId = 'org.firaplayer.utility.ytdlp-companion';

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

final RegExp _kHttpHeaderNamePattern = RegExp(r"^[A-Za-z0-9!#$%&'*+\-.^_`|~]+$");

bool _hasHeaderControlChars(String value) =>
    value.contains('\r') || value.contains('\n') || value.contains('\x00');

/// Parses multiline `Key: Value` custom HTTP headers safely.
///
/// Blank lines and `#` comment lines are skipped; invalid header names or
/// values containing CR/LF/NUL control characters are rejected. Duplicate keys
/// are deduplicated case-insensitively (last value wins).
Map<String, String> parseCustomHttpHeaders(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return const <String, String>{};
  }
  final result = <String, String>{};
  final canonicalKeyByLower = <String, String>{};

  for (final line in raw.split(RegExp(r'\r\n|\n|\r'))) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final colon = trimmed.indexOf(':');
    if (colon <= 0) {
      throw FormatException(
        'Invalid custom header line "$trimmed". Use "Header-Name: value" format.',
      );
    }
    final name = trimmed.substring(0, colon).trim();
    final value = trimmed.substring(colon + 1).trim();
    if (!_kHttpHeaderNamePattern.hasMatch(name)) {
      throw FormatException('Invalid HTTP header name "$name".');
    }
    if (value.isEmpty || _hasHeaderControlChars(value)) {
      throw FormatException('Invalid HTTP header value for "$name".');
    }
    final lower = name.toLowerCase();
    final previousKey = canonicalKeyByLower[lower];
    if (previousKey != null && previousKey != name) {
      result.remove(previousKey);
    }
    canonicalKeyByLower[lower] = name;
    result[name] = value;
  }
  return result;
}

Map<String, String> _mergeHeadersCaseInsensitive(
  Map<String, String> base,
  Map<String, String> overrides,
) {
  final merged = <String, String>{};
  final keyByLower = <String, String>{};

  void putAll(Map<String, String> source) {
    for (final entry in source.entries) {
      final k = entry.key.trim();
      final v = entry.value.trim();
      if (k.isEmpty || v.isEmpty) continue;
      final lower = k.toLowerCase();
      final prev = keyByLower[lower];
      if (prev != null && prev != k) {
        merged.remove(prev);
      }
      keyByLower[lower] = k;
      merged[k] = v;
    }
  }

  putAll(base);
  putAll(overrides);
  return merged;
}

/// Optional desktop `yt-dlp` companion plugin resolver (never bundles `yt-dlp`,
/// invoked ONLY when user installed the plugin AND explicitly granted `yt-dlp`
/// process permission in Plugin Settings).
Future<ExtractedWebStream?> resolveViaDesktopYtdlpCompanion(
  FiraCoreService core,
  Uri pageUrl,
) async {
  if (kIsWeb || !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    return null;
  }
  try {
    final plugins = await core.pluginList();
    final companion = plugins
        .where((p) => p.id == kYtdlpCompanionPluginId && p.enabled)
        .firstOrNull;
    if (companion == null) return null;
    final settings = await core.pluginGetSettings(kYtdlpCompanionPluginId);
    if (!settings.grantedProcesses.contains('yt-dlp')) return null;

    final raw = await core.pluginInvoke(
      pluginId: kYtdlpCompanionPluginId,
      capability: 'stream',
      paramsJson: jsonEncode({'url': pageUrl.toString()}),
    );
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    final streamUrl = decoded['url']?.toString().trim() ?? '';
    if (streamUrl.isEmpty) return null;
    final rawHeaders = decoded['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final e in rawHeaders.entries) {
        headers[e.key.toString()] = e.value.toString();
      }
    }
    return ExtractedWebStream(
      streamUrl: streamUrl,
      httpHeaders: headers,
      wasDirectUrl: false,
    );
  } catch (_) {
    return null;
  }
}

/// Resolves a pasted direct media URL or web page URL into a playable target.
Future<ResolvedUrlPlayback> resolvePastedUrlForPlayback({
  required String rawUrl,
  String? referer,
  String? userAgent,
  String? cookie,
  String? customHeadersRaw,
  Map<String, String>? extraHeaders,
  String? customTitle,
  WebUrlStreamExtractor? webExtractor,
  WebUrlStreamExtractor? ytdlpCompanionExtractor,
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

  final parsedExtra = parseCustomHttpHeaders(customHeadersRaw);
  final explicitHeaders = <String, String>{};
  if (referer != null && referer.trim().isNotEmpty) {
    final val = referer.trim();
    if (_hasHeaderControlChars(val)) {
      throw const FormatException('Invalid control characters in Referer header.');
    }
    explicitHeaders['Referer'] = val;
  }
  if (userAgent != null && userAgent.trim().isNotEmpty) {
    final val = userAgent.trim();
    if (_hasHeaderControlChars(val)) {
      throw const FormatException('Invalid control characters in User-Agent header.');
    }
    explicitHeaders['User-Agent'] = val;
  }
  if (cookie != null && cookie.trim().isNotEmpty) {
    final val = cookie.trim();
    if (_hasHeaderControlChars(val)) {
      throw const FormatException('Invalid control characters in Cookie header.');
    }
    explicitHeaders['Cookie'] = val;
  }

  var customHeaders = _mergeHeadersCaseInsensitive(
    parsedExtra,
    extraHeaders ?? const <String, String>{},
  );
  customHeaders = _mergeHeadersCaseInsensitive(customHeaders, explicitHeaders);

  var finalUrl = cleaned;
  var finalHeaders = customHeaders.isEmpty ? null : customHeaders;
  var extractedFromWeb = false;

  if ((uri.scheme == 'http' || uri.scheme == 'https') &&
      !isDirectPlayableMediaUri(uri)) {
    final extractor =
        webExtractor ??
        (Uri u, {Map<String, String>? headers}) =>
            extractPlayableUrlFromWebPage(u, headers: headers);
    var extracted = await extractor(
      uri,
      headers: customHeaders.isEmpty ? null : customHeaders,
    );
    if ((extracted == null || extracted.streamUrl.trim().isEmpty) &&
        ytdlpCompanionExtractor != null) {
      extracted = await ytdlpCompanionExtractor(
        uri,
        headers: customHeaders.isEmpty ? null : customHeaders,
      );
    }
    if (extracted == null || extracted.streamUrl.trim().isEmpty) {
      throw const FormatException(
        'Could not extract a direct video stream from this webpage.',
      );
    }
    finalUrl = extracted.streamUrl.trim();
    extractedFromWeb = !extracted.wasDirectUrl;
    final merged = _mergeHeadersCaseInsensitive(
      extracted.httpHeaders,
      customHeaders,
    );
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
  final TextEditingController _cookieCtrl = TextEditingController();
  final TextEditingController _customHeadersCtrl = TextEditingController();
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
    _cookieCtrl.dispose();
    _customHeadersCtrl.dispose();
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
      FiraCoreService? core;
      try {
        core = ProviderScope.containerOf(
          context,
          listen: false,
        ).read(firaCoreProvider);
      } catch (_) {}
      final resolved = await resolvePastedUrlForPlayback(
        rawUrl: _urlCtrl.text,
        referer: _refererCtrl.text,
        userAgent: _uaCtrl.text,
        cookie: _cookieCtrl.text,
        customHeadersRaw: _customHeadersCtrl.text,
        webExtractor: widget.webExtractor,
        ytdlpCompanionExtractor: core == null
            ? null
            : (Uri u, {Map<String, String>? headers}) =>
                  resolveViaDesktopYtdlpCompanion(core!, u),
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
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;

    return AlertDialog(
      key: const Key('open_url_dialog'),
      title: Row(
        children: [
          Icon(Icons.link_rounded, color: colors.cinemaCyan),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(l10n.openUrlDialogTitle),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.openUrlDialogDesc,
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
                  labelText: l10n.openUrlFieldLabel,
                  hintText: 'https://example.com/video.m3u8',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    key: const Key('open_url_paste_btn'),
                    tooltip: l10n.openUrlPasteTooltip,
                    onPressed: _resolving ? null : _pasteClipboard,
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.xs),
              TextButton.icon(
                key: const Key('open_url_headers_toggle_btn'),
                onPressed: () => setState(() => _showHeaders = !_showHeaders),
                icon: Icon(
                  _showHeaders
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                ),
                label: Text(l10n.openUrlHeadersToggle),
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
                const SizedBox(height: FiraSpacing.sm),
                TextField(
                  key: const Key('open_url_cookie_input'),
                  controller: _cookieCtrl,
                  enabled: !_resolving,
                  decoration: const InputDecoration(
                    labelText: 'Cookie',
                    hintText: 'session=abc; token=xyz',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                TextField(
                  key: const Key('open_url_custom_headers_input'),
                  controller: _customHeadersCtrl,
                  enabled: !_resolving,
                  minLines: 2,
                  maxLines: 4,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: 'Custom Headers',
                    hintText: 'Authorization: Bearer ...\nX-Custom-Header: value',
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
      ),
      actions: [
        TextButton(
          onPressed: _resolving ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.serverCancel),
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
            _resolving ? l10n.openUrlResolving : l10n.openUrlPlayNow,
          ),
        ),
      ],
    );
  }
}
