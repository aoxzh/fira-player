// Clean-room MPL-2.0 direct video stream extractor for Kazumi episode HTML
// (`var player_aaaa` with encrypt=0/1/2, `<video>/<source>`, escaped/encoded
// `.m3u8`/`.mp4`/`.flv`/`.mkv` URLs).

import 'dart:convert';

import 'kazumi_models.dart';
import 'kazumi_xpath.dart';

/// Extracts candidate direct media URLs (`.m3u8` / `.mp4` / `<video src>`) from HTML.
KazumiResolvedStream extractDirectVideoStreamFromHtml({
  required String html,
  required String pageUrl,
  required Map<String, String> headers,
}) {
  final doc = parseKazumiHtml(html);

  // 1) Decode common JS player config blocks (e.g. `var player_aaaa = {...}`).
  final playerConfigUrl = _extractJsPlayerConfigUrl(html, pageUrl);
  if (playerConfigUrl != null) {
    return KazumiResolvedStream(
      streamUrl: playerConfigUrl,
      pageUrl: pageUrl,
      httpHeaders: headers,
    );
  }

  // 2) Standard HTML5 <video> / <source> elements.
  for (final xpath in const [
    '//video/@src',
    '//video//source/@src',
    '//source/@src',
  ]) {
    for (final raw in evaluateKazumiXPathStrings(doc, xpath)) {
      final resolved = resolveKazumiUrl(pageUrl, raw);
      if (isValidKazumiHttpUrl(resolved)) {
        return KazumiResolvedStream(
          streamUrl: resolved,
          pageUrl: pageUrl,
          httpHeaders: headers,
        );
      }
    }
  }

  // 3) JSON / JS `url: "https://...m3u8"` or escaped `https:\/\/...m3u8`.
  final normalized = html.replaceAll(r'\/', '/');
  final jsUrlMatch = RegExp(
    r'''["']?url["']?\s*[:=]\s*["'](https?://[^\s"'<>\\]+?(?:\.(?:m3u8|mp4|flv|mkv|webm)|/hls/|/m3u8)[^\s"'<>\\]*)["']''',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (jsUrlMatch != null) {
    final raw = decodeHtmlEntities(jsUrlMatch.group(1)!);
    if (isValidKazumiHttpUrl(raw)) {
      return KazumiResolvedStream(
        streamUrl: raw,
        pageUrl: pageUrl,
        httpHeaders: headers,
      );
    }
  }

  final mediaMatch = RegExp(
    r'''https?://[^\s"'<>\\]+?\.(?:m3u8|mp4|flv|mkv)(?:\?[^\s"'<>\\]*)?''',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (mediaMatch != null) {
    final raw = decodeHtmlEntities(mediaMatch.group(0)!);
    if (isValidKazumiHttpUrl(raw)) {
      return KazumiResolvedStream(
        streamUrl: raw,
        pageUrl: pageUrl,
        httpHeaders: headers,
      );
    }
  }

  final encodedMatch = RegExp(
    r'https?%3A%2F%2F[^\s"&<>]+?\.m3u8(?:%3F[^\s"&<>]*)?',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (encodedMatch != null) {
    final decoded = Uri.decodeComponent(encodedMatch.group(0)!);
    if (isValidKazumiHttpUrl(decoded)) {
      return KazumiResolvedStream(
        streamUrl: decoded,
        pageUrl: pageUrl,
        httpHeaders: headers,
      );
    }
  }

  return KazumiResolvedStream(
    pageUrl: pageUrl,
    httpHeaders: headers,
    needsWebviewSniff: true,
  );
}

/// Decodes common CMS/anime JS player config blocks such as
/// `var player_aaaa = { "url": "...", "encrypt": 0|1|2 }`.
String? _extractJsPlayerConfigUrl(String html, String pageUrl) {
  final blockRe = RegExp(
    r'(?:var|let|const)?\s*player_(?:aaaa|data|config)\s*=\s*(\{[\s\S]*?\})\s*(?:;|</script>|\n)',
    caseSensitive: false,
  );
  for (final match in blockRe.allMatches(html)) {
    final rawBlock = match.group(1);
    if (rawBlock == null || rawBlock.isEmpty) continue;
    String? rawUrl;
    var encrypt = 0;

    try {
      final decoded = jsonDecode(rawBlock);
      if (decoded is Map<String, dynamic>) {
        rawUrl = decoded['url']?.toString();
        final encVal = decoded['encrypt'];
        encrypt = encVal is int
            ? encVal
            : int.tryParse(encVal?.toString() ?? '0') ?? 0;
      }
    } catch (_) {
      final urlM = RegExp(
        r'''["']url["']\s*:\s*["']([^"']+)["']''',
      ).firstMatch(rawBlock);
      final encM = RegExp(
        r'''["']encrypt["']\s*:\s*["']?(\d+)["']?''',
      ).firstMatch(rawBlock);
      rawUrl = urlM?.group(1);
      encrypt = int.tryParse(encM?.group(1) ?? '0') ?? 0;
    }

    if (rawUrl == null || rawUrl.trim().isEmpty) continue;
    final candidate = _decodePlayerConfigUrl(rawUrl.trim(), encrypt);
    if (candidate == null) continue;
    final resolved = resolveKazumiUrl(pageUrl, candidate);
    if (isValidKazumiHttpUrl(resolved)) {
      return resolved;
    }
  }
  return null;
}

String? _decodePlayerConfigUrl(String rawUrl, int encrypt) {
  String unescapeJs(String input) {
    final uReplaced = input.replaceAllMapped(
      RegExp(r'%u([0-9a-fA-F]{4})'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );
    try {
      return Uri.decodeComponent(uReplaced);
    } catch (_) {
      return uReplaced;
    }
  }

  var candidate = rawUrl.replaceAll(r'\/', '/');
  if (encrypt == 1) {
    candidate = unescapeJs(candidate);
  } else if (encrypt == 2) {
    try {
      final padded = base64.normalize(candidate.replaceAll(RegExp(r'\s+'), ''));
      final b64Decoded = utf8.decode(base64.decode(padded), allowMalformed: true);
      candidate = unescapeJs(b64Decoded);
    } catch (_) {
      return null;
    }
  }
  candidate = decodeHtmlEntities(candidate.trim());
  return candidate.isEmpty ? null : candidate;
}
