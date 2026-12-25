// Shared parsing and URL resolution utilities for Peach-Mitao NSFW source adapters.

import 'nsfw_online_models.dart';

Map<String, String> nsfwBuildStreamHeaders(NsfwSourceConfig config) => {
  'User-Agent': 'FiraPlayer/1.0',
  ...config.customHeaders,
};

String? nsfwOptStr(Object? raw) {
  if (raw == null) return null;
  final s = raw.toString().trim();
  return s.isEmpty ? null : s;
}

int? nsfwParseInt(Object? raw) {
  if (raw == null) return null;
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString().trim());
}

int? nsfwParseDurationSec(Object? raw) {
  if (raw == null) return null;
  if (raw is num) return raw.toInt();
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  final asInt = int.tryParse(s);
  if (asInt != null) return asInt;
  final parts = s.split(':').map(int.tryParse).toList();
  if (parts.every((p) => p != null)) {
    if (parts.length == 2) return parts[0]! * 60 + parts[1]!;
    if (parts.length == 3) {
      return parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
    }
  }
  final minMatch = RegExp(
    r'(\d+)\s*(?:min|m|分)',
    caseSensitive: false,
  ).firstMatch(s);
  if (minMatch != null) {
    return (int.tryParse(minMatch.group(1)!) ?? 0) * 60;
  }
  return null;
}

List<String> nsfwSplitCsv(Object? raw) {
  final s = nsfwOptStr(raw);
  if (s == null) return const [];
  return s
      .split(RegExp(r'[,，/|]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet()
      .toList(growable: false);
}

List<String> nsfwParseStringList(Object? raw) {
  if (raw is List) {
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }
  return nsfwSplitCsv(raw);
}

String nsfwInferFormat(String url, String label) {
  final hay = '$url $label'.toLowerCase();
  if (hay.contains('.m3u8') || hay.contains('hls')) return 'hls';
  if (hay.contains('.mpd') || hay.contains('dash')) return 'dash';
  if (hay.contains('.webm')) return 'webm';
  return 'mp4';
}

int? nsfwInferHeight(String text) {
  final lower = text.toLowerCase();
  if (lower.contains('2160') || lower.contains('4k')) return 2160;
  if (lower.contains('1440') || lower.contains('2k')) return 1440;
  if (lower.contains('1080') || lower.contains('fhd')) return 1080;
  if (lower.contains('720') || lower.contains('hd')) return 720;
  if (lower.contains('480') || lower.contains('sd')) return 480;
  return null;
}

String? nsfwExtractQualityBadge(String text) {
  final h = nsfwInferHeight(text);
  if (h == 2160) return '4K';
  if (h != null) return '${h}p';
  if (text.toLowerCase().contains('hls') ||
      text.toLowerCase().contains('.m3u8')) {
    return 'HLS';
  }
  return null;
}

String? nsfwResolveUrl(String baseUrl, String? candidate) {
  if (candidate == null || candidate.trim().isEmpty) return null;
  final trimmed = candidate.trim();
  final parsed = Uri.tryParse(trimmed);
  if (parsed != null && parsed.hasScheme) return trimmed;
  final base = Uri.tryParse(baseUrl.trim());
  if (base == null || !base.hasScheme) return null;
  return base.resolve(trimmed).toString();
}

String? nsfwStripHtml(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return cleaned.isEmpty ? null : cleaned;
}

String? nsfwExtractDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final m = RegExp(r'\d{4}-\d{2}-\d{2}').firstMatch(raw);
  return m?.group(0) ?? raw.trim();
}

String? nsfwExtractXmlTag(String xml, String tag) {
  final m = RegExp(
    '<$tag[^>]*>(?:<!\\[CDATA\\[)?([\\s\\S]*?)(?:\\]\\]>)?<\\/$tag>',
    caseSensitive: false,
  ).firstMatch(xml);
  final v = m?.group(1)?.trim();
  return (v == null || v.isEmpty) ? null : v;
}

String? nsfwExtractXmlAttr(String xml, String tag, String attr) {
  final m = RegExp(
    '<$tag\\b[^>]*\\b$attr="([^"]+)"',
    caseSensitive: false,
  ).firstMatch(xml);
  final v = m?.group(1)?.trim();
  return (v == null || v.isEmpty) ? null : v;
}
