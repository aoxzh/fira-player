// Adaptive "Report a Problem" sheet powered by pure helpers in `report_problem.dart`.
//
// Collects non-sensitive environment details, redacts pasted excerpts/logs,
// builds a zero-dependency pure-Dart PKZIP diagnostic bundle, and opens a
// prefilled GitHub issue URL (`https://github.com/aoxzh/fira-player/issues/new`).

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../platform/external_url.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'report_problem.dart';

/// Opens the adaptive "Report a Problem" sheet.
Future<void> showReportProblemSheet(
  BuildContext context, {
  String? playbackSummary,
  String? pluginSummary,
  String? diagnosticsExcerpt,
  int? proxyPort,
  Future<bool> Function(String url)? openUrl,
}) {
  final locale = Localizations.maybeLocaleOf(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: FiraLocaleText.resolve(
      locale,
      en: 'Report a Problem',
      zhHans: '报告问题与诊断包',
      zhHant: '回報問題與診斷包',
      ja: '問題を報告・診断パッケージ',
    ),
    subtitle: FiraLocaleText.resolve(
      locale,
      en: 'Export a redacted ZIP bundle or open a prefilled GitHub issue. Nothing is uploaded automatically.',
      zhHans: '导出已脱敏的 ZIP 诊断包或打开预填信息的 GitHub Issue。不会自动上传任何数据。',
      zhHant: '匯出已去識別化的 ZIP 診斷包或開啟預填資訊的 GitHub Issue。不會自動上傳任何資料。',
      ja: '匿名化された ZIP 診断パックを書き出すか、入力済み GitHub Issue を開きます。自動送信はありません。',
    ),
    maxDialogWidth: 640,
    preferSideSheetOnWide: false,
    builder: (_) => ReportProblemSheetBody(
      playbackSummary: playbackSummary,
      pluginSummary: pluginSummary,
      diagnosticsExcerpt: diagnosticsExcerpt,
      proxyPort: proxyPort,
      openUrl: openUrl,
    ),
  );
}

/// Interactive body widget for [showReportProblemSheet].
class ReportProblemSheetBody extends ConsumerStatefulWidget {
  const ReportProblemSheetBody({
    super.key,
    this.playbackSummary,
    this.pluginSummary,
    this.diagnosticsExcerpt,
    this.proxyPort,
    this.openUrl,
  });

  final String? playbackSummary;
  final String? pluginSummary;
  final String? diagnosticsExcerpt;
  final int? proxyPort;
  final Future<bool> Function(String url)? openUrl;

  @override
  ConsumerState<ReportProblemSheetBody> createState() =>
      _ReportProblemSheetBodyState();
}

class _ReportProblemSheetBodyState
    extends ConsumerState<ReportProblemSheetBody> {
  final TextEditingController _descCtrl = TextEditingController();
  bool _busy = false;
  bool _hydratingEnv = false;
  DiagnosticsEnvironment? _env;
  RedactionContext _redactionContext = const RedactionContext();
  String? _statusMessage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_env == null && !_hydratingEnv) {
      _hydratingEnv = true;
      unawaited(_hydrateEnvironment());
    }
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _hydrateEnvironment() async {
    final locale = Localizations.maybeLocaleOf(context);
    final lang = locale?.toLanguageTag() ?? 'en';
    int? proxyPort = widget.proxyPort;
    var pluginSummary = widget.pluginSummary;
    final sourceKinds = <String, int>{};

    try {
      final core = ref.read(firaCoreProvider);
      proxyPort ??= core.proxyPort;
      final sources = await core.listSources();
      for (final s in sources) {
        sourceKinds.update(s.kind, (n) => n + 1, ifAbsent: () => 1);
      }
      if (pluginSummary == null || pluginSummary.isEmpty) {
        final plugins = await core.pluginList();
        final enabled = plugins.where((p) => p.enabled).toList();
        if (enabled.isNotEmpty) {
          pluginSummary =
              '${enabled.length} enabled (${enabled.take(4).map((p) => p.id).join(', ')})';
        } else {
          pluginSummary = '0 enabled';
        }
      }
    } catch (_) {}

    final env = collectDiagnosticsEnvironment(
      appLanguage: lang,
      playbackSummary: widget.playbackSummary,
      pluginSummary: pluginSummary,
      sourceKinds: sourceKinds,
      proxyPort: proxyPort,
    );
    final redactionCtx = RedactionContext.current();
    if (mounted) {
      setState(() {
        _env = env;
        _redactionContext = redactionCtx;
        _hydratingEnv = false;
      });
    } else {
      _hydratingEnv = false;
    }
  }

  Future<List<String>> _loadLogTailLines() async {
    if (widget.diagnosticsExcerpt != null &&
        widget.diagnosticsExcerpt!.trim().isNotEmpty) {
      return widget.diagnosticsExcerpt!.split('\n');
    }
    try {
      final tail = await AppDiagnosticLog.instance.readCombinedTail(
        maxChars: 24000,
      );
      if (tail.trim().isEmpty) return const [];
      return tail.split('\n');
    } catch (_) {
      return const [];
    }
  }

  Future<void> _copyEnvironment() async {
    final env = _env;
    if (env == null) return;
    final locale = Localizations.maybeLocaleOf(context);
    await Clipboard.setData(
      ClipboardData(text: env.toPlainText(_redactionContext)),
    );
    if (!mounted) return;
    setState(
      () => _statusMessage = FiraLocaleText.resolve(
        locale,
        en: 'Environment summary copied to clipboard.',
        zhHans: '环境摘要已复制到剪贴板。',
        zhHant: '環境摘要已複製到剪貼簿。',
        ja: '環境概要をクリップボードにコピーしました。',
      ),
    );
  }

  Future<void> _exportZipBundle() async {
    final env = _env;
    if (_busy || env == null) return;
    final locale = Localizations.maybeLocaleOf(context);
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final now = DateTime.now();
      final fileName = diagnosticsFileName(now);
      final logLines = await _loadLogTailLines();
      final redactionCtx = RedactionContext.current();
      final bytes = buildDiagnosticsZip(
        env: env,
        logLines: logLines,
        problemContext: _descCtrl.text,
        context: redactionCtx,
        now: now,
      );

      String? savedPath;
      try {
        final uri = await FilePicker.saveFile(
          dialogTitle: fileName,
          fileName: fileName,
          bytes: bytes,
        );
        if (uri != null) {
          savedPath = uri.scheme == 'file'
              ? uri.toFilePath()
              : uri.toString();
        }
      } catch (_) {
        final dir = await AppDiagnosticLog.instance.getLogDir();
        if (dir != null) {
          final file = File('${dir.path}${Platform.pathSeparator}$fileName');
          await file.writeAsBytes(bytes, flush: true);
          savedPath = file.path;
        }
      }

      if (!mounted) return;
      setState(
        () => _statusMessage = savedPath != null
            ? FiraLocaleText.resolve(
                locale,
                en: 'Saved redacted bundle: $savedPath',
                zhHans: '已导出脱敏诊断包：$savedPath',
                zhHant: '已匯出去識別化診斷包：$savedPath',
                ja: '診断パッケージを保存しました: $savedPath',
              )
            : FiraLocaleText.resolve(
                locale,
                en: 'Export cancelled.',
                zhHans: '已取消导出。',
                zhHant: '已取消匯出。',
                ja: '書き出しをキャンセルしました。',
              ),
      );
    } catch (e) {
      if (mounted) setState(() => _statusMessage = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openGithubIssue() async {
    final env = _env;
    if (_busy || env == null) return;
    final locale = Localizations.maybeLocaleOf(context);
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final redactionCtx = RedactionContext.current();
      final lines = await _loadLogTailLines();
      final tailLines = lines.length > 80
          ? lines.sublist(lines.length - 80)
          : lines;
      final excerpt = widget.diagnosticsExcerpt ?? tailLines.join('\n');
      final uri = buildFiraIssueUri(
        env,
        bundleName: diagnosticsFileName(DateTime.now()),
        problemContext: _descCtrl.text,
        diagnosticsExcerpt: excerpt,
        context: redactionCtx,
      );
      final launcher = widget.openUrl ?? openExternalUrl;
      final opened = await launcher(uri.toString());
      if (!opened) {
        await Clipboard.setData(ClipboardData(text: uri.toString()));
        if (mounted) {
          setState(
            () => _statusMessage = FiraLocaleText.resolve(
              locale,
              en: 'Prefilled GitHub issue link copied to clipboard.',
              zhHans: '预填的 GitHub Issue 链接已复制到剪贴板。',
              zhHant: '預填的 GitHub Issue 連結已複製到剪貼簿。',
              ja: '入力済み GitHub Issue リンクをコピーしました。',
            ),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final locale = Localizations.maybeLocaleOf(context);
    final textTheme = Theme.of(context).textTheme;
    final env = _env;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('report_problem_description_input'),
            controller: _descCtrl,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              labelText: FiraLocaleText.resolve(
                locale,
                en: 'What happened? (auto-redacted)',
                zhHans: '问题描述（自动脱敏）',
                zhHant: '問題描述（自動去識別化）',
                ja: '発生した問題（自動匿名化）',
              ),
              hintText: FiraLocaleText.resolve(
                locale,
                en: 'Steps to reproduce, codec/subtitle format, expected behavior…',
                zhHans: '复现步骤、编码/字幕格式、预期表现…',
                zhHant: '重現步驟、編碼/字幕格式、預期表現…',
                ja: '再現手順、コーデック/字幕形式、期待される動作…',
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          Row(
            children: [
              Text(
                FiraLocaleText.resolve(
                  locale,
                  en: 'Redacted Environment Preview',
                  zhHans: '脱敏环境摘要预览',
                  zhHant: '去識別化環境摘要預覽',
                  ja: '匿名化環境プレビュー',
                ),
                style: textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (env != null)
                IconButton(
                  key: const Key('report_problem_copy_env_btn'),
                  tooltip: FiraLocaleText.resolve(
                    locale,
                    en: 'Copy environment',
                    zhHans: '复制环境摘要',
                    zhHant: '複製環境摘要',
                    ja: '環境概要をコピー',
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: _copyEnvironment,
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(FiraSpacing.sm + 2),
            decoration: BoxDecoration(
              color: colors.surfaceVariant,
              borderRadius: BorderRadius.circular(FiraRadius.sm),
              border: Border.all(color: colors.hairlineBorder, width: 0.75),
            ),
            child: env == null
                ? const LinearProgressIndicator(minHeight: 2)
                : SelectableText(
                    env.toPlainText(_redactionContext),
                    style: textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      height: 1.45,
                    ),
                  ),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Text(
              _statusMessage!,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(
                  FiraLocaleText.resolve(
                    locale,
                    en: 'Close',
                    zhHans: '关闭',
                    zhHant: '關閉',
                    ja: '閉じる',
                  ),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('report_problem_export_zip_btn'),
                onPressed: (_busy || env == null) ? null : _exportZipBundle,
                icon: const Icon(Icons.archive_outlined, size: 17),
                label: Text(
                  FiraLocaleText.resolve(
                    locale,
                    en: 'Export ZIP Bundle',
                    zhHans: '导出 ZIP 诊断包',
                    zhHant: '匯出 ZIP 診斷包',
                    ja: 'ZIP 診断パック保存',
                  ),
                ),
              ),
              FilledButton.icon(
                key: const Key('report_problem_open_issue_btn'),
                onPressed: (_busy || env == null) ? null : _openGithubIssue,
                icon: const Icon(Icons.bug_report_outlined, size: 17),
                label: Text(
                  FiraLocaleText.resolve(
                    locale,
                    en: 'Open GitHub Issue',
                    zhHans: '打开 GitHub Issue',
                    zhHant: '開啟 GitHub Issue',
                    ja: 'GitHub Issue を開く',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
