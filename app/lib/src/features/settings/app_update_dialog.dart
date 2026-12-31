// 应用内更新对话框：
// - Desktop (Windows / Linux AppImage & 便携包 / macOS .app)：一键「立即更新并重启」，
//   流式下载 + 实时速率进度条 + SHA-256 校验 + 解压暂存 + 后台替换并重启；只读安装目录自动降级为 GitHub 下载。
// - Android：一键下载 APK + SHA-256 校验 + FileProvider 系统安装器。
// - iOS / 其它：跳转 GitHub Releases 下载页。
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
import 'desktop_self_updater.dart';
import 'release_notes_markdown.dart';

typedef UpdateAssetDownloader =
    Future<DownloadedUpdateFile> Function({
      required String url,
      required String destPath,
      String? expectedSha256,
      void Function(int receivedBytes, int? totalBytes)? onProgress,
    });

typedef DesktopSelfUpdateStager =
    Future<StagedDesktopUpdate> Function(
      AppUpdateInfo info, {
      required SelfUpdateCapability capability,
      void Function(DesktopUpdateProgress progress)? onProgress,
      UpdateCancelToken? cancelToken,
    });

typedef DesktopSelfUpdateApplier =
    Future<void> Function(
      StagedDesktopUpdate staged, {
      Future<void> Function()? onBeforeExit,
    });

/// 弹出应用更新对话框。
Future<void> showAppUpdateDialog(
  BuildContext context, {
  required AppUpdateInfo info,
  bool allowSkipVersion = true,
  bool? isAndroidOverride,
  String? operatingSystemOverride,
  SelfUpdateCapability? desktopCapabilityOverride,
  UpdatePreferencesStore? prefsStore,
  AndroidApkInstaller? installer,
  UpdateAssetDownloader? downloader,
  DesktopSelfUpdateStager? desktopStager,
  DesktopSelfUpdateApplier? desktopApplier,
  Future<void> Function()? onBeforeExit,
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
      operatingSystemOverride: operatingSystemOverride,
      desktopCapabilityOverride: desktopCapabilityOverride,
      prefsStore: prefsStore,
      installer: installer,
      downloader: downloader,
      desktopStager: desktopStager,
      desktopApplier: desktopApplier,
      onBeforeExit: onBeforeExit,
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
  extracting,
  installing,
  restarting,
  permissionRequired,
  error,
}

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.info,
    this.allowSkipVersion = true,
    this.isAndroidOverride,
    this.operatingSystemOverride,
    this.desktopCapabilityOverride,
    this.prefsStore,
    this.installer,
    this.downloader,
    this.desktopStager,
    this.desktopApplier,
    this.onBeforeExit,
    this.textFetcher,
    this.openUrl,
    this.resolveDestPath,
  });

  final AppUpdateInfo info;
  final bool allowSkipVersion;
  final bool? isAndroidOverride;
  final String? operatingSystemOverride;
  final SelfUpdateCapability? desktopCapabilityOverride;
  final UpdatePreferencesStore? prefsStore;
  final AndroidApkInstaller? installer;
  final UpdateAssetDownloader? downloader;
  final DesktopSelfUpdateStager? desktopStager;
  final DesktopSelfUpdateApplier? desktopApplier;
  final Future<void> Function()? onBeforeExit;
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
  double _bytesPerSecond = 0;
  String? _statusMessage;
  String? _errorMessage;
  SelfUpdateCapability? _desktopCapability;
  UpdateCancelToken? _cancelToken;

  bool get _isAndroid =>
      widget.isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  String get _effectiveOs {
    if (widget.operatingSystemOverride != null) {
      return widget.operatingSystemOverride!;
    }
    if (widget.isAndroidOverride == true) return 'android';
    return kIsWeb ? 'web' : Platform.operatingSystem;
  }

  bool get _isDesktop =>
      !_isAndroid &&
      (_effectiveOs == 'windows' ||
          _effectiveOs == 'macos' ||
          _effectiveOs == 'linux');

  UpdateAssetDescriptor? get _desktopAsset {
    final cap = _desktopCapability;
    if (cap == null || !cap.supported || cap.mode == null) return null;
    return selectDesktopUpdateAsset(widget.info, cap.mode!);
  }

  bool get _canDesktopSelfUpdate =>
      _isDesktop &&
      _desktopCapability?.supported == true &&
      _desktopAsset != null;

  bool get _canInAppAndroidApk =>
      _isAndroid &&
      widget.info.apkDownloadUrl != null &&
      widget.info.apkDownloadUrl!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_isDesktop) {
      _desktopCapability =
          widget.desktopCapabilityOverride ??
          checkDesktopSelfUpdateCapability(
            operatingSystemOverride: widget.operatingSystemOverride,
          );
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  String _formatMb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  String _formatSpeed(double bytesPerSecond) {
    final mb = bytesPerSecond / (1024 * 1024);
    if (mb >= 1) return '${mb.toStringAsFixed(1)} MB/s';
    final kb = bytesPerSecond / 1024;
    return '${kb.toStringAsFixed(0)} KB/s';
  }

  String? _desktopFallbackReason(AppLocalizations l10n) {
    if (!_isDesktop || _canDesktopSelfUpdate) return null;
    final cap = _desktopCapability;
    if (cap == null) return null;
    if (!cap.supported) {
      return switch (cap.unsupportedReason) {
        SelfUpdateUnsupportedReason.macosReadOnlyVolume =>
          l10n.updaterMacOsVolumeFallbackHint,
        SelfUpdateUnsupportedReason.installDirNotWritable ||
        SelfUpdateUnsupportedReason.macosNotAppBundle =>
          l10n.updaterReadOnlyFallbackHint,
        _ => null,
      };
    }
    if (_desktopAsset == null) {
      return l10n.updaterAssetMissingFallbackHint;
    }
    return null;
  }

  Future<String> _defaultDestPath(String filename) async {
    final cache = await getTemporaryDirectory();
    final safeName = filename.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return '${cache.path}${Platform.pathSeparator}updates${Platform.pathSeparator}$safeName';
  }

  Future<void> _downloadAndRestartDesktop() async {
    final l10n = AppLocalizations.of(context);
    final cap = _desktopCapability;
    final asset = _desktopAsset;
    if (cap == null || !cap.supported || asset == null) return;

    final token = UpdateCancelToken();
    _cancelToken = token;

    setState(() {
      _phase = _UpdateDialogPhase.downloading;
      _receivedBytes = 0;
      _totalBytes = asset.sizeBytes;
      _bytesPerSecond = 0;
      _statusMessage = l10n.updaterDownloading;
      _errorMessage = null;
    });

    try {
      final stager =
          widget.desktopStager ??
          (
            info, {
            required capability,
            onProgress,
            cancelToken,
          }) => downloadAndStageDesktopUpdate(
            info,
            capability: capability,
            onProgress: onProgress,
            cancelToken: cancelToken,
            operatingSystemOverride: widget.operatingSystemOverride,
            textFetcher: widget.textFetcher,
          );

      final staged = await stager(
        widget.info,
        capability: cap,
        cancelToken: token,
        onProgress: (progress) {
          if (!mounted || token.isCancelled) return;
          setState(() {
            _receivedBytes = progress.receivedBytes;
            _totalBytes = progress.totalBytes > 0
                ? progress.totalBytes
                : asset.sizeBytes;
            _bytesPerSecond = progress.bytesPerSecond;
            switch (progress.step) {
              case DesktopUpdateStep.downloading:
                _phase = _UpdateDialogPhase.downloading;
                _statusMessage = l10n.updaterDownloading;
              case DesktopUpdateStep.verifying:
                _phase = _UpdateDialogPhase.verifying;
                _statusMessage = l10n.updaterVerifyingSha256;
              case DesktopUpdateStep.extracting:
                _phase = _UpdateDialogPhase.extracting;
                _statusMessage = l10n.updaterExtracting;
            }
          });
        },
      );

      if (!mounted || token.isCancelled) return;
      _cancelToken = null;
      setState(() {
        _phase = _UpdateDialogPhase.restarting;
        if (_totalBytes != null && _totalBytes! > 0) {
          _receivedBytes = _totalBytes!;
        }
        _statusMessage = l10n.updaterRestarting;
      });

      final applier =
          widget.desktopApplier ??
          (s, {onBeforeExit}) => applyStagedDesktopUpdateAndRelaunch(
            s,
            onBeforeExit: onBeforeExit,
          );
      await applier(staged, onBeforeExit: widget.onBeforeExit);
    } on UpdateCancelledException {
      if (!mounted) return;
      _cancelToken = null;
      setState(() {
        _phase = _UpdateDialogPhase.idle;
        _receivedBytes = 0;
        _bytesPerSecond = 0;
        _statusMessage = null;
        _errorMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      _cancelToken = null;
      setState(() {
        _phase = _UpdateDialogPhase.error;
        _errorMessage = '$e';
      });
    }
  }

  void _cancelDesktopDownload() {
    _cancelToken?.cancel();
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
      _bytesPerSecond = 0;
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

  Future<void> _openGithubDownload({bool openReleasePage = false}) async {
    final opener = widget.openUrl ?? openExternalUrl;
    final targetUrl = openReleasePage
        ? widget.info.releaseUrl
        : widget.info.preferredFallbackDownloadUrlForPlatform(_effectiveOs);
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
        _phase == _UpdateDialogPhase.extracting ||
        _phase == _UpdateDialogPhase.installing ||
        _phase == _UpdateDialogPhase.restarting;
    final progressFraction = (_totalBytes != null && _totalBytes! > 0)
        ? (_receivedBytes / _totalBytes!).clamp(0.0, 1.0)
        : null;
    final badgeSizeBytes = _canInAppAndroidApk
        ? info.apkSizeBytes
        : (_canDesktopSelfUpdate ? _desktopAsset?.sizeBytes : null);
    final fallbackHint = _desktopFallbackReason(l10n);

    return PopScope(
      canPop: !isBusy,
      child: AlertDialog(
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
                      if (badgeSizeBytes != null)
                        TechBadge(
                          label: _formatMb(badgeSizeBytes),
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
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 360),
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
                    child: info.notes.trim().isEmpty
                        ? Text(
                            l10n.updaterNoNotes,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              height: 1.5,
                            ),
                          )
                        : SelectionArea(
                            child: ReleaseNotesMarkdown(
                              data: info.notes,
                              onOpenLink: (url) async {
                                final opener =
                                    widget.openUrl ?? openExternalUrl;
                                await opener(url);
                              },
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
                    if (_phase == _UpdateDialogPhase.downloading &&
                        _totalBytes != null &&
                        _totalBytes! > 0)
                      Text(
                        _bytesPerSecond > 0
                            ? '${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes!)} · ${_formatSpeed(_bytesPerSecond)}'
                            : '${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes!)}',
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
              ] else if (fallbackHint != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  fallbackHint,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: _buildActions(l10n, isBusy: isBusy),
      ),
    );
  }

  List<Widget> _buildActions(AppLocalizations l10n, {required bool isBusy}) {
    if (isBusy) {
      if (_isDesktop &&
          _phase == _UpdateDialogPhase.downloading &&
          _cancelToken != null) {
        return [
          TextButton(
            onPressed: _cancelDesktopDownload,
            child: Text(l10n.updaterCancel),
          ),
        ];
      }
      return const [];
    }

    if (_phase == _UpdateDialogPhase.error && _canDesktopSelfUpdate) {
      return [
        TextButton(
          onPressed: () => _openGithubDownload(),
          child: Text(l10n.updaterDownloadGithub),
        ),
        FilledButton.icon(
          onPressed: _downloadAndRestartDesktop,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.updaterRetry),
        ),
      ];
    }

    return [
      if (widget.allowSkipVersion)
        TextButton(
          onPressed: _skipThisVersion,
          child: Text(l10n.updaterSkipVersion),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(l10n.updaterRemindLater),
      ),
      if (_canInAppAndroidApk)
        FilledButton.icon(
          onPressed: _downloadAndInstallApk,
          icon: const Icon(Icons.install_mobile_rounded, size: 18),
          label: Text(l10n.updaterDownloadInstallApk),
        )
      else if (_canDesktopSelfUpdate) ...[
        if (!widget.allowSkipVersion)
          TextButton(
            onPressed: () => _openGithubDownload(openReleasePage: true),
            child: Text(l10n.updaterViewReleasePage),
          ),
        FilledButton.icon(
          onPressed: _downloadAndRestartDesktop,
          icon: const Icon(Icons.system_update_alt_rounded, size: 18),
          label: Text(l10n.updaterDownloadAndRestart),
        ),
      ] else
        FilledButton.icon(
          onPressed: () => _openGithubDownload(),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: Text(l10n.updaterDownloadGithub),
        ),
    ];
  }
}
