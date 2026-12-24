// Local JSON persistence helper under `<appSupportDir>/fira_kazumi/`.

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'kazumi_models.dart';

/// Local JSON persistence helper under `<appSupportDir>/fira_kazumi/`.
class KazumiLocalStore {
  const KazumiLocalStore({this.overrideDir, this.memoryOnly = false});

  final Directory? overrideDir;
  final bool memoryOnly;

  Future<File?> _file(String name) async {
    if (memoryOnly) return null;
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      final dir = Directory('${root.path}${Platform.pathSeparator}fira_kazumi');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$name');
    } catch (_) {
      return null;
    }
  }

  Future<List<KazumiRuleModel>> loadRules() async {
    try {
      final f = await _file('rules.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(KazumiRuleModel.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveRules(List<KazumiRuleModel> rules) async {
    try {
      final f = await _file('rules.json');
      if (f == null) return;
      f.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(
          rules.map((r) => r.toJson()).toList(growable: false),
        ),
        flush: true,
      );
    } catch (_) {}
  }

  Future<List<KazumiWatchRecord>> loadHistory() async {
    try {
      final f = await _file('history.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(KazumiWatchRecord.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveHistory(List<KazumiWatchRecord> items) async {
    try {
      final f = await _file('history.json');
      if (f == null) return;
      f.writeAsStringSync(
        jsonEncode(items.map((r) => r.toJson()).toList(growable: false)),
        flush: true,
      );
    } catch (_) {}
  }
}

/// Fetches Bangumi public daily airing calendar (`https://api.bgm.tv/calendar`).
Future<List<BangumiAiringItem>> fetchBangumiCalendar({
  required Future<String> Function(
    String url, {
    bool usePost,
    Map<String, String> headers,
  })
  fetcher,
}) async {
  try {
    final raw = await fetcher(
      'https://api.bgm.tv/calendar',
      headers: const {'User-Agent': 'FiraPlayer/0.2 (MPL-2.0)'},
    );
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <BangumiAiringItem>[];
    for (final day in decoded) {
      if (day is! Map<String, dynamic>) continue;
      final weekday = (day['weekday']?['id'] as num?)?.toInt() ?? 1;
      final items = day['items'];
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final cn = item['name_cn']?.toString().trim() ?? '';
        final orig = item['name']?.toString().trim() ?? '';
        final title = cn.isNotEmpty ? cn : orig;
        if (title.isEmpty) continue;
        final imgs = item['images'];
        out.add(
          BangumiAiringItem(
            id: (item['id'] as num?)?.toInt() ?? 0,
            title: title,
            originalTitle: orig != title ? orig : null,
            coverUrl: imgs is Map
                ? (imgs['common'] ?? imgs['large'] ?? imgs['medium'])
                      ?.toString()
                : null,
            score: (item['rating']?['score'] as num?)?.toDouble(),
            episodeCount:
                (item['eps'] as num?)?.toInt() ??
                (item['eps_count'] as num?)?.toInt(),
            weekday: weekday.clamp(1, 7),
          ),
        );
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}
