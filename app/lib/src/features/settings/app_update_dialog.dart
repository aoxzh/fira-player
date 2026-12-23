// 应用内更新对话框：支持 Android 一键下载 APK + SHA-256 校验 + 系统安装器拉起，
// 以及桌面端跳转 GitHub Release 下载，支持「跳过此版本」与「稍后提醒」。
// 严格遵循架构约束：全部颜色、间距与圆角来自 tokens.dart（零硬编码十六进制色值）。

import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'app_updater.dart';

typedef UpdateAssetDownloader =
    Future<DownloadedUpdateFile> Function({
      required String url,
      required String destPath,
      String? expectedSha256,
      void Function(int receivedBytes, int? totalBytes)? onProgress,
    });

/// 弹出应用更新对话框。
Future<void> showAppUpdateDialog(
  BuildContext context, {
  required AppUpdateInfo info,
  bool allowSkipVersion = true,
  bool? isAndroidOverride,
  UpdatePreferencesStore? prefsStore,
  AndroidApkInstaller? installer,
  UpdateAssetDownloader? downloader,
  Future<String?> Function(String url)? textFetcher,
  Future<bool> Function(String url)? openUrl,
  Future<String> Function(String filename)? resolveDestPath,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => AppUpdateDialog(
      info: info,
      allowSkipVersion: allowSkipVersion,
      isAndroidOverride: isAndroidOverride,
      prefsStore: prefsStore,
      installer: installer,
      downloader: downloader,
      textFetcher: textFetcher,
      openUrl: openUrl,
      resolveDestPath: resolveDestPath,
    ),
  );
}

enum _UpdateDialogPhase {
  idle,
  downloading,
  verifying,
  installing,
  permissionRequired,
  error,
}

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.info,
    this.allowSkipVersion = true,
    this.isAndroidOverride,
    this.prefsStore,
    this.installer,
    this.downloader,
    this.textFetcher,
    this.openUrl,
    this.resolveDestPath,
  });

  final AppUpdateInfo info;
  final bool allowSkipVersion;
  final bool? isAndroidOverride;
  final UpdatePreferencesStore? prefsStore;
  final AndroidApkInstaller? installer;
  final UpdateAssetDownloader? downloader;
  final Future<String?> Function(String url)? textFetcher;
  final Future<bool> Function(String url)? openUrl;
  final Future<String> Function(String filename)? resolveDestPath;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  _UpdateDialogPhase _phase = _UpdateDialogPhase.idle;
  int _receivedBytes = 0;
  int? _totalBytes;
  String? _statusMessage;
  String? _errorMessage;

  bool get _isAndroid =>
      widget.isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  bool get _canInAppAndroidApk =>
      _isAndroid &&
      widget.info.apkDownloadUrl != null &&
      widget.info.apkDownloadUrl!.isNotEmpty;

  String _formatMb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<String> _defaultDestPath(String filename) async {
    final cache = await getTemporaryDirectory();
    final safeName = filename.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return '${cache.path}${Platform.pathSeparator}updates${Platform.pathSeparator}$safeName';
  }

  Future<void> _downloadAndInstallApk() async {
    final l10n = AppLocalizations.of(context);
    final apkUrl = widget.info.apkDownloadUrl;
    if (apkUrl == null || apkUrl.isEmpty) return;

    final installer = widget.installer ?? const AndroidApkInstaller();
    final canInstall = await installer.canRequestPackageInstalls();
    if (!mounted) return;
    if (!canInstall) {
      setState(() {
        _phase = _UpdateDialogPhase.permissionRequired;
        _statusMessage = l10n.updaterInstallPermissionPrompt;
        _errorMessage = null;
      });
      await installer.openInstallPermissionSettings();
      return;
    }

    setState(() {
      _phase = _UpdateDialogPhase.downloading;
      _receivedBytes = 0;
      _totalBytes = widget.info.apkSizeBytes;
      _statusMessage = l10n.updaterDownloading;
      _errorMessage = null;
    });

    try {
      String? expectedSha;
      final assetName =
          widget.info.apkAssetName ?? 'fira-player-${widget.info.version}.apk';
      if (widget.info.sha256SumsUrl != null) {
        final fetcher = widget.textFetcher ?? fetchTextAsset;
        final sums = await fetcher(widget.info.sha256SumsUrl!);
        if (sums != null) {
          expectedSha = lookupSha256ForAsset(sums, assetName);
        }
      }

      final destPath = await (widget.resolveDestPath ?? _defaultDestPath)(
        assetName,
      );
      final dl = widget.downloader ?? downloadAndVerifyUpdateAsset;
      final downloaded = await dl(
        url: apkUrl,
        destPath: destPath,
        expectedSha256: expectedSha,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total ?? widget.info.apkSizeBytes;
            if (total != null && received >= total) {
              _phase = _UpdateDialogPhase.verifying;
              _statusMessage = l10n.updaterVerifyingSha256;
            }
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.installing;
        _statusMessage = l10n.updaterLaunchingInstaller;
      });

      final launched = await installer.installApk(downloaded.filePath);
      if (!mounted) return;
      if (!launched) {
        setState(() {
          _phase = _UpdateDialogPhase.error;
          _errorMessage = l10n.updaterDownloadGithub;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage = '$e';
      });
    }
  }

  Future<void> _openGithubDownload() async {
    final opener = widget.openUrl ?? openExternalUrl;
    final targetUrl = widget.info.preferredDownloadUrlForPlatform();
    await opener(targetUrl);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _skipThisVersion() async {
    final store = widget.prefsStore ?? const UpdatePreferencesStore();
    await store.setSkippedVersion(widget.info.version);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final info = widget.info;
    final isBusy =
        _phase == _UpdateDialogPhase.downloading ||
        _phase == _UpdateDialogPhase.verifying ||
        _phase == _UpdateDialogPhase.installing;
    final progressFraction =
        (_totalBytes != null && _totalBytes! > 0)
        ? (_receivedBytes / _totalBytes!).clamp(0.0, 1.0)
        : null;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.system_update_alt_rounded, color: colors.flameGold),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${l10n.updaterAvailable} ${info.version}',
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    TechBadge(
                      label: info.isPrerelease
                          ? l10n.updaterPrerelease
                          : l10n.updaterStable,
                      tone: info.isPrerelease
                          ? TechBadgeTone.gold
                          : TechBadgeTone.cyan,
                    ),
                    if (_canInAppAndroidApk && info.apkSizeBytes != null)
                      TechBadge(
                        label: _formatMb(info.apkSizeBytes!),
                        tone: TechBadgeTone.neutral,
                      ),
                    if (info.sha256SumsUrl != null)
                      const TechBadge(
                        label: 'SHA-256',
                        tone: TechBadgeTone.flame,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: Container(
                padding: const EdgeInsets.all(FiraSpacing.md),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: BorderRadius.circular(FiraRadius.md),
                  border: Border.all(color: colors.outline),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    info.notes.isEmpty ? l10n.updaterNoNotes : info.notes,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
            if (isBusy) ...[
              const SizedBox(height: FiraSpacing.md),
              LinearProgressIndicator(value: progressFraction),
              const SizedBox(height: FiraSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _statusMessage ?? l10n.updaterDownloading,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.cinemaCyan,
                      ),
                    ),
                  ),
                  if (_totalBytes != null && _totalBytes! > 0)
                    Text(
                      '${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes!)}',
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ] else if (_phase == _UpdateDialogPhase.permissionRequired &&
                _statusMessage != null) ...[
              const SizedBox(height: FiraSpacing.md),
              Text(
                _statusMessage!,
                style: textTheme.bodySmall?.copyWith(color: colors.flameGold),
              ),
            ] else if (_phase == _UpdateDialogPhase.error &&
                _errorMessage != null) ...[
              const SizedBox(height: FiraSpacing.md),
              Text(
                _errorMessage!,
                style: textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!isBusy && widget.allowSkipVersion)
          TextButton(
            onPressed: _skipThisVersion,
            child: Text(l10n.updaterSkipVersion),
          ),
        if (!isBusy)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.updaterRemindLater),
          ),
        if (_canInAppAndroidApk)
          FilledButton.icon(
            onPressed: isBusy ? null : _downloadAndInstallApk,
            icon: const Icon(Icons.install_mobile_rounded, size: 18),
            label: Text(l10n.updaterDownloadInstallApk),
          )
        else
          FilledButton.icon(
            onPressed: isBusy ? null : _openGithubDownload,
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text(l10n.updaterDownloadGithub),
          ),
      ],
    );
  }
}
