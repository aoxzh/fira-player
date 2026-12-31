// FirePlayer "Report a Problem": diagnostic redaction, prefilled GitHub issue
// builder, and zero-dependency pure-Dart PKZIP diagnostic bundle encoder.
//
// Ported from lekis-music `report_problem.dart` without adding any package to
// `pubspec.yaml` (uses `dart:io` `ZLibCodec(raw: true)` + IEEE CRC32).

import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable, kIsWeb, kProfileMode, kReleaseMode;

import 'app_updater.dart' show kFiraAppVersion;

/// FirePlayer project repository URL.
const String kFiraRepoUrl = 'https://github.com/aoxzh/fira-player';

/// FirePlayer GitHub issues URL.
const String kFiraIssuesUrl = '$kFiraRepoUrl/issues';

/// Maximum URL length for prefilled GitHub new-issue links.
const int kFiraIssueUrlMaxLength = 6000;

/// Default prefilled bug report title prefix.
const String kFiraIssueTitlePlaceholder = '[Bug]: ';

/// Non-sensitive environment summary included in problem reports.
@immutable
class DiagnosticsEnvironment {
  const DiagnosticsEnvironment({
    required this.appVersion,
    required this.buildMode,
    required this.os,
    required this.osVersion,
    required this.arch,
    required this.appLanguage,
    this.playbackSummary,
    this.pluginSummary,
    this.sourceKinds = const {},
    this.proxyPort,
    this.deviceId,
  });

  final String appVersion;
  final String buildMode;
  final String os;
  final String osVersion;
  final String arch;
  final String appLanguage;
  final String? playbackSummary;
  final String? pluginSummary;
  final Map<String, int> sourceKinds;
  final int? proxyPort;
  final String? deviceId;

  DiagnosticsEnvironment copyWith({
    String? playbackSummary,
    String? pluginSummary,
    String? deviceId,
    bool clearDeviceId = false,
  }) => DiagnosticsEnvironment(
    appVersion: appVersion,
    buildMode: buildMode,
    os: os,
    osVersion: osVersion,
    arch: arch,
    appLanguage: appLanguage,
    playbackSummary: playbackSummary ?? this.playbackSummary,
    pluginSummary: pluginSummary ?? this.pluginSummary,
    sourceKinds: sourceKinds,
    proxyPort: proxyPort,
    deviceId: clearDeviceId ? null : (deviceId ?? this.deviceId),
  );

  /// Ordered `(label, value)` rows (most critical first; URL truncation trims from the end).
  List<(String, String)> get rows => rowsFor();

  /// Ordered `(label, value)` rows redacted with [context].
  List<(String, String)> rowsFor([
    RedactionContext context = const RedactionContext(),
  ]) {
    String clean(String? v) => (v == null || v.trim().isEmpty)
        ? '-'
        : redactDiagnostics(v.trim(), context);
    final sources = sourceKinds.isEmpty
        ? '-'
        : (sourceKinds.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
              .map((e) => '${e.key} x${e.value}')
              .join(', ');
    return [
      ('App Version', '$appVersion ($buildMode)'),
      ('OS', '$os ${clean(osVersion)}'),
      ('Arch', arch),
      ('Locale', appLanguage),
      if (proxyPort != null) ('Local Proxy', '127.0.0.1:$proxyPort'),
      if (playbackSummary != null && playbackSummary!.trim().isNotEmpty)
        ('Playback', clean(playbackSummary)),
      if (pluginSummary != null && pluginSummary!.trim().isNotEmpty)
        ('Plugins', clean(pluginSummary)),
      ('Sources', sources),
      if (deviceId != null && deviceId!.isNotEmpty)
        ('Device ID', clean(deviceId)),
    ];
  }

  /// Plain `Label: value` lines for previews, clipboard, and `environment.txt`.
  String toPlainText([RedactionContext context = const RedactionContext()]) =>
      rowsFor(context).map((r) => '${r.$1}: ${r.$2}').join('\n');

  /// Markdown bullet list for GitHub issue bodies.
  String toMarkdown([
    int? maxRows,
    RedactionContext context = const RedactionContext(),
  ]) {
    final list = rowsFor(context);
    final count = maxRows == null ? list.length : maxRows.clamp(0, list.length);
    return list.take(count).map((r) => '- **${r.$1}**: ${r.$2}').join('\n');
  }

  Map<String, Object?> toJson([
    RedactionContext context = const RedactionContext(),
  ]) => {
    'appVersion': appVersion,
    'buildMode': buildMode,
    'os': os,
    'osVersion': redactDiagnostics(osVersion, context),
    'arch': arch,
    'appLanguage': appLanguage,
    if (proxyPort != null) 'proxyPort': proxyPort,
    if (playbackSummary != null && playbackSummary!.isNotEmpty)
      'playbackSummary': redactDiagnostics(playbackSummary!, context),
    if (pluginSummary != null && pluginSummary!.isNotEmpty)
      'pluginSummary': redactDiagnostics(pluginSummary!, context),
    'sourceKinds': sourceKinds,
    if (deviceId != null && deviceId!.isNotEmpty)
      'deviceId': redactDiagnostics(deviceId!, context),
  };
}

/// Collects non-sensitive runtime environment details.
DiagnosticsEnvironment collectDiagnosticsEnvironment({
  required String appLanguage,
  String? playbackSummary,
  String? pluginSummary,
  Map<String, int> sourceKinds = const {},
  int? proxyPort,
}) {
  final buildMode = kReleaseMode
      ? 'release'
      : kProfileMode
      ? 'profile'
      : 'debug';
  var os = 'web';
  var osVersion = '';
  if (!kIsWeb) {
    os = Platform.operatingSystem;
    osVersion = redactDiagnostics(
      Platform.operatingSystemVersion.replaceAll('"', '').trim(),
    );
  }
  String arch = '-';
  if (!kIsWeb) {
    try {
      arch = Abi.current().toString();
    } catch (_) {}
  }
  return DiagnosticsEnvironment(
    appVersion: kFiraAppVersion,
    buildMode: buildMode,
    os: os,
    osVersion: osVersion,
    arch: arch,
    appLanguage: appLanguage,
    playbackSummary: playbackSummary,
    pluginSummary: pluginSummary,
    sourceKinds: sourceKinds,
    proxyPort: proxyPort,
  );
}

// ---------------------------------------------------------------------------
// Redaction
// ---------------------------------------------------------------------------

/// Runtime literal strings scrubbed in addition to generic regex rules.
@immutable
class RedactionContext {
  const RedactionContext({this.literals = const []});

  /// `(secretText, placeholder)` pairs replaced case-insensitively.
  final List<(String, String)> literals;

  /// Builds a context from runtime environment variables (zero hardcoded paths).
  static RedactionContext current({
    String? hiddenDeviceId,
    String? deviceName,
  }) {
    if (kIsWeb) return const RedactionContext();
    final env = Platform.environment;
    final out = <(String, String)>[];
    void add(String? v, String label, {int min = 3}) {
      final t = v?.trim() ?? '';
      if (t.length >= min) out.add((t, label));
    }

    for (final key in const ['USERPROFILE', 'HOME']) {
      final home = env[key];
      if (home != null && home.length > 3) {
        add(home, '<home>');
        add(home.replaceAll(r'\', '/'), '<home>');
        add(home.replaceAll(r'\', r'\\'), '<home>');
      }
    }
    add(env['USERNAME'], '<user>');
    add(env['USER'], '<user>');
    try {
      final host = Platform.localHostname;
      if (host.toLowerCase() != 'localhost') {
        add(host, '<host>');
      }
    } catch (_) {}
    add(deviceName, '<device-name>');
    add(hiddenDeviceId, '<device-id>', min: 6);
    return RedactionContext(literals: out);
  }
}

const List<String> _publicHostSuffixes = <String>[
  'github.com',
  'githubusercontent.com',
  'themoviedb.org',
  'tmdb.org',
  'bangumi.tv',
  'bgm.tv',
  'trakt.tv',
  'simkl.com',
  'opensubtitles.org',
  'opensubtitles.com',
  'dandanplay.net',
  'archive.org',
];

final RegExp _authHeader = RegExp(
  r'\b(Bearer|Basic|Digest|Token)\s+[A-Za-z0-9._~+/=:-]{6,}',
  caseSensitive: false,
);
final RegExp _jwt = RegExp(r'\beyJ[\w-]{4,}\.[\w-]{4,}\.[\w-]{4,}');
final RegExp _url = RegExp(
  r'''\b([a-zA-Z][a-zA-Z0-9+.\-]{1,15})://([^\s"'<>`]+)''',
);
final RegExp _unc = RegExp(
  r'''(^|[\s"'(=\[])\\\\([^\\/\s"']+)\\''',
  multiLine: true,
);
final RegExp _winHome = RegExp(
  r'''([A-Za-z]:(?:\\\\|\\|/)+(?:Users|Documents and Settings)(?:\\\\|\\|/)+)([^\\/\s"':*?<>|]+)''',
  caseSensitive: false,
);
final RegExp _unixHome = RegExp(r'''(/(?:home|Users)/)([^/\s"'<>]+)''');
final RegExp _mac = RegExp(
  r'(?<![0-9A-Za-z_:\-])(?:[0-9A-Fa-f]{2}([:\-]))(?:[0-9A-Fa-f]{2}\1){4}[0-9A-Fa-f]{2}(?![0-9A-Za-z_:\-])',
);
final RegExp _ipv4 = RegExp(
  r'(?<![\d.])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\d]|\.\d)',
);
final RegExp _ipv6Full = RegExp(
  r'(?<![0-9A-Za-z_:.])(?:[0-9A-Fa-f]{1,4}:){3,7}[0-9A-Fa-f]{1,4}(?![0-9A-Za-z_:])',
);
final RegExp _ipv6Short = RegExp(
  r'(?<![0-9A-Za-z_:.])(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?::(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?(?![0-9A-Za-z_:])',
);
final RegExp _email = RegExp(
  r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}',
);
final RegExp _secretKv = RegExp(
  r'''\b(password|passwd|passphrase|pwd|pass|token|access_token|refresh_token|id_token|auth_token|api[_\-]?key|apikey|secret|client_secret|authorization|cookie|set-cookie|session|sessionid|session_id|sid|salt|signature|sig|credentials?)("?\s*[=:]\s*(?:Some\()?"?)([^\s&,;"'}\])]+)''',
  caseSensitive: false,
);

bool _isLoopback(String host) {
  final h = host.toLowerCase();
  return h == 'localhost' ||
      h.startsWith('127.') ||
      h == '::1' ||
      h == '[::1]' ||
      h == '0.0.0.0';
}

bool _isPublicHost(String host) {
  final h = host.toLowerCase();
  return _publicHostSuffixes.any((s) => h == s || h.endsWith('.$s'));
}

String _ipv4Label(int a, int b) {
  if (a == 10 ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 168) ||
      (a == 169 && b == 254) ||
      (a == 100 && b >= 64 && b <= 127)) {
    return '<lan-ip>';
  }
  return '<ip>';
}

String _redactUrl(Match m) {
  final scheme = m.group(1)!;
  var rest = m.group(2)!;
  var tail = '';
  final trail = RegExp(r'[.,;:!?)\]}]+$').firstMatch(rest);
  if (trail != null) {
    tail = trail.group(0)!;
    rest = rest.substring(0, trail.start);
  }
  final authEnd = rest.indexOf(RegExp(r'[/?#]'));
  var authority = authEnd < 0 ? rest : rest.substring(0, authEnd);
  final after = authEnd < 0 ? '' : rest.substring(authEnd);

  var userInfo = '';
  final at = authority.lastIndexOf('@');
  if (at >= 0) {
    userInfo = '<credentials>@';
    authority = authority.substring(at + 1);
  }
  var host = authority;
  var port = '';
  final portMatch = RegExp(r':(\d{1,5})$').firstMatch(authority);
  if (portMatch != null) {
    final bracketed = authority.startsWith('[');
    final singleColon = ':'.allMatches(authority).length == 1;
    if (bracketed || authority.contains('.') || singleColon) {
      host = authority.substring(0, portMatch.start);
      port = portMatch.group(0)!;
    }
  }
  if (host.isNotEmpty && !_isLoopback(host) && !_isPublicHost(host)) {
    final v4 = RegExp(
      r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$',
    ).firstMatch(host);
    host = v4 != null
        ? _ipv4Label(int.parse(v4.group(1)!), int.parse(v4.group(2)!))
        : host.contains(':')
        ? '<ip>'
        : '<host>';
  }

  final q = after.indexOf('?');
  final h = after.indexOf('#');
  var path = after;
  var query = '';
  var fragment = '';
  if (h >= 0) {
    fragment = after.substring(h + 1).isEmpty ? '#' : '#<redacted>';
    path = after.substring(0, h);
  }
  if (q >= 0 && (h < 0 || q < h)) {
    final rawQuery = path.substring(q + 1);
    path = path.substring(0, q);
    query =
        '?${rawQuery.split('&').map((kv) {
          final eq = kv.indexOf('=');
          if (eq < 0) return kv;
          final value = kv.substring(eq + 1);
          return value.isEmpty ? kv : '${kv.substring(0, eq)}=<redacted>';
        }).join('&')}';
  }
  return '$scheme://$userInfo$host$port$path$query$fragment$tail';
}

/// Scrubs credentials, tokens, URL query secrets, private LAN IPs, MAC/email
/// addresses, UNC hosts, home directories, and literal values in [context].
String redactDiagnostics(
  String input, [
  RedactionContext context = const RedactionContext(),
]) {
  if (input.isEmpty) return input;
  var out = input;
  out = out.replaceAllMapped(_authHeader, (m) => '${m.group(1)} <redacted>');
  out = out.replaceAll(_jwt, '<jwt>');
  out = out.replaceAllMapped(_url, _redactUrl);
  out = out.replaceAllMapped(_unc, (m) => '${m.group(1)}\\\\<host>\\');

  final literals = [...context.literals]
    ..sort((a, b) => b.$1.length.compareTo(a.$1.length));
  for (final (text, label) in literals) {
    out = out.replaceAll(
      RegExp(RegExp.escape(text), caseSensitive: false),
      label,
    );
  }
  out = out.replaceAllMapped(_winHome, (m) => '${m.group(1)}<user>');
  out = out.replaceAllMapped(_unixHome, (m) => '${m.group(1)}<user>');
  out = out.replaceAll(_mac, '<mac>');
  out = out.replaceAllMapped(_ipv4, (m) {
    final parts = [for (var i = 1; i <= 4; i++) int.parse(m.group(i)!)];
    if (parts.any((p) => p > 255)) return m.group(0)!;
    if (parts[0] == 127 || parts.every((p) => p == 0)) return m.group(0)!;
    if (parts.every((p) => p == 255)) return m.group(0)!;
    return _ipv4Label(parts[0], parts[1]);
  });
  out = out.replaceAll(_ipv6Full, '<ip>');
  out = out.replaceAllMapped(_ipv6Short, (m) {
    final s = m.group(0)!;
    if (s == '::1' || s == '::' || !s.contains(RegExp(r'\d'))) return s;
    return '<ip>';
  });
  out = out.replaceAll(_email, '<email>');
  out = out.replaceAllMapped(
    _secretKv,
    (m) => '${m.group(1)}${m.group(2)}<redacted>',
  );
  return out;
}

// ---------------------------------------------------------------------------
// Zero-dependency pure-Dart PKZIP bundle builder (`dart:io` ZLibCodec raw + CRC32)
// ---------------------------------------------------------------------------

final Uint32List _crc32Table = _buildCrc32Table();

Uint32List _buildCrc32Table() {
  final table = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var j = 0; j < 8; j++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[i] = c & 0xFFFFFFFF;
  }
  return table;
}

int _computeCrc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc = _crc32Table[(crc ^ b) & 0xFF] ^ (crc >>> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// Encodes UTF-8 text files into a standard PKZIP archive (DEFLATE method 8)
/// with zero third-party packages.
Uint8List encodePureDartZip(Map<String, String> files, {DateTime? now}) {
  final stamp = (now ?? DateTime.now()).toUtc();
  final dosYear = (stamp.year - 1980).clamp(0, 127);
  final dosDate = (dosYear << 9) | (stamp.month << 5) | stamp.day;
  final dosTime =
      (stamp.hour << 11) | (stamp.minute << 5) | (stamp.second ~/ 2);
  final codec = ZLibCodec(raw: true, level: 6);

  final out = BytesBuilder(copy: false);
  final centralDir = BytesBuilder(copy: false);
  var entryCount = 0;

  void writeU16(BytesBuilder b, int v) {
    b
      ..addByte(v & 0xFF)
      ..addByte((v >>> 8) & 0xFF);
  }

  void writeU32(BytesBuilder b, int v) {
    b
      ..addByte(v & 0xFF)
      ..addByte((v >>> 8) & 0xFF)
      ..addByte((v >>> 16) & 0xFF)
      ..addByte((v >>> 24) & 0xFF);
  }

  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final rawBytes = utf8.encode(entry.value);
    final crc = _computeCrc32(rawBytes);
    final compressed = codec.encode(rawBytes);
    final localOffset = out.length;

    // Local file header (`PK\x03\x04`)
    writeU32(out, 0x04034b50);
    writeU16(out, 20); // version needed (2.0)
    writeU16(out, 0x0800); // UTF-8 filename flag
    writeU16(out, 8); // compression method: DEFLATE
    writeU16(out, dosTime);
    writeU16(out, dosDate);
    writeU32(out, crc);
    writeU32(out, compressed.length);
    writeU32(out, rawBytes.length);
    writeU16(out, nameBytes.length);
    writeU16(out, 0); // extra field len
    out
      ..add(nameBytes)
      ..add(compressed);

    // Central directory header (`PK\x01\x02`)
    writeU32(centralDir, 0x02014b50);
    writeU16(centralDir, 20); // version made by
    writeU16(centralDir, 20); // version needed
    writeU16(centralDir, 0x0800); // UTF-8 flag
    writeU16(centralDir, 8); // DEFLATE
    writeU16(centralDir, dosTime);
    writeU16(centralDir, dosDate);
    writeU32(centralDir, crc);
    writeU32(centralDir, compressed.length);
    writeU32(centralDir, rawBytes.length);
    writeU16(centralDir, nameBytes.length);
    writeU16(centralDir, 0); // extra len
    writeU16(centralDir, 0); // comment len
    writeU16(centralDir, 0); // disk number start
    writeU16(centralDir, 0); // internal file attrs
    writeU32(centralDir, 0); // external file attrs
    writeU32(centralDir, localOffset);
    centralDir.add(nameBytes);

    entryCount++;
  }

  final cdOffset = out.length;
  final cdBytes = centralDir.takeBytes();
  out.add(cdBytes);

  // End of central directory record (`PK\x05\x06`)
  writeU32(out, 0x06054b50);
  writeU16(out, 0); // disk number
  writeU16(out, 0); // disk with central dir
  writeU16(out, entryCount);
  writeU16(out, entryCount);
  writeU32(out, cdBytes.length);
  writeU32(out, cdOffset);
  writeU16(out, 0); // zip comment len

  return out.takeBytes();
}

/// Filename for an exported FirePlayer diagnostic bundle.
String diagnosticsFileName(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'fira-diagnostics-${now.year}${two(now.month)}${two(now.day)}'
      '-${two(now.hour)}${two(now.minute)}${two(now.second)}.zip';
}

const String _kBundleReadme = '''Fira Player Diagnostics Bundle

environment.txt / environment.json
  App version, OS, architecture, locale, playback/plugin summary, source kinds.
diagnostics.log
  Recent diagnostic log tail (redacted before bundling).
context.txt (optional)
  Problem description or error excerpt entered by the user (redacted).

Redacted automatically: tokens, credentials, URL query values, private hosts,
LAN/public IP addresses, MAC addresses, e-mail addresses, and home directories.
''';

/// Builds a redacted PKZIP diagnostic bundle using pure Dart + `dart:io`.
Uint8List buildDiagnosticsZip({
  required DiagnosticsEnvironment env,
  List<String> logLines = const [],
  String? problemContext,
  RedactionContext context = const RedactionContext(),
  DateTime? now,
}) {
  final ts = (now ?? DateTime.now()).toUtc();
  final created = ts.toIso8601String();
  final redactedLog = logLines.isEmpty
      ? '(no log lines)\n'
      : '${logLines.map((l) => redactDiagnostics(l, context)).join('\n')}\n';
  final files = <String, String>{
    'README.txt': _kBundleReadme,
    'environment.txt': '${env.toPlainText(context)}\nCreated: $created\n',
    'environment.json': const JsonEncoder.withIndent(
      '  ',
    ).convert({...env.toJson(context), 'created': created}),
    'diagnostics.log': redactedLog,
    if (problemContext != null && problemContext.trim().isNotEmpty)
      'context.txt': '${redactDiagnostics(problemContext.trim(), context)}\n',
  };
  return encodePureDartZip(files, now: ts);
}

// ---------------------------------------------------------------------------
// Prefilled GitHub Issue URL Builder
// ---------------------------------------------------------------------------

/// Formats a prefilled GitHub issue markdown body with redacted excerpt.
String buildFiraIssueBody(
  DiagnosticsEnvironment env, {
  String? bundleName,
  String? problemContext,
  String? diagnosticsExcerpt,
  int? maxEnvRows,
  RedactionContext context = const RedactionContext(),
}) {
  final file = bundleName ?? 'fira-diagnostics-*.zip';
  final buf = StringBuffer()
    ..writeln('## Description')
    ..writeln('<!-- Describe what happened and what you expected. -->')
    ..writeln();
  if (problemContext != null && problemContext.trim().isNotEmpty) {
    buf
      ..writeln(redactDiagnostics(problemContext.trim(), context))
      ..writeln();
  }
  buf
    ..writeln('## Steps to Reproduce')
    ..writeln('1. ')
    ..writeln('2. ')
    ..writeln()
    ..writeln('## Diagnostic Bundle')
    ..writeln('<!-- Attach `$file` here if exported. -->')
    ..writeln();
  if (diagnosticsExcerpt != null && diagnosticsExcerpt.trim().isNotEmpty) {
    final redacted = redactDiagnostics(diagnosticsExcerpt.trim(), context);
    final clipped = redacted.length > 1200
        ? redacted.substring(redacted.length - 1200)
        : redacted;
    buf
      ..writeln('## Diagnostics Excerpt (Redacted)')
      ..writeln('```text')
      ..writeln(clipped)
      ..writeln('```')
      ..writeln();
  }
  buf
    ..writeln('## Environment')
    ..writeln(env.toMarkdown(maxEnvRows, context));
  return buf.toString();
}

/// Builds a prefilled `https://github.com/aoxzh/fira-player/issues/new` URI
/// bounded to [maxLength] characters.
Uri buildFiraIssueUri(
  DiagnosticsEnvironment env, {
  String? bundleName,
  String? problemContext,
  String? diagnosticsExcerpt,
  String repoUrl = kFiraRepoUrl,
  String title = kFiraIssueTitlePlaceholder,
  int maxLength = kFiraIssueUrlMaxLength,
  RedactionContext context = const RedactionContext(),
}) {
  String compose(String body) =>
      '$repoUrl/issues/new?labels=bug'
      '&title=${Uri.encodeComponent(title)}'
      '&body=${Uri.encodeComponent(body)}';

  final attempts = <(String?, String?)>[
    (problemContext, diagnosticsExcerpt),
    (problemContext, null),
    (null, null),
  ];

  final rowCount = env.rows.length;
  for (final (ctx, excerpt) in attempts) {
    for (var n = rowCount; n >= 3; n--) {
      final candidate = compose(
        buildFiraIssueBody(
          env,
          bundleName: bundleName,
          problemContext: ctx,
          diagnosticsExcerpt: excerpt,
          maxEnvRows: n,
          context: context,
        ),
      );
      if (candidate.length <= maxLength) return Uri.parse(candidate);
      if (ctx != null || excerpt != null) break;
    }
  }

  var body = buildFiraIssueBody(
    env,
    bundleName: bundleName,
    maxEnvRows: 3,
    context: context,
  );
  while (body.isNotEmpty && compose(body).length > maxLength) {
    body = body.substring(0, (body.length * 0.9).floor());
  }
  return Uri.parse(compose(body));
}
