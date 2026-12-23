// 字幕增强工具集：libmpv 样式定制、双字幕切换、SRT/VTT 解析与 AI 双语字幕翻译。

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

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

/// AI 双语字幕翻译客户端（兼容 OpenAI / Ollama / DeepSeek / 本地 HY-MT OpenAI 协议服务）。
class AiBilingualSubtitleTranslator {
  const AiBilingualSubtitleTranslator({
    required this.endpoint,
    required this.model,
    this.apiKey,
    this.targetLanguage = '简体中文',
  });

  final String endpoint;
  final String model;
  final String? apiKey;
  final String targetLanguage;

  /// 将本地 `.srt`/`.vtt` 文件批量翻译为双语对照 `.srt` 并缓存至本地返回新文件路径。
  Future<String> translateFileToBilingualSrt(
    String sourcePath, {
    void Function(int done, int total)? onProgress,
  }) async {
    final raw = await File(sourcePath).readAsString();
    final cues = parseSrtOrVtt(raw);
    if (cues.isEmpty) {
      throw const FormatException('No valid SRT/VTT subtitle cues found.');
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
    final dir = await getTemporaryDirectory();
    final cacheDir = Directory(
      '${dir.path}${Platform.pathSeparator}fira_bilingual_subs',
    );
    if (!cacheDir.existsSync()) {
      await cacheDir.create(recursive: true);
    }
    final hash = sourcePath.hashCode.abs().toRadixString(16);
    final outFile = File(
      '${cacheDir.path}${Platform.pathSeparator}bilingual_$hash.srt',
    );
    await outFile.writeAsString(outContent, flush: true);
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

/// 弹出对话框选择本地 SRT/VTT 字幕并调用 OpenAI 兼容 / Ollama / HY-MT 翻译生成双语字幕文件。
Future<String?> promptAiBilingualSubtitleTranslate(BuildContext context) async {
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['srt', 'vtt'],
  );
  final subPath = picked.isEmpty ? null : picked.first.path;
  if (subPath == null || !context.mounted) return null;

  final endpointCtrl = TextEditingController(text: 'http://127.0.0.1:11434/v1');
  final modelCtrl = TextEditingController(text: 'qwen2.5:7b');
  final keyCtrl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(zh ? 'AI 双语字幕翻译' : 'AI Bilingual Subtitle Translate'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: endpointCtrl,
            decoration: InputDecoration(
              labelText: zh
                  ? 'OpenAI 兼容 / Ollama 接口地址'
                  : 'OpenAI / Ollama Endpoint',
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
              labelText: zh ? 'API Key（本地 Ollama 可留空）' : 'API Key (optional)',
            ),
          ),
        ],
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
  );
  final endpoint = endpointCtrl.text.trim();
  final model = modelCtrl.text.trim();
  final apiKey = keyCtrl.text.trim();
  endpointCtrl.dispose();
  modelCtrl.dispose();
  keyCtrl.dispose();

  if (ok != true || !context.mounted) return null;
  final translator = AiBilingualSubtitleTranslator(
    endpoint: endpoint,
    model: model,
    apiKey: apiKey,
  );
  return translator.translateFileToBilingualSrt(subPath);
}
