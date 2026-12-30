// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// `fira://` 深度链接解析器、安全校验器与分发器（GAP-10b）：
// 支持：
// - `fira://play?tmdb=<id>`
// - `fira://item/<id>`
// - `fira://search?q=<query>`
// - `fira://open?url=<https_url>`（严格仅允许安全的 https:// 公网/非回环链接）

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/app_diagnostic_log.dart';
import '../bridge/fira_core_service.dart';
import '../bridge/fira_library_bridge_ext.dart';
import '../features/anime/community_sources_consent.dart';
import '../features/library/media_detail_page.dart';
import '../features/player/video_player_page.dart';
import '../features/search/search_page.dart';
import '../features/sources/bluray_folder_opener.dart';
import '../features/sources/open_url_dialog.dart';
import '../l10n/generated/app_localizations.dart';
import '../layout/adaptive_layout.dart';
import '../theme/theme.dart';
import '../widgets/fira_motion.dart';

const int kMaxDeepLinkLength = 2048;
const int kMaxRuleShareDeepLinkLength = 64 * 1024;
const int kMaxDeepLinkSearchQueryLength = 200;

final RegExp _controlCharsPattern = RegExp(r'[\x00-\x1F\x7F]');
final RegExp _positiveIntPattern = RegExp(r'^[1-9]\d{0,11}$');
final RegExp _tmdbUidPattern = RegExp(
  r'(?:^|[:/_-])tmdb[:/_-](?:(?:movie|tv|series)[:/_-])?([1-9]\d{0,9})(?:$|[^0-9])',
  caseSensitive: false,
);

/// 深度链接拒绝原因（用于安全校验与 UI 提示）。
enum FiraDeepLinkRejection {
  empty, tooLong, controlCharacters, invalidScheme, unknownRoute,
  invalidId, emptyQuery, unsafeUrlScheme, blockedHost,
  credentialsNotAllowed, malformedUri,
}

/// 已通过安全校验的 `fira://` 深度链接动作。
@immutable
sealed class FiraDeepLink {
  const FiraDeepLink();
  String toUriString();
}

/// `fira://play?tmdb=<id>` — 按 TMDB ID 查找本机片库并立即播放。
@immutable
final class FiraDeepLinkPlayTmdb extends FiraDeepLink {
  const FiraDeepLinkPlayTmdb({required this.tmdbId, this.mediaType});
  final int tmdbId;
  final String? mediaType;

  @override
  String toUriString() => buildFiraPlayTmdbDeepLink(tmdbId, mediaType: mediaType);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraDeepLinkPlayTmdb &&
          tmdbId == other.tmdbId &&
          mediaType == other.mediaType;
  @override
  int get hashCode => Object.hash(tmdbId, mediaType);
  @override
  String toString() => 'FiraDeepLinkPlayTmdb(tmdbId: $tmdbId, mediaType: $mediaType)';
}

/// `fira://item/<id>` — 打开本机片库中指定 ID 的影视详情页。
@immutable
final class FiraDeepLinkItem extends FiraDeepLink {
  const FiraDeepLinkItem({required this.itemId});
  final int itemId;

  @override
  String toUriString() => buildFiraItemDeepLink(itemId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is FiraDeepLinkItem && itemId == other.itemId;
  @override
  int get hashCode => itemId.hashCode;
  @override
  String toString() => 'FiraDeepLinkItem(itemId: $itemId)';
}

/// `fira://search?q=<query>` — 跳转到搜索并立即检索片库。
@immutable
final class FiraDeepLinkSearch extends FiraDeepLink {
  const FiraDeepLinkSearch({required this.query});
  final String query;
  @override
  String toUriString() => buildFiraSearchDeepLink(query);
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is FiraDeepLinkSearch && query == other.query;
  @override
  int get hashCode => query.hashCode;
  @override
  String toString() => 'FiraDeepLinkSearch(query: $query)';
}

/// `fira://open?url=<https_url>` — 严格校验后的 HTTPS 播放直链。
@immutable
final class FiraDeepLinkOpenUrl extends FiraDeepLink {
  const FiraDeepLinkOpenUrl({required this.url});
  final Uri url;

  @override
  String toUriString() => buildFiraOpenUrlDeepLink(url.toString());
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraDeepLinkOpenUrl && url.toString() == other.url.toString();
  @override
  int get hashCode => url.toString().hashCode;
  @override
  String toString() => 'FiraDeepLinkOpenUrl(url: $url)';
}

/// `fira://rule/<base64url>` — 声明式规则分享码（仅在开源渠道经预览确认后导入）。
@immutable
final class FiraDeepLinkRuleImport extends FiraDeepLink {
  const FiraDeepLinkRuleImport({
    required this.shareCode,
    this.previewName,
    this.previewId,
    this.previewDomains = const [],
  });
  final String shareCode;
  final String? previewName;
  final String? previewId;
  final List<String> previewDomains;

  @override
  String toUriString() => shareCode;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraDeepLinkRuleImport && shareCode == other.shareCode;
  @override
  int get hashCode => shareCode.hashCode;
  @override
  String toString() => 'FiraDeepLinkRuleImport(id: $previewId, name: $previewName)';
}

/// 深度链接解析与校验结果。
@immutable
class FiraDeepLinkValidation {
  const FiraDeepLinkValidation.ok(this.link) : rejection = null;
  const FiraDeepLinkValidation.rejected(this.rejection) : link = null;

  final FiraDeepLink? link;
  final FiraDeepLinkRejection? rejection;

  bool get isValid => link != null;
}

/// 构造 `fira://item/<id>` 链接。
String buildFiraItemDeepLink(int itemId) => 'fira://item/$itemId';

/// 构造 `fira://play?tmdb=<id>` 链接。
String buildFiraPlayTmdbDeepLink(int tmdbId, {String? mediaType}) {
  final params = <String, String>{
    'tmdb': '$tmdbId',
    if (mediaType != null && mediaType.trim().isNotEmpty)
      'media': mediaType.trim().toLowerCase(),
  };
  return Uri(scheme: 'fira', host: 'play', queryParameters: params).toString();
}

/// 构造 `fira://search?q=<query>` 链接。
String buildFiraSearchDeepLink(String query) =>
    Uri(scheme: 'fira', host: 'search', queryParameters: {'q': query.trim()}).toString();

/// 构造 `fira://open?url=<https_url>` 链接。
String buildFiraOpenUrlDeepLink(String httpsUrl) =>
    Uri(scheme: 'fira', host: 'open', queryParameters: {'url': httpsUrl.trim()}).toString();

/// 从 [FiraMediaItem.uid] 中尝试提取 TMDB 数字 ID（如 `tmdb:693134` / `tmdb:movie:693134`）。
int? extractTmdbIdFromMediaItem(FiraMediaItem item) {
  final match = _tmdbUidPattern.firstMatch(item.uid);
  if (match == null) return null;
  return int.tryParse(match.group(1) ?? '');
}

/// 快速判断输入文本是否以 `fira://` 开头（不区分大小写）。
bool looksLikeFiraDeepLink(String raw) {
  final trimmed = raw.trim().toLowerCase();
  return trimmed.startsWith('fira://');
}

bool _isBlockedOpenHost(String rawHost) {
  var host = rawHost.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  if (host.isEmpty) return true;
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host == '0.0.0.0' ||
      host == '::1' ||
      host == '::' ||
      host == 'metadata.google.internal' ||
      host.startsWith('fe80:') ||
      host.startsWith('fc00:') ||
      host.startsWith('fd')) {
    return true;
  }
  final ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(host);
  if (ipv4 != null) {
    final a = int.tryParse(ipv4.group(1)!) ?? -1;
    final b = int.tryParse(ipv4.group(2)!) ?? -1;
    final c = int.tryParse(ipv4.group(3)!) ?? -1;
    final d = int.tryParse(ipv4.group(4)!) ?? -1;
    if (a < 0 || a > 255 || b < 0 || b > 255 || c < 0 || c > 255 || d < 0 || d > 255) {
      return true;
    }
    // Block loopback (127.0.0.0/8), unspecified (0.0.0.0/8), and link-local/metadata (169.254.0.0/16).
    if (a == 127 || a == 0 || (a == 169 && b == 254)) {
      return true;
    }
  }
  return false;
}

/// 严格解析并安全校验一条 `fira://` URI，返回详细校验结果。
FiraDeepLinkValidation validateFiraDeepLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.empty);
  }
  final isRuleShare = trimmed.toLowerCase().startsWith('fira://rule/');
  final maxLen = isRuleShare ? kMaxRuleShareDeepLinkLength : kMaxDeepLinkLength;
  if (trimmed.length > maxLen) {
    return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.tooLong);
  }
  if (_controlCharsPattern.hasMatch(trimmed)) {
    return const FiraDeepLinkValidation.rejected(
      FiraDeepLinkRejection.controlCharacters,
    );
  }

  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) {
    return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.malformedUri);
  }
  if (uri.scheme.toLowerCase() != 'fira') {
    return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.invalidScheme);
  }
  if (uri.userInfo.isNotEmpty) {
    return const FiraDeepLinkValidation.rejected(
      FiraDeepLinkRejection.credentialsNotAllowed,
    );
  }

  final route = uri.host.trim().toLowerCase();
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);

  switch (route) {
    case 'play':
      if (segments.isNotEmpty) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.unknownRoute);
      }
      final tmdbRaw = (uri.queryParameters['tmdb'] ?? '').trim();
      if (!_positiveIntPattern.hasMatch(tmdbRaw)) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.invalidId);
      }
      final tmdbId = int.tryParse(tmdbRaw);
      if (tmdbId == null || tmdbId <= 0) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.invalidId);
      }
      final mediaRaw = uri.queryParameters['media']?.trim().toLowerCase();
      final mediaType = (mediaRaw == 'movie' || mediaRaw == 'tv' || mediaRaw == 'series')
          ? mediaRaw
          : null;
      return FiraDeepLinkValidation.ok(
        FiraDeepLinkPlayTmdb(tmdbId: tmdbId, mediaType: mediaType),
      );

    case 'item':
      if (segments.length != 1) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.invalidId);
      }
      final idRaw = segments.first.trim();
      if (!_positiveIntPattern.hasMatch(idRaw)) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.invalidId);
      }
      final itemId = int.tryParse(idRaw);
      if (itemId == null || itemId <= 0) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.invalidId);
      }
      return FiraDeepLinkValidation.ok(FiraDeepLinkItem(itemId: itemId));

    case 'search':
      if (segments.isNotEmpty) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.unknownRoute);
      }
      final q = (uri.queryParameters['q'] ?? '').trim();
      if (q.isEmpty) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.emptyQuery);
      }
      if (_controlCharsPattern.hasMatch(q)) {
        return const FiraDeepLinkValidation.rejected(
          FiraDeepLinkRejection.controlCharacters,
        );
      }
      final clamped = q.length > kMaxDeepLinkSearchQueryLength
          ? q.substring(0, kMaxDeepLinkSearchQueryLength)
          : q;
      return FiraDeepLinkValidation.ok(FiraDeepLinkSearch(query: clamped));

    case 'open':
      if (segments.isNotEmpty) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.unknownRoute);
      }
      final targetRaw = (uri.queryParameters['url'] ?? '').trim();
      if (targetRaw.isEmpty || _controlCharsPattern.hasMatch(targetRaw)) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.malformedUri);
      }
      final targetUri = Uri.tryParse(targetRaw);
      if (targetUri == null || !targetUri.hasScheme) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.malformedUri);
      }
      if (targetUri.scheme.toLowerCase() != 'https') {
        return const FiraDeepLinkValidation.rejected(
          FiraDeepLinkRejection.unsafeUrlScheme,
        );
      }
      if (targetUri.userInfo.isNotEmpty) {
        return const FiraDeepLinkValidation.rejected(
          FiraDeepLinkRejection.credentialsNotAllowed,
        );
      }
      if (!targetUri.hasAuthority || _isBlockedOpenHost(targetUri.host)) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.blockedHost);
      }
      if (targetUri.hasPort && (targetUri.port <= 0 || targetUri.port > 65535)) {
        return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.malformedUri);
      }
      return FiraDeepLinkValidation.ok(FiraDeepLinkOpenUrl(url: targetUri));

    case 'rule':
      if (segments.length != 1) {
        return const FiraDeepLinkValidation.rejected(
          FiraDeepLinkRejection.malformedUri,
        );
      }
      final encoded = segments.first.trim();
      if (encoded.isEmpty ||
          !RegExp(r'^[A-Za-z0-9_-]+={0,2}$').hasMatch(encoded)) {
        return const FiraDeepLinkValidation.rejected(
          FiraDeepLinkRejection.malformedUri,
        );
      }
      String? previewName;
      String? previewId;
      var previewDomains = const <String>[];
      try {
        final padded = base64Url.normalize(encoded);
        final decodedText = utf8.decode(base64Url.decode(padded));
        final parsedJson = jsonDecode(decodedText);
        if (parsedJson is! Map<String, dynamic>) {
          return const FiraDeepLinkValidation.rejected(
            FiraDeepLinkRejection.malformedUri,
          );
        }
        previewId = parsedJson['id']?.toString().trim();
        previewName = parsedJson['name']?.toString().trim();
        final perms = parsedJson['permissions'];
        if (perms is Map && perms['network'] is List) {
          previewDomains = [
            for (final d in (perms['network'] as List)) d.toString(),
          ];
        } else if (parsedJson['baseUrl'] is String) {
          final baseUri = Uri.tryParse(parsedJson['baseUrl'].toString());
          if (baseUri != null && baseUri.host.isNotEmpty) {
            previewDomains = [baseUri.host];
          }
        }
      } catch (_) {
        return const FiraDeepLinkValidation.rejected(
          FiraDeepLinkRejection.malformedUri,
        );
      }
      return FiraDeepLinkValidation.ok(
        FiraDeepLinkRuleImport(
          shareCode: 'fira://rule/$encoded',
          previewName: previewName,
          previewId: previewId,
          previewDomains: previewDomains,
        ),
      );

    default:
      return const FiraDeepLinkValidation.rejected(FiraDeepLinkRejection.unknownRoute);
  }
}

/// 便捷解析入口：仅当 [raw] 为合法且安全的 `fira://` 链接时返回 [FiraDeepLink]，否则返回 `null`。
FiraDeepLink? parseFiraDeepLink(String raw) => validateFiraDeepLink(raw).link;

/// 四语本地化文案辅助（严格遵守 `switch (locale.languageCode)` 四语分支规范）。
String deepLinkLocalized(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  return switch (locale.languageCode.toLowerCase()) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };
}

/// 返回深度链接动作的可读描述（用于命令面板预览与提示）。
String describeFiraDeepLink(Locale locale, FiraDeepLink link) => switch (link) {
  FiraDeepLinkPlayTmdb(:final tmdbId) => deepLinkLocalized(locale, en: 'Play TMDB #$tmdbId', zhHans: '播放 TMDB #$tmdbId', zhHant: '播放 TMDB #$tmdbId', ja: 'TMDB #$tmdbId を再生'),
  FiraDeepLinkItem(:final itemId) => deepLinkLocalized(locale, en: 'Open Library Item #$itemId', zhHans: '打开片库条目 #$itemId', zhHant: '開啟片庫項目 #$itemId', ja: 'ライブラリ項目 #$itemId を開く'),
  FiraDeepLinkSearch(:final query) => deepLinkLocalized(locale, en: 'Search "$query"', zhHans: '搜索「$query」', zhHant: '搜尋「$query」', ja: '「$query」を検索'),
  FiraDeepLinkOpenUrl(:final url) => deepLinkLocalized(locale, en: 'Open HTTPS Stream (${url.host})', zhHans: '打开 HTTPS 链接（${url.host}）', zhHant: '開啟 HTTPS 連結（${url.host}）', ja: 'HTTPS ストリームを開く（${url.host}）'),
  FiraDeepLinkRuleImport(:final previewName, :final previewId) => deepLinkLocalized(locale, en: 'Import Rule Plugin (${previewName ?? previewId ?? "Rule"})', zhHans: '导入声明式规则插件（${previewName ?? previewId ?? "规则"}）', zhHant: '匯入宣告式規則外掛（${previewName ?? previewId ?? "規則"}）', ja: 'ルールプラグインをインポート（${previewName ?? previewId ?? "ルール"}）'),
};

/// 返回深度链接拒绝原因的友好四语文案。
String describeFiraDeepLinkRejection(Locale locale, FiraDeepLinkRejection rejection) => switch (rejection) {
  FiraDeepLinkRejection.unsafeUrlScheme => deepLinkLocalized(locale, en: 'Only https:// URLs are allowed for fira://open.', zhHans: 'fira://open 仅允许安全的 https:// 链接。', zhHant: 'fira://open 僅允許安全的 https:// 連結。', ja: 'fira://open では安全な https:// URL のみ許可されます。'),
  FiraDeepLinkRejection.blockedHost => deepLinkLocalized(locale, en: 'Blocked local or unsafe host in fira://open URL.', zhHans: '已拦截本地或高风险主机地址。', zhHant: '已攔截本機或高風險主機位址。', ja: 'ローカルまたは安全でないホストがブロックされました。'),
  FiraDeepLinkRejection.credentialsNotAllowed => deepLinkLocalized(locale, en: 'Embedded credentials in URLs are not allowed.', zhHans: '不允许在链接中嵌入账号密码凭据。', zhHant: '不允許在連結中嵌入帳號密碼憑證。', ja: 'URL に認証情報を含めることはできません。'),
  FiraDeepLinkRejection.invalidId => deepLinkLocalized(locale, en: 'Invalid media or TMDB ID.', zhHans: '无效的影片或 TMDB ID。', zhHant: '無效的影片或 TMDB ID。', ja: '無効なメディアまたは TMDB ID です。'),
  FiraDeepLinkRejection.emptyQuery => deepLinkLocalized(locale, en: 'Search query cannot be empty.', zhHans: '搜索关键词不能为空。', zhHant: '搜尋關鍵字不能為空。', ja: '検索キーワードを入力してください。'),
  _ => deepLinkLocalized(locale, en: 'Invalid fira:// deep link format.', zhHans: '无效的 fira:// 深度链接格式。', zhHant: '無效的 fira:// 深度連結格式。', ja: '無効な fira:// ディープリンク形式です。'),
};

/// 平台级 `fira://` 深度链接监听器（桥接原生 `MethodChannel('dev.fira.player/deep_link')`）。
class FiraDeepLinkListener {
  FiraDeepLinkListener._({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    _controller = StreamController<String>.broadcast(
      onListen: _attach,
      onCancel: _detachIfIdle,
    );
  }

  static const String channelName = 'dev.fira.player/deep_link';
  static const String onDeepLinkMethod = 'onDeepLink';
  static const String getInitialDeepLinkMethod = 'getInitialDeepLink';

  static final FiraDeepLinkListener instance = FiraDeepLinkListener._();

  @visibleForTesting
  factory FiraDeepLinkListener.forTesting(MethodChannel channel) =>
      FiraDeepLinkListener._(channel: channel);

  final MethodChannel _channel;
  late final StreamController<String> _controller;
  String? _initialLaunchDeepLink;
  bool _attached = false;

  Stream<String> get stream => _controller.stream;

  /// Unconsumed `fira://` URI captured from desktop CLI launch arguments.
  String? get pendingInitialLaunchDeepLink => _initialLaunchDeepLink;

  /// Stores the first `fira://` URI passed via desktop CLI launch arguments
  /// (`main(List<String> args)`) so cold-start deep links on Linux & Windows
  /// work seamlessly even when the native channel returns `null`.
  String? setInitialLaunchArgs(List<String> args) {
    _initialLaunchDeepLink = null;
    for (final arg in args) {
      var candidate = arg.trim();
      if (candidate.length >= 2 &&
          ((candidate.startsWith('"') && candidate.endsWith('"')) ||
              (candidate.startsWith("'") && candidate.endsWith("'")))) {
        candidate = candidate.substring(1, candidate.length - 1).trim();
      }
      if (looksLikeFiraDeepLink(candidate)) {
        _initialLaunchDeepLink = candidate;
        return candidate;
      }
    }
    return null;
  }

  void _attach() {
    if (_attached) return;
    _channel.setMethodCallHandler(handleMethodCall);
    _attached = true;
  }

  void _detachIfIdle() {
    if (!_attached || _controller.hasListener) return;
    _channel.setMethodCallHandler(null);
    _attached = false;
  }

  /// 查询原生层冷启动时携带的初始深度链接（纯 Dart 测试环境静默返回 null）；
  /// 若原生层未返回，则消费一次通过 `main(args)` 捕获的 CLI `fira://` 参数。
  Future<String?> fetchInitialDeepLink() async {
    try {
      final raw = await _channel.invokeMethod<String>(getInitialDeepLinkMethod);
      if (raw != null && looksLikeFiraDeepLink(raw)) {
        _initialLaunchDeepLink = null;
        return raw.trim();
      }
    } catch (_) {}
    final cliLink = _initialLaunchDeepLink;
    _initialLaunchDeepLink = null;
    if (cliLink != null && looksLikeFiraDeepLink(cliLink)) {
      return cliLink.trim();
    }
    return null;
  }

  /// 手动投递一条深度链接（用于路由接入与自动化测试）。
  void emitRawUri(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty || _controller.isClosed) return;
    _controller.add(trimmed);
  }

  @visibleForTesting
  Future<void> handleMethodCall(MethodCall call) async {
    if (call.method != onDeepLinkMethod) return;
    final raw = call.arguments;
    if (raw is String && raw.trim().isNotEmpty && !_controller.isClosed) {
      _controller.add(raw.trim());
    }
  }

  Future<void> dispose() async {
    _initialLaunchDeepLink = null;
    if (_attached) {
      _channel.setMethodCallHandler(null);
      _attached = false;
    }
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}

/// 待消费的一次性 `fira://` 深度链接队列（由 `FiraApp` 写入、`FiraAppShell` 消费执行）。
final pendingFiraDeepLinkProvider =
    NotifierProvider<PendingFiraDeepLinkNotifier, String?>(
      PendingFiraDeepLinkNotifier.new,
    );

class PendingFiraDeepLinkNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void enqueue(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isNotEmpty) {
      state = trimmed;
    }
  }

  void clear() => state = null;
}

/// 执行一条原始 `fira://` URI 字符串（含校验、错误提示与动作分发）。
Future<bool> dispatchRawFiraDeepLink(
  BuildContext context,
  WidgetRef ref,
  String rawUri, {
  void Function(int tabIndex)? onNavigateTab,
  @visibleForTesting void Function(FiraPlaybackTarget target)? onPlayTargetForTest,
  @visibleForTesting void Function(FiraMediaDetail detail)? onOpenDetailForTest,
  @visibleForTesting void Function(String query)? onOpenSearchForTest,
  @visibleForTesting void Function(Uri url)? onOpenUrlForTest,
  @visibleForTesting void Function(FiraDeepLinkRuleImport rule)? onImportRuleForTest,
}) async {
  final locale = Localizations.localeOf(context);
  final validation = validateFiraDeepLink(rawUri);
  if (!validation.isValid) {
    final msg = describeFiraDeepLinkRejection(
      locale,
      validation.rejection ?? FiraDeepLinkRejection.malformedUri,
    );
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
    return false;
  }
  return dispatchFiraDeepLink(
    context,
    ref,
    validation.link!,
    onNavigateTab: onNavigateTab,
    onPlayTargetForTest: onPlayTargetForTest,
    onOpenDetailForTest: onOpenDetailForTest,
    onOpenSearchForTest: onOpenSearchForTest,
    onOpenUrlForTest: onOpenUrlForTest,
    onImportRuleForTest: onImportRuleForTest,
  );
}

/// 执行已校验的 [FiraDeepLink] 动作（安全使用 [ProviderContainer]，即使发起对话框已关闭也不会触碰已释放的 `WidgetRef`）。
Future<bool> dispatchFiraDeepLinkInContainer(
  BuildContext context,
  ProviderContainer container,
  FiraDeepLink link, {
  WidgetRef? ref,
  void Function(int tabIndex)? onNavigateTab,
  @visibleForTesting void Function(FiraPlaybackTarget target)? onPlayTargetForTest,
  @visibleForTesting void Function(FiraMediaDetail detail)? onOpenDetailForTest,
  @visibleForTesting void Function(String query)? onOpenSearchForTest,
  @visibleForTesting void Function(Uri url)? onOpenUrlForTest,
  @visibleForTesting void Function(FiraDeepLinkRuleImport rule)? onImportRuleForTest,
}) async {
  final core = container.read(firaCoreProvider);
  final locale = Localizations.localeOf(context);
  final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
  unawaited(
    AppDiagnosticLog.instance.info('DeepLink', 'Dispatching ${link.toUriString()}'),
  );

  void showSnack(String msg) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  FiraUserProfile? activeProfile;
  try {
    activeProfile = await container.read(activeFamilyProfileProvider.future);
  } catch (_) {
    activeProfile = container.read(activeFamilyProfileProvider).asData?.value;
  }
  final isKids = activeProfile?.isKids ?? false;
  final isProfileRestricted =
      activeProfile != null &&
      (activeProfile.isKids || activeProfile.maxRating != null);

  switch (link) {
    case FiraDeepLinkItem(:final itemId):
      FiraMediaDetail? detail;
      if (isProfileRestricted) {
        FiraMediaItem? allowedItem;
        try {
          final scoped = await core.listMediaForProfile(
            profileId: activeProfile.id,
            limit: 500,
          );
          allowedItem = scoped.where((m) => m.id == itemId).firstOrNull;
        } catch (_) {}
        if (!context.mounted) return false;
        if (allowedItem == null) {
          showSnack(
            l10n?.deepLinkProfileRestricted ??
                'This title is restricted or unavailable for the active profile.',
          );
          return false;
        }
        try {
          detail = await core.getMediaDetail(itemId);
        } catch (_) {}
        detail ??= FiraMediaDetail(summary: allowedItem);
      } else {
        try {
          detail = await core.getMediaDetail(itemId);
        } catch (_) {}
        if (detail == null) {
          try {
            final all = await core.listMedia(limit: 500);
            final found = all.where((m) => m.id == itemId).firstOrNull;
            if (found != null) detail = FiraMediaDetail(summary: found);
          } catch (_) {}
        }
      }
      if (!context.mounted) return false;
      if (detail == null) {
        showSnack(
          deepLinkLocalized(
            locale,
            en: 'Media item #$itemId not found in your library.',
            zhHans: '片库中未找到编号为 #$itemId 的影片。',
            zhHant: '片庫中未找到編號為 #$itemId 的影片。',
            ja: 'ライブラリに項目 #$itemId が見つかりません。',
          ),
        );
        return false;
      }
      if (onOpenDetailForTest != null) {
        onOpenDetailForTest(detail);
        return true;
      }
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => MediaDetailPage(
            initialItem: detail!.summary,
            initialDetail: detail,
          ),
        ),
      );
      return true;

    case FiraDeepLinkPlayTmdb(:final tmdbId):
      FiraMediaItem? matched;
      try {
        final all = isProfileRestricted
            ? await core.listMediaForProfile(
                profileId: activeProfile.id,
                limit: 500,
              )
            : await core.listMedia(limit: 500);
        for (final item in all) {
          if (extractTmdbIdFromMediaItem(item) == tmdbId) {
            matched = item;
            break;
          }
        }
        if (matched == null) {
          final searched = isProfileRestricted
              ? await core.searchMediaForProfile(
                  activeProfile.id,
                  '$tmdbId',
                  limit: 20,
                )
              : await core.searchMedia('$tmdbId', limit: 20);
          for (final item in searched) {
            if (extractTmdbIdFromMediaItem(item) == tmdbId) {
              matched = item;
              break;
            }
          }
        }
      } catch (_) {}
      if (!context.mounted) return false;
      if (matched == null) {
        showSnack(
          deepLinkLocalized(
            locale,
            en: 'No local library item matched TMDB #$tmdbId.',
            zhHans: '片库中未匹配到 TMDB #$tmdbId 的影片。',
            zhHant: '片庫中未配對到 TMDB #$tmdbId 的影片。',
            ja: 'TMDB #$tmdbId に一致する項目がライブラリにありません。',
          ),
        );
        return false;
      }
      FiraPlaybackTarget? target;
      final activeProfileId =
          (activeProfile != null && activeProfile.id > 0) ? activeProfile.id : 1;
      try {
        final resolved = await core.resolvePlayback(
          matched.id,
          profileId: activeProfileId,
        );
        if (resolved != null) {
          target = resolved.copyWith(
            profileId: resolved.profileId ?? activeProfileId,
          );
        }
      } catch (_) {}
      if (!context.mounted) return false;
      if (target == null) {
        if (onOpenDetailForTest != null) {
          onOpenDetailForTest(FiraMediaDetail(summary: matched));
          return true;
        }
        await Navigator.of(context).push(
          FiraCinemaPageRoute<void>(
            builder: (_) => MediaDetailPage(initialItem: matched!),
          ),
        );
        return true;
      }
      if (onPlayTargetForTest != null) {
        onPlayTargetForTest(target);
        return true;
      }
      if (await tryOpenLocalOpticalDiscForTarget(
        context,
        target: target,
        ref: ref,
        mediaItemId: matched.id,
      )) {
        return true;
      }
      if (!context.mounted) return false;
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => VideoPlayerPage(target: target!),
        ),
      );
      return true;

    case FiraDeepLinkSearch(:final query):
      if (onOpenSearchForTest != null) {
        onOpenSearchForTest(query);
        return true;
      }
      List<FiraMediaItem> initialHits = const [];
      try {
        initialHits = isProfileRestricted
            ? await core.searchMediaForProfile(
                activeProfile.id,
                query,
                limit: 50,
              )
            : await core.searchMedia(query, limit: 50);
      } catch (_) {}
      if (!context.mounted) return false;
      final l10n = AppLocalizations.of(context);
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (ctx) => _DeepLinkSearchRoutePage(
            title: l10n.navSearch,
            query: query,
            initialResults: initialHits,
          ),
        ),
      );
      return true;

    case FiraDeepLinkOpenUrl(:final url):
      if (isKids) {
        showSnack(
          l10n?.deepLinkKidsBlockedOpenUrl ??
              'External URL playback is disabled in Kids Mode.',
        );
        return false;
      }
      if (onOpenUrlForTest != null) {
        onOpenUrlForTest(url);
        return true;
      }
      if (!context.mounted) return false;
      return showOpenUrlPlaybackDialog(context, initialUrl: url.toString());

    case FiraDeepLinkRuleImport():
      if (isKids) {
        showSnack(
          l10n?.deepLinkKidsBlockedRuleImport ??
              'Rule plugin import is disabled in Kids Mode.',
        );
        return false;
      }
      final isAppStore =
          kFiraIsAppStoreBuild ||
          container.read(communityAppStoreChannelProvider);
      if (isAppStore) {
        showSnack(
          l10n?.deepLinkAppStoreBlockedRuleImport ??
              'Rule plugins are disabled in App Store builds.',
        );
        return false;
      }
      if (onImportRuleForTest != null) {
        onImportRuleForTest(link);
        return true;
      }
      if (!context.mounted) return false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('deeplink_rule_import_dialog'),
          title: Text(
            deepLinkLocalized(
              locale,
              en: 'Import Rule Plugin?',
              zhHans: '确认导入声明式规则插件？',
              zhHant: '確認匯入宣告式規則外掛？',
              ja: 'ルールプラグインをインポートしますか？',
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (link.previewName != null && link.previewName!.isNotEmpty)
                Text(
                  link.previewName!,
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              if (link.previewId != null && link.previewId!.isNotEmpty) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  link.previewId!,
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
              if (link.previewDomains.isNotEmpty) ...[
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  deepLinkLocalized(
                    locale,
                    en: 'Network domains: ${link.previewDomains.join(", ")}',
                    zhHans: '允许访问域名：${link.previewDomains.join(", ")}',
                    zhHant: '允許存取網域：${link.previewDomains.join(", ")}',
                    ja: '許可ドメイン: ${link.previewDomains.join(", ")}',
                  ),
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(AppLocalizations.of(ctx).connectCancel),
            ),
            FilledButton(
              key: const Key('deeplink_rule_import_confirm_btn'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(AppLocalizations.of(ctx).connectAdd),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return false;
      try {
        final imported = await core.pluginImportRule(link.shareCode);
        container.invalidate(pluginsProvider);
        container.invalidate(channelPluginsProvider('open_source'));
        container.read(libraryRefreshTickProvider.notifier).bump();
        showSnack(
          deepLinkLocalized(
            locale,
            en: 'Imported ${imported.length} rule plugin(s).',
            zhHans: '已导入 ${imported.length} 条规则插件。',
            zhHant: '已匯入 ${imported.length} 條規則外掛。',
            ja: '${imported.length} 件のルールプラグインをインポートしました。',
          ),
        );
        return true;
      } catch (e) {
        showSnack('$e');
        return false;
      }
  }
}

/// 执行已校验的 [FiraDeepLink] 动作。
Future<bool> dispatchFiraDeepLink(
  BuildContext context,
  WidgetRef ref,
  FiraDeepLink link, {
  void Function(int tabIndex)? onNavigateTab,
  @visibleForTesting void Function(FiraPlaybackTarget target)? onPlayTargetForTest,
  @visibleForTesting void Function(FiraMediaDetail detail)? onOpenDetailForTest,
  @visibleForTesting void Function(String query)? onOpenSearchForTest,
  @visibleForTesting void Function(Uri url)? onOpenUrlForTest,
  @visibleForTesting void Function(FiraDeepLinkRuleImport rule)? onImportRuleForTest,
}) => dispatchFiraDeepLinkInContainer(
  context,
  ProviderScope.containerOf(context, listen: false),
  link,
  ref: ref,
  onNavigateTab: onNavigateTab,
  onPlayTargetForTest: onPlayTargetForTest,
  onOpenDetailForTest: onOpenDetailForTest,
  onOpenSearchForTest: onOpenSearchForTest,
  onOpenUrlForTest: onOpenUrlForTest,
  onImportRuleForTest: onImportRuleForTest,
);

class _DeepLinkSearchRoutePage extends StatelessWidget {
  const _DeepLinkSearchRoutePage({
    required this.title,
    required this.query,
    required this.initialResults,
  });

  final String title;
  final String query;
  final List<FiraMediaItem> initialResults;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gutter = FiraAdaptiveInfo.of(context).horizontalGutter;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            FiraPageHeader(
              title: title,
              subtitle: query,
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.xs,
              ),
              leading: IconButton(
                tooltip: l10n.playerBack,
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            ),
            Expanded(
              child: SearchPage(
                initialQuery: query,
                initialResults: initialResults,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
