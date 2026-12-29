// 轻量高性能弹幕引擎与独立 Canvas 弹幕层（不干扰 libass 特效字幕渲染）。
//
// 支持：
// 1. 本地 B 站标准 `.xml`（`<d p="time,mode,size,color,...">text</d>`）与弹弹play `.json` 解析；
// 2. 弹弹play 公开在线弹幕检索与拉取；
// 3. CustomPainter 零 Widget 重建渲染，支持滚动/顶部/底部防重叠轨道分配、透明度、字号、速度、
//    显示区域比例（顶部 25%/50%/75%/全屏）与关键词屏蔽。

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 弹幕运动模式。
enum DanmakuMode { rolling, top, bottom }

/// 单条弹幕数据。
@immutable
class DanmakuItem {
  const DanmakuItem({
    required this.timeSec,
    required this.text,
    this.mode = DanmakuMode.rolling,
    this.color = Colors.white,
    this.fontSize = 22,
  });

  final double timeSec;
  final String text;
  final DanmakuMode mode;
  final Color color;
  final double fontSize;
}

/// 弹幕显示配置。
@immutable
class DanmakuConfig {
  const DanmakuConfig({
    this.enabled = true,
    this.opacity = 0.85,
    this.fontScale = 1.0,
    this.durationSec = 8.0,
    this.areaFraction = 0.5,
    this.showRolling = true,
    this.showTop = true,
    this.showBottom = true,
    this.blockedKeywords = const [],
  });

  final bool enabled;
  final double opacity;
  final double fontScale;
  final double durationSec;
  final double areaFraction;
  final bool showRolling;
  final bool showTop;
  final bool showBottom;
  final List<String> blockedKeywords;

  DanmakuConfig copyWith({
    bool? enabled,
    double? opacity,
    double? fontScale,
    double? durationSec,
    double? areaFraction,
    bool? showRolling,
    bool? showTop,
    bool? showBottom,
    List<String>? blockedKeywords,
  }) => DanmakuConfig(
    enabled: enabled ?? this.enabled,
    opacity: opacity ?? this.opacity,
    fontScale: fontScale ?? this.fontScale,
    durationSec: durationSec ?? this.durationSec,
    areaFraction: areaFraction ?? this.areaFraction,
    showRolling: showRolling ?? this.showRolling,
    showTop: showTop ?? this.showTop,
    showBottom: showBottom ?? this.showBottom,
    blockedKeywords: blockedKeywords ?? this.blockedKeywords,
  );
}

final RegExp _biliXmlTagRe = RegExp(
  r'<d\s+p="([^"]+)"[^>]*>([\s\S]*?)</d>',
  caseSensitive: false,
);

/// 解析 B 站标准 XML 弹幕文件（按出现时间升序排列）。
List<DanmakuItem> parseBilibiliXmlDanmaku(String xml) {
  final out = <DanmakuItem>[];
  for (final m in _biliXmlTagRe.allMatches(xml)) {
    final p = (m.group(1) ?? '').split(',');
    if (p.length < 4) continue;
    final time = double.tryParse(p[0].trim());
    if (time == null || !time.isFinite || time < 0) continue;
    final rawMode = int.tryParse(p[1].trim()) ?? 1;
    final mode = switch (rawMode) {
      5 => DanmakuMode.top,
      4 => DanmakuMode.bottom,
      _ => DanmakuMode.rolling,
    };
    final size = (double.tryParse(p[2].trim()) ?? 22).clamp(14.0, 36.0);
    final rgb = int.tryParse(p[3].trim()) ?? 0xFFFFFF;
    final text = _decodeXmlEntities((m.group(2) ?? '').trim());
    if (text.isEmpty) continue;
    out.add(
      DanmakuItem(
        timeSec: time,
        text: text,
        mode: mode,
        color: Color.fromARGB(
          255,
          (rgb >> 16) & 0xFF,
          (rgb >> 8) & 0xFF,
          rgb & 0xFF,
        ),
        fontSize: size,
      ),
    );
  }
  out.sort((a, b) => a.timeSec.compareTo(b.timeSec));
  return out;
}

/// 解析弹弹play / 通用 JSON 弹幕（兼容 `{"comments": [{"p": "t,m,c", "m": "text"}]}` 与列表格式）。
List<DanmakuItem> parseJsonDanmaku(String rawJson) {
  final decoded = jsonDecode(rawJson);
  final List<dynamic> list;
  if (decoded is Map<String, dynamic> && decoded['comments'] is List) {
    list = decoded['comments'] as List<dynamic>;
  } else if (decoded is List) {
    list = decoded;
  } else {
    return const [];
  }

  final out = <DanmakuItem>[];
  for (final entry in list) {
    if (entry is! Map) continue;
    final text = (entry['m'] ?? entry['text'] ?? '').toString().trim();
    if (text.isEmpty) continue;
    double? time;
    var mode = DanmakuMode.rolling;
    var color = Colors.white;

    final pRaw = entry['p']?.toString();
    if (pRaw != null && pRaw.isNotEmpty) {
      final parts = pRaw.split(',');
      time = double.tryParse(parts[0].trim());
      if (parts.length > 1) {
        final mCode = int.tryParse(parts[1].trim()) ?? 1;
        mode = switch (mCode) {
          5 => DanmakuMode.top,
          4 => DanmakuMode.bottom,
          _ => DanmakuMode.rolling,
        };
      }
      if (parts.length > 2) {
        final rgb = int.tryParse(parts[2].trim()) ?? 0xFFFFFF;
        color = Color.fromARGB(
          255,
          (rgb >> 16) & 0xFF,
          (rgb >> 8) & 0xFF,
          rgb & 0xFF,
        );
      }
    } else if (entry['time'] is num) {
      time = (entry['time'] as num).toDouble();
    }
    if (time == null || !time.isFinite || time < 0) continue;
    out.add(DanmakuItem(timeSec: time, text: text, mode: mode, color: color));
  }
  out.sort((a, b) => a.timeSec.compareTo(b.timeSec));
  return out;
}

/// 从本地 `.xml` / `.json` 文件加载弹幕。
Future<List<DanmakuItem>> loadDanmakuFromFile(String path) async {
  final raw = await File(path).readAsString();
  if (path.toLowerCase().endsWith('.json') || raw.trimLeft().startsWith('{') || raw.trimLeft().startsWith('[')) {
    return parseJsonDanmaku(raw);
  }
  return parseBilibiliXmlDanmaku(raw);
}

/// 弹弹play 在线番剧剧集搜索候选。
@immutable
class DandanEpisodeHit {
  const DandanEpisodeHit({
    required this.episodeId,
    required this.animeTitle,
    required this.episodeTitle,
  });

  final int episodeId;
  final String animeTitle;
  final String episodeTitle;
}

/// 弹弹play 公开弹幕检索与拉取客户端。
class DandanplayClient {
  const DandanplayClient._();

  static const String _base = 'https://api.dandanplay.net/api/v2';

  static Future<List<DandanEpisodeHit>> searchEpisodes(String keyword) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse('$_base/search/episodes').replace(
        queryParameters: {'anime': q},
      );
      final req = await client.getUrl(uri);
      req.headers.set('Accept', 'application/json');
      req.headers.set('User-Agent', 'FiraPlayer/0.1');
      final resp = await req.close().timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return const [];
      final body = await resp.transform(utf8.decoder).join();
      final map = jsonDecode(body);
      if (map is! Map || map['animes'] is! List) return const [];
      final hits = <DandanEpisodeHit>[];
      for (final anime in map['animes'] as List) {
        if (anime is! Map) continue;
        final animeTitle = anime['animeTitle']?.toString() ?? '';
        final eps = anime['episodes'];
        if (eps is! List) continue;
        for (final ep in eps) {
          if (ep is! Map) continue;
          final id = ep['episodeId'];
          if (id is! num) continue;
          hits.add(
            DandanEpisodeHit(
              episodeId: id.toInt(),
              animeTitle: animeTitle,
              episodeTitle: ep['episodeTitle']?.toString() ?? '',
            ),
          );
          if (hits.length >= 40) return hits;
        }
      }
      return hits;
    } catch (_) {
      return const [];
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<DanmakuItem>> fetchComments(int episodeId) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse(
        '$_base/comment/$episodeId?withRelated=true',
      );
      final req = await client.getUrl(uri);
      req.headers.set('Accept', 'application/json');
      req.headers.set('User-Agent', 'FiraPlayer/0.1');
      final resp = await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return const [];
      final body = await resp.transform(utf8.decoder).join();
      return parseJsonDanmaku(body);
    } catch (_) {
      return const [];
    } finally {
      client.close(force: true);
    }
  }
}

/// 计算倍速感知弹幕媒体时长（Kazumi 2.5.0 对标）：
/// 媒体时间按 `playbackSpeed` 推进，将滚动/静止时长同步乘以倍速，
/// 使 1.5× / 2.0× 倍速播放时弹幕在屏幕上的真实视觉飘速保持平稳清晰，不发虚模糊。
double computeSpeedAwareDanmakuDurationSec(
  double baseDurationSec,
  double playbackSpeed,
) {
  final safeSpeed = playbackSpeed.clamp(0.25, 4.0);
  return baseDurationSec * safeSpeed;
}

/// 计算指定媒体时刻下某条滚动弹幕的水平归一化进度 `[0, 1]`（供绘制器与单测复用）。
double computeDanmakuRollingProgress({
  required double nowSec,
  required double itemTimeSec,
  required double baseDurationSec,
  double playbackSpeed = 1.0,
}) {
  final effectiveDur = computeSpeedAwareDanmakuDurationSec(
    baseDurationSec.clamp(4.0, 14.0),
    playbackSpeed,
  );
  if (effectiveDur <= 0) return 1.0;
  return (nowSec - itemTimeSec) / effectiveDur;
}

/// Bounded LRU cache of laid-out [TextPainter]s for 60fps Danmaku rendering.
/// Eliminates per-frame HarfBuzz/Skia text re-layout and disposes native
/// Paragraph handles deterministically on eviction or overlay teardown.
class DanmakuTextPainterCache {
  DanmakuTextPainterCache({this.maxEntries = 160});

  final int maxEntries;
  final LinkedHashMap<String, TextPainter> _entries =
      LinkedHashMap<String, TextPainter>();
  int _layoutCount = 0;

  @visibleForTesting
  int get length => _entries.length;

  @visibleForTesting
  int get layoutCount => _layoutCount;

  TextPainter acquire({
    required String text,
    required Color color,
    required double fontSize,
    required double opacity,
  }) {
    final safeOpacity = opacity.clamp(0.15, 1.0);
    final key =
        '$text|${color.toARGB32()}|${fontSize.toStringAsFixed(1)}|${safeOpacity.toStringAsFixed(2)}';
    final existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing;
      return existing;
    }

    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color.withValues(alpha: safeOpacity),
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          shadows: [
            Shadow(
              color: Colors.black.withValues(alpha: opacity.clamp(0.2, 0.95)),
              blurRadius: 3,
              offset: const Offset(1, 1),
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    _layoutCount++;
    _entries[key] = tp;

    while (_entries.length > maxEntries) {
      final oldestKey = _entries.keys.first;
      final evicted = _entries.remove(oldestKey);
      evicted?.dispose();
    }
    return tp;
  }

  void clear() {
    for (final tp in _entries.values) {
      tp.dispose();
    }
    _entries.clear();
  }

  void dispose() => clear();
}

/// 独立 Canvas 弹幕图层（直接监听 `positionVN`，复用 LRU `TextPainter` 缓存，60fps 零 Widget 重建）。
class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({
    super.key,
    required this.items,
    required this.positionListenable,
    required this.config,
    this.playbackSpeed = 1.0,
  });

  final List<DanmakuItem> items;
  final ValueListenable<Duration> positionListenable;
  final DanmakuConfig config;
  final double playbackSpeed;

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay> {
  final DanmakuTextPainterCache _painterCache = DanmakuTextPainterCache();

  @override
  void didUpdateWidget(covariant DanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.config.enabled ||
        widget.items.isEmpty ||
        oldWidget.config.fontScale != widget.config.fontScale ||
        oldWidget.config.opacity != widget.config.opacity ||
        !identical(oldWidget.items, widget.items)) {
      _painterCache.clear();
    }
  }

  @override
  void dispose() {
    _painterCache.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.config.enabled || widget.items.isEmpty) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _DanmakuPainter(
            items: widget.items,
            positionListenable: widget.positionListenable,
            config: widget.config,
            playbackSpeed: widget.playbackSpeed,
            painterCache: _painterCache,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter({
    required this.items,
    required this.positionListenable,
    required this.config,
    required this.painterCache,
    this.playbackSpeed = 1.0,
  }) : _normalizedBlocked = [
         for (final kw in config.blockedKeywords)
           if (kw.trim().isNotEmpty) kw.trim().toLowerCase(),
       ],
       super(repaint: positionListenable);

  final List<DanmakuItem> items;
  final ValueListenable<Duration> positionListenable;
  final DanmakuConfig config;
  final DanmakuTextPainterCache painterCache;
  final double playbackSpeed;
  final List<String> _normalizedBlocked;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || items.isEmpty) return;

    final nowSec = positionListenable.value.inMilliseconds / 1000.0;
    final rollingDur = computeSpeedAwareDanmakuDurationSec(
      config.durationSec.clamp(4.0, 14.0),
      playbackSpeed,
    );
    final staticDur = computeSpeedAwareDanmakuDurationSec(4.0, playbackSpeed);
    final windowStart = nowSec - (rollingDur > staticDur ? rollingDur : staticDur);

    // 二分查找当前时间窗口起点，10 万条弹幕也仅遍历可见的几十条。
    var lo = 0;
    var hi = items.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (items[mid].timeSec < windowStart) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }

    final lineHeight = (26.0 * config.fontScale).clamp(18.0, 44.0);
    final usableHeight = (size.height * config.areaFraction).clamp(lineHeight, size.height);
    final maxLanes = (usableHeight / lineHeight).floor().clamp(1, 24);

    var topLane = 0;
    var bottomLane = 0;
    var drawn = 0;
    const maxDrawn = 60;

    for (int i = lo; i < items.length && drawn < maxDrawn; i++) {
      final item = items[i];
      if (item.timeSec > nowSec) break;
      final elapsed = nowSec - item.timeSec;
      final dur = item.mode == DanmakuMode.rolling ? rollingDur : staticDur;
      if (elapsed < 0 || elapsed > dur) continue;

      if (item.mode == DanmakuMode.rolling && !config.showRolling) continue;
      if (item.mode == DanmakuMode.top && !config.showTop) continue;
      if (item.mode == DanmakuMode.bottom && !config.showBottom) continue;
      if (_isBlocked(item.text)) continue;

      final fontSize = (item.fontSize * config.fontScale).clamp(13.0, 38.0);
      final tp = painterCache.acquire(
        text: item.text,
        color: item.color,
        fontSize: fontSize,
        opacity: config.opacity,
      );

      double dx;
      double dy;
      switch (item.mode) {
        case DanmakuMode.rolling:
          final progress = elapsed / dur;
          dx = size.width - progress * (size.width + tp.width);
          final lane = i % maxLanes;
          dy = 12.0 + lane * lineHeight;
        case DanmakuMode.top:
          dx = (size.width - tp.width) / 2;
          dy = 12.0 + (topLane % maxLanes) * lineHeight;
          topLane++;
        case DanmakuMode.bottom:
          dx = (size.width - tp.width) / 2;
          dy = size.height - 28.0 - ((bottomLane % maxLanes) + 1) * lineHeight;
          bottomLane++;
      }

      tp.paint(canvas, Offset(dx, dy));
      drawn++;
    }
  }

  bool _isBlocked(String text) {
    if (_normalizedBlocked.isEmpty) return false;
    final lower = text.toLowerCase();
    for (final k in _normalizedBlocked) {
      if (lower.contains(k)) return true;
    }
    return false;
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) =>
      oldDelegate.items != items ||
      oldDelegate.config != config ||
      oldDelegate.painterCache != painterCache ||
      (oldDelegate.playbackSpeed - playbackSpeed).abs() > 0.001;
}

String _decodeXmlEntities(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'");
