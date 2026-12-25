// 字幕增强工具集：libmpv 样式定制、双字幕切换、SRT/VTT/ASS 解析与 AI 双语字幕翻译（ENR-06）。

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../theme/theme.dart';

/// 字幕样式与双字幕配置（下发至 libmpv）。
@immutable
class FiraSubtitleStyle {
  const FiraSubtitleStyle({
    this.fontSize = 48.0,
    this.verticalPos = 95,
    this.borderSize = 2.5,
    this.secondarySubId,
  });

  final double fontSize;
  final int verticalPos;
  final double borderSize;
  final String? secondarySubId;

  FiraSubtitleStyle copyWith({
    double? fontSize,
    int? verticalPos,
    double? borderSize,
    String? secondarySubId,
    bool clearSecondary = false,
  }) => FiraSubtitleStyle(
    fontSize: fontSize ?? this.fontSize,
    verticalPos: verticalPos ?? this.verticalPos,
    borderSize: borderSize ?? this.borderSize,
    secondarySubId: clearSecondary
        ? null
        : (secondarySubId ?? this.secondarySubId),
  );

  Future<void> applyToPlayer(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final props = <String, String>{
      'sub-font-size': fontSize.round().clamp(24, 96).toString(),
      'sub-pos': verticalPos.clamp(50, 100).toString(),
      'sub-border-size': borderSize.toStringAsFixed(1),
      'secondary-sid': (secondarySubId == null || secondarySubId!.isEmpty)
          ? 'no'
          : secondarySubId!,
    };
    for (final e in props.entries) {
      try {
        await platform.setProperty(e.key, e.value);
      } catch (_) {}
    }
  }
}

/// 单条 SRT/VTT 字幕块。
@immutable
class SubtitleCue {
  const SubtitleCue({
    required this.index,
    required this.timing,
    required this.text,
  });

  final int index;
  final String timing;
  final String text;
}

/// 解析标准 SRT / WebVTT 字幕文本为结构化时间轴条目。
List<SubtitleCue> parseSrtOrVtt(String raw) {
  final normalized = raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceFirst(RegExp(r'^\uFEFF?WEBVTT[^\n]*\n+'), '');
  final blocks = normalized.split(RegExp(r'\n{2,}'));
  final cues = <SubtitleCue>[];
  var seq = 1;
  for (final block in blocks) {
    final lines = block
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) continue;
    final timingIdx = lines.indexWhere((l) => l.contains('-->'));
    if (timingIdx < 0 || timingIdx + 1 >= lines.length) continue;
    final timing = lines[timingIdx].replaceAll('.', ',');
    final text = lines.sublist(timingIdx + 1).join('\n');
    if (text.trim().isEmpty) continue;
    cues.add(SubtitleCue(index: seq++, timing: timing, text: text));
  }
  return cues;
}

/// 将原文字幕与译文列表合成为双语对照 SRT 字符串（译文在上 / 原文在下，或原文+译文）。
String buildBilingualSrt(
  List<SubtitleCue> cues,
  List<String> translations,
) {
  final buf = StringBuffer();
  for (int i = 0; i < cues.length; i++) {
    final cue = cues[i];
    final translated = (i < translations.length ? translations[i] : '').trim();
    buf.writeln(cue.index);
    buf.writeln(cue.timing);
    if (translated.isNotEmpty && translated != cue.text.trim()) {
      buf.writeln(translated);
      buf.writeln(cue.text);
    } else {
      buf.writeln(cue.text);
    }
    buf.writeln();
  }
  return buf.toString();
}

/// AI 双语字幕翻译完成结果（记录是否经 Rust SQLite 缓存加速）。
@immutable
class AiBilingualTranslationOutcome {
  const AiBilingualTranslationOutcome({
    required this.outputPath,
    required this.format,
    required this.fromCache,
    required this.usedRustCore,
  });

  final String outputPath;
  final String format;
  final bool fromCache;
  final bool usedRustCore;
}

/// 从本地路径或远端回环代理 HTTP(S) URI 读取字幕全文（支持 VFS 远端侧车字幕）。
Future<String> loadSubtitleSourceContent(String pathOrUri) async {
  final trimmed = pathOrUri.trim();
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(trimmed));
      final resp = await req.close().timeout(const Duration(seconds: 20));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('Failed to read remote subtitle (HTTP ${resp.statusCode})');
      }
      final bytes = await resp.fold<List<int>>(
        <int>[],
        (prev, chunk) => prev..addAll(chunk),
      );
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }
  final bytes = await File(trimmed).readAsBytes();
  return utf8.decode(bytes, allowMalformed: true);
}

String? _inferSubtitleFormatHint(String pathOrUri) {
  final lower = pathOrUri.toLowerCase().split('?').first;
  if (lower.endsWith('.ass') || lower.endsWith('.ssa')) return 'ass';
  if (lower.endsWith('.vtt')) return 'vtt';
  if (lower.endsWith('.srt')) return 'srt';
  return null;
}

/// AI 双语字幕翻译客户端（优先经 Rust 核心 `translateSubtitleBilingual` 支持 ASS/SRT/VTT、
/// 远端 VFS 字幕、播放位置优先调度与 SQLite `subtitle_translation_cache`；未连接核心时回落纯 Dart SRT/VTT）。
class AiBilingualSubtitleTranslator {
  const AiBilingualSubtitleTranslator({
    required this.endpoint,
    required this.model,
    this.apiKey,
    this.targetLanguage = 'zh-CN',
    this.mode = 'bilingual_translated_top',
  });

  final String endpoint;
  final String model;
  final String? apiKey;
  final String targetLanguage;
  final String mode;

  /// 将本地或远端 VFS 字幕（ASS/SSA/SRT/VTT）翻译为双语字幕并写入本地缓存文件。
  /// 当 [core] 可用时优先走 Rust 核心（支持 ASS 样式保留、SQLite 缓存与 playhead 优先）；
  /// 离线或核心未初始化时自动优雅回落至纯 Dart SRT/VTT 翻译器。
  Future<AiBilingualTranslationOutcome> translateSourceToBilingual({
    required String sourcePathOrUri,
    FiraCoreService? core,
    String? formatHint,
    Duration focusPosition = Duration.zero,
    Directory? cacheDirOverride,
    void Function(int done, int total)? onProgress,
  }) async {
    final raw = await loadSubtitleSourceContent(sourcePathOrUri);
    final hint = formatHint ?? _inferSubtitleFormatHint(sourcePathOrUri);

    if (core != null) {
      final rustRes = await core.translateSubtitleBilingual(
        sourceContent: raw,
        formatHint: hint,
        focusTimeMs: focusPosition.inMilliseconds,
        mode: mode,
        baseUrl: endpoint,
        apiKey: apiKey,
        model: model,
        targetLang: targetLanguage,
      );
      if (rustRes != null && rustRes.content.trim().isNotEmpty) {
        final ext = _normalizeSubtitleExtension(rustRes.format, fallback: hint);
        final outPath = await _writeCachedBilingualFile(
          sourceKey: '$sourcePathOrUri|$targetLanguage|$mode|$ext',
          content: rustRes.content,
          extension: ext,
          cacheDirOverride: cacheDirOverride,
        );
        return AiBilingualTranslationOutcome(
          outputPath: outPath,
          format: ext,
          fromCache: rustRes.fromCache,
          usedRustCore: true,
        );
      }
    }

    // Fallback: Dart-only SRT/VTT batch translator when core is offline/uninitialized.
    final cues = parseSrtOrVtt(raw);
    if (cues.isEmpty) {
      throw const FormatException(
        'No valid SRT/VTT subtitle cues found (ASS requires native Rust core).',
      );
    }

    final translations = List<String>.filled(cues.length, '');
    const batchSize = 20;
    for (int start = 0; start < cues.length; start += batchSize) {
      final end = (start + batchSize).clamp(0, cues.length);
      final slice = cues.sublist(start, end);
      final batchResult = await _translateBatch(slice);
      for (int i = 0; i < slice.length; i++) {
        translations[start + i] = i < batchResult.length ? batchResult[i] : '';
      }
      onProgress?.call(end, cues.length);
    }

    final outContent = buildBilingualSrt(cues, translations);
    final outPath = await _writeCachedBilingualFile(
      sourceKey: sourcePathOrUri,
      content: outContent,
      extension: 'srt',
      cacheDirOverride: cacheDirOverride,
    );
    return AiBilingualTranslationOutcome(
      outputPath: outPath,
      format: 'srt',
      fromCache: false,
      usedRustCore: false,
    );
  }

  /// 兼容旧接口：将本地 `.srt`/`.vtt`/`.ass` 文件翻译为双语字幕并返回缓存路径。
  Future<String> translateFileToBilingualSrt(
    String sourcePath, {
    FiraCoreService? core,
    Duration focusPosition = Duration.zero,
    void Function(int done, int total)? onProgress,
  }) async {
    final outcome = await translateSourceToBilingual(
      sourcePathOrUri: sourcePath,
      core: core,
      focusPosition: focusPosition,
      onProgress: onProgress,
    );
    return outcome.outputPath;
  }

  String _normalizeSubtitleExtension(String rawFormat, {String? fallback}) {
    final clean = rawFormat.trim().toLowerCase();
    if (clean == 'ass' || clean == 'ssa') return 'ass';
    if (clean == 'vtt' || clean == 'webvtt') return 'vtt';
    if (clean == 'srt') return 'srt';
    return fallback ?? 'srt';
  }

  Future<String> _writeCachedBilingualFile({
    required String sourceKey,
    required String content,
    required String extension,
    Directory? cacheDirOverride,
  }) async {
    final dir = cacheDirOverride ?? await getTemporaryDirectory();
    final cacheDir = Directory(
      '${dir.path}${Platform.pathSeparator}fira_bilingual_subs',
    );
    if (!cacheDir.existsSync()) {
      await cacheDir.create(recursive: true);
    }
    final hash = sourceKey.hashCode.abs().toRadixString(16);
    final outFile = File(
      '${cacheDir.path}${Platform.pathSeparator}bilingual_$hash.$extension',
    );
    await outFile.writeAsString(content, flush: true);
    return outFile.path;
  }

  Future<List<String>> _translateBatch(List<SubtitleCue> batch) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final base = endpoint.trim().replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse(
        base.endsWith('/chat/completions') ? base : '$base/chat/completions',
      );
      final numbered = [
        for (int i = 0; i < batch.length; i++)
          '${i + 1}|${batch[i].text.replaceAll('\n', ' / ')}',
      ].join('\n');

      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      if (apiKey != null && apiKey!.trim().isNotEmpty) {
        req.headers.set('Authorization', 'Bearer ${apiKey!.trim()}');
      }
      req.write(
        jsonEncode({
          'model': model,
          'temperature': 0.2,
          'messages': [
            {
              'role': 'system',
              'content':
                  'You are a professional cinema subtitle translator. Translate each numbered line into natural $targetLanguage. Return strictly one line per input in format "N|translation" with no extra commentary.',
            },
            {'role': 'user', 'content': numbered},
          ],
        }),
      );
      final resp = await req.close().timeout(const Duration(seconds: 45));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException('Translator HTTP ${resp.statusCode}');
      }
      final body = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      final content = (decoded is Map &&
              decoded['choices'] is List &&
              (decoded['choices'] as List).isNotEmpty)
          ? (decoded['choices'][0]['message']?['content']?.toString() ?? '')
          : '';
      final parsed = List<String>.filled(batch.length, '');
      for (final line in content.split('\n')) {
        final idxSep = line.indexOf('|');
        if (idxSep <= 0) continue;
        final n = int.tryParse(line.substring(0, idxSep).trim());
        if (n != null && n >= 1 && n <= batch.length) {
          parsed[n - 1] = line.substring(idxSep + 1).trim();
        }
      }
      return parsed;
    } finally {
      client.close(force: true);
    }
  }
}

/// 弹出对话框选择外挂字幕（支持当前视频 VFS 远端字幕或本机 ASS/SRT/VTT）
/// 并优先调用 Rust `translateSubtitleBilingual` 生成双语字幕文件（支持 SQLite 缓存与播放进度优先）。
Future<AiBilingualTranslationOutcome?> promptAiBilingualSubtitleTranslateDetailed(
  BuildContext context, {
  FiraCoreService? core,
  List<FiraExternalSubtitle> externalSubtitles = const [],
  Duration focusPosition = Duration.zero,
}) async {
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final textSubtitles = externalSubtitles
      .where((s) => const {'srt', 'vtt', 'ass', 'ssa'}.contains(s.format.toLowerCase()))
      .toList();

  String? selectedSource = textSubtitles.isNotEmpty ? textSubtitles.first.uri : null;
  String? selectedFormat = textSubtitles.isNotEmpty ? textSubtitles.first.format : null;

  if (selectedSource == null) {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['ass', 'ssa', 'srt', 'vtt'],
    );
    selectedSource = picked.isEmpty ? null : picked.first.path;
    if (selectedSource == null || !context.mounted) return null;
  }

  final endpointCtrl = TextEditingController(text: 'http://127.0.0.1:11434/v1');
  final modelCtrl = TextEditingController(text: 'qwen2.5:7b');
  final keyCtrl = TextEditingController();
  var targetLang = zh ? 'zh-CN' : 'en';
  var mode = 'bilingual_translated_top';

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text(zh ? 'AI 双语字幕翻译' : 'AI Bilingual Subtitle Translate'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (textSubtitles.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  key: ValueKey('ai_sub_source_$selectedSource'),
                  initialValue: selectedSource,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: zh ? '源字幕（支持 VFS 远端 / ASS / SRT / VTT）' : 'Source Subtitle (VFS / ASS / SRT / VTT)',
                  ),
                  items: [
                    for (final ext in textSubtitles)
                      DropdownMenuItem(
                        value: ext.uri,
                        child: Text(
                          '${ext.title} (${ext.format.toUpperCase()})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (selectedSource != null &&
                        !textSubtitles.any((e) => e.uri == selectedSource))
                      DropdownMenuItem(
                        value: selectedSource,
                        child: Text(
                          '${selectedSource!.split(RegExp(r'[/\\]')).last} (${(selectedFormat ?? 'LOCAL').toUpperCase()})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (val) {
                    if (val == null) return;
                    final hit = textSubtitles.where((e) => e.uri == val).firstOrNull;
                    setDialogState(() {
                      selectedSource = val;
                      selectedFormat = hit?.format ?? _inferSubtitleFormatHint(val);
                    });
                  },
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () async {
                      final picked = await FilePicker.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const ['ass', 'ssa', 'srt', 'vtt'],
                      );
                      if (!ctx.mounted) return;
                      final p = picked.isEmpty ? null : picked.first.path;
                      if (p != null) {
                        setDialogState(() {
                          selectedSource = p;
                          selectedFormat = _inferSubtitleFormatHint(p);
                        });
                      }
                    },
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: Text(zh ? '改选本地字幕文件…' : 'Pick Local File…'),
                  ),
                ),
              ],
              TextField(
                controller: endpointCtrl,
                decoration: InputDecoration(
                  labelText: zh
                      ? 'OpenAI 兼容 / Ollama / HY-MT 接口地址'
                      : 'OpenAI / Ollama / HY-MT Endpoint',
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                controller: modelCtrl,
                decoration: InputDecoration(labelText: zh ? '模型名称' : 'Model'),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                controller: keyCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: zh
                      ? 'API Key（留空自动读取设置钥匙串 / 本地 Ollama）'
                      : 'API Key (blank uses saved Settings key)',
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: targetLang,
                      decoration: InputDecoration(
                        labelText: zh ? '目标语言' : 'Target Lang',
                      ),
                      items: const [
                        DropdownMenuItem(value: 'zh-CN', child: Text('简体中文')),
                        DropdownMenuItem(value: 'zh-TW', child: Text('繁體中文')),
                        DropdownMenuItem(value: 'en', child: Text('English')),
                        DropdownMenuItem(value: 'ja', child: Text('日本語')),
                      ],
                      onChanged: (v) {
                        if (v != null) setDialogState(() => targetLang = v);
                      },
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: mode,
                      decoration: InputDecoration(
                        labelText: zh ? '排版方式' : 'Layout',
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'bilingual_translated_top',
                          child: Text(zh ? '译文在上' : 'Trans Top'),
                        ),
                        DropdownMenuItem(
                          value: 'bilingual_original_top',
                          child: Text(zh ? '原文在上' : 'Orig Top'),
                        ),
                        DropdownMenuItem(
                          value: 'translated_only',
                          child: Text(zh ? '仅译文' : 'Trans Only'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) setDialogState(() => mode = v);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(zh ? '开始双语翻译' : 'Translate'),
          ),
        ],
      ),
    ),
  );
  final endpoint = endpointCtrl.text.trim();
  final model = modelCtrl.text.trim();
  final apiKey = keyCtrl.text.trim();
  endpointCtrl.dispose();
  modelCtrl.dispose();
  keyCtrl.dispose();

  if (ok != true || selectedSource == null || !context.mounted) return null;
  final translator = AiBilingualSubtitleTranslator(
    endpoint: endpoint,
    model: model,
    apiKey: apiKey.isEmpty ? null : apiKey,
    targetLanguage: targetLang,
    mode: mode,
  );
  return translator.translateSourceToBilingual(
    sourcePathOrUri: selectedSource!,
    core: core,
    formatHint: selectedFormat,
    focusPosition: focusPosition,
  );
}

/// 兼容旧签名：返回生成的双语字幕路径。
Future<String?> promptAiBilingualSubtitleTranslate(
  BuildContext context, {
  FiraCoreService? core,
  List<FiraExternalSubtitle> externalSubtitles = const [],
  Duration focusPosition = Duration.zero,
}) async {
  final res = await promptAiBilingualSubtitleTranslateDetailed(
    context,
    core: core,
    externalSubtitles: externalSubtitles,
    focusPosition: focusPosition,
  );
  return res?.outputPath;
}
