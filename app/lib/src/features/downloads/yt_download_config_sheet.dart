// Adaptive configuration & environment diagnostics sheet for the optional
// built-in `yt-download` (`yt-dlp`) plugin (`dev.fira.plugin.official-yt-download`).

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_yt_download_rpc_ext.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'downloads_l10n.dart';

/// Opens the `yt-download` (`yt-dlp`) environment check & settings sheet.
Future<void> showYtDownloadConfigSheet(BuildContext context) {
  final l = DownloadsL10n.of(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: l.ytConfigSheetTitle,
    maxDialogWidth: 600,
    builder: (_) => const YtDownloadConfigSheetBody(),
  );
}

class YtDownloadConfigSheetBody extends ConsumerStatefulWidget {
  const YtDownloadConfigSheetBody({super.key});

  @override
  ConsumerState<YtDownloadConfigSheetBody> createState() =>
      _YtDownloadConfigSheetBodyState();
}

class _YtDownloadConfigSheetBodyState
    extends ConsumerState<YtDownloadConfigSheetBody> {
  static const List<String> _formatOptions = <String>[
    'best_mp4',
    'best_1080p',
    'best_720p',
    'audio_m4a',
    'audio_mp3',
  ];

  static const List<String> _browserOptions = <String>[
    '',
    'chrome',
    'edge',
    'firefox',
    'safari',
    'brave',
    'chromium',
  ];

  final TextEditingController _binaryPathCtrl = TextEditingController();
  final TextEditingController _ffmpegPathCtrl = TextEditingController();
  final TextEditingController _subLangsCtrl = TextEditingController(
    text: 'zh-Hans,zh-Hant,en,ja',
  );
  final TextEditingController _outputDirCtrl = TextEditingController();

  bool _hydrated = false;
  bool _saving = false;
  bool _installing = false;
  String _defaultFormat = 'best_mp4';
  bool _embedSubtitles = true;
  String _cookiesBrowser = '';
  String? _statusMsg;
  bool _statusIsError = false;

  @override
  void dispose() {
    _binaryPathCtrl.dispose();
    _ffmpegPathCtrl.dispose();
    _subLangsCtrl.dispose();
    _outputDirCtrl.dispose();
    super.dispose();
  }

  void _hydrateFrom(FiraYtDlpStatus status) {
    if (_hydrated) return;
    _hydrated = true;
    final cfg = status.config;
    _binaryPathCtrl.text = cfg.binaryPath ?? '';
    _ffmpegPathCtrl.text = cfg.ffmpegPath ?? '';
    _subLangsCtrl.text = cfg.subtitleLangs;
    _outputDirCtrl.text = cfg.outputDir ?? '';
    _defaultFormat = _formatOptions.contains(cfg.defaultFormat)
        ? cfg.defaultFormat
        : 'best_mp4';
    _embedSubtitles = cfg.embedSubtitles;
    final b = (cfg.cookiesFromBrowser ?? '').toLowerCase();
    _cookiesBrowser = _browserOptions.contains(b) ? b : '';
  }

  Future<void> _pickFile(TextEditingController ctrl) async {
    try {
      final picked = await FilePicker.pickFiles();
      if (picked.isNotEmpty && picked.first.path != null && mounted) {
        ctrl.text = picked.first.path!;
      }
    } catch (_) {}
  }

  Future<void> _pickOutputDir() async {
    try {
      // ignore: deprecated_member_use
      final dir = await FilePicker.getDirectoryPath();
      if (dir != null && dir.trim().isNotEmpty && mounted) {
        _outputDirCtrl.text = dir.trim();
      }
    } catch (_) {}
  }

  Future<void> _installOrUpdateBinary() async {
    if (_installing || _saving) return;
    setState(() {
      _installing = true;
      _statusMsg = null;
      _statusIsError = false;
    });
    try {
      final next = await ref.read(firaCoreProvider).ytDownloadInstallBinary();
      if (!mounted) return;
      ref.invalidate(ytDownloadStatusProvider);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      setState(() {
        _statusIsError = !next.binaryFound;
        _statusMsg = next.binaryFound
            ? '${next.binaryPath ?? 'yt-dlp'} (${next.binaryVersion ?? 'OK'})'
            : 'yt-dlp binary not found';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMsg = '$e';
      });
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  Future<void> _saveConfig() async {
    if (_saving || _installing) return;
    final l = DownloadsL10n.of(context);
    setState(() {
      _saving = true;
      _statusMsg = null;
      _statusIsError = false;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .ytDownloadUpdateConfig(
            binaryPath: _binaryPathCtrl.text.trim(),
            ffmpegPath: _ffmpegPathCtrl.text.trim(),
            defaultFormat: _defaultFormat,
            embedSubtitles: _embedSubtitles,
            subtitleLangs: _subLangsCtrl.text.trim(),
            cookiesFromBrowser: _cookiesBrowser,
            outputDir: _outputDirCtrl.text.trim(),
          );
      if (!mounted) return;
      ref.invalidate(ytDownloadStatusProvider);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      setState(() {
        _statusIsError = false;
        _statusMsg = l.ytConfigSavedSnack;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusIsError = true;
        _statusMsg = '$e';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = DownloadsL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final statusAsync = ref.watch(ytDownloadStatusProvider);

    return statusAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(FiraSpacing.xl),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Padding(
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Text('$e', style: TextStyle(color: colors.danger)),
      ),
      data: (status) {
        _hydrateFrom(status);
        final restricted =
            status.isAppStoreRestricted || status.isMobileRestricted;

        return SingleChildScrollView(
          key: const Key('yt_download_config_sheet_body'),
          padding: const EdgeInsets.only(bottom: FiraSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FiraSurfaceCard(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FiraMetaTag(
                          label: status.binaryFound
                              ? 'yt-dlp ${status.binaryVersion ?? 'OK'}'
                              : 'yt-dlp missing',
                          tone: status.binaryFound
                              ? FiraMetaTagTone.success
                              : FiraMetaTagTone.danger,
                        ),
                        if (status.isManagedBinary)
                          const FiraMetaTag(
                            label: 'Managed',
                            tone: FiraMetaTagTone.accent,
                          ),
                        FiraMetaTag(
                          label: status.ffmpegAvailable
                              ? 'ffmpeg OK'
                              : 'ffmpeg missing',
                          tone: status.ffmpegAvailable
                              ? FiraMetaTagTone.success
                              : FiraMetaTagTone.neutral,
                        ),
                        FiraMetaTag(label: status.platform),
                      ],
                    ),
                    if (status.binaryPath != null) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        status.binaryPath!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (status.effectiveOutputDir.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        status.effectiveOutputDir,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (!restricted) ...[
                      const SizedBox(height: FiraSpacing.sm),
                      FilledButton.tonalIcon(
                        key: const Key('yt_config_install_btn'),
                        onPressed: (_installing || _saving)
                            ? null
                            : _installOrUpdateBinary,
                        icon: _installing
                            ? const SizedBox.square(
                                dimension: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download_rounded, size: 17),
                        label: Text(
                          _installing
                              ? l.ytInstallingBinary
                              : (status.isManagedBinary
                                    ? l.ytUpdateBinaryBtn
                                    : l.ytInstallBinaryBtn),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (status.isAppStoreRestricted) ...[
                const SizedBox(height: FiraSpacing.md),
                FiraSurfaceCard(
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  child: Text(
                    l.ytAppStoreRestrictedTitle,
                    style: textTheme.bodyMedium,
                  ),
                ),
              ] else if (status.isMobileRestricted) ...[
                const SizedBox(height: FiraSpacing.md),
                FiraSurfaceCard(
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l.ytMobileFallbackTitle,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        l.ytMobileFallbackDesc,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                const SizedBox(height: FiraSpacing.md),
                _PathPickerField(
                  fieldKey: const Key('yt_config_binary_path_field'),
                  controller: _binaryPathCtrl,
                  label: l.ytConfigBinaryPathLabel,
                  browseTooltip: l.ytSelectFileTooltip,
                  onBrowse: () => unawaited(_pickFile(_binaryPathCtrl)),
                ),
                const SizedBox(height: FiraSpacing.sm),
                _PathPickerField(
                  fieldKey: const Key('yt_config_ffmpeg_path_field'),
                  controller: _ffmpegPathCtrl,
                  label: l.ytConfigFfmpegPathLabel,
                  browseTooltip: l.ytSelectFileTooltip,
                  onBrowse: () => unawaited(_pickFile(_ffmpegPathCtrl)),
                ),
                const SizedBox(height: FiraSpacing.sm),
                DropdownButtonFormField<String>(
                  key: const Key('yt_config_default_format_dropdown'),
                  initialValue: _defaultFormat,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: l.ytConfigDefaultFormatLabel,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final opt in _formatOptions)
                      DropdownMenuItem(value: opt, child: Text(opt)),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) {
                          if (v != null) setState(() => _defaultFormat = v);
                        },
                ),
                const SizedBox(height: FiraSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l.ytEmbedSubtitles,
                        style: textTheme.bodyMedium,
                      ),
                    ),
                    Switch(
                      key: const Key('yt_config_embed_subs_switch'),
                      value: _embedSubtitles,
                      onChanged: _saving
                          ? null
                          : (v) => setState(() => _embedSubtitles = v),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs),
                TextField(
                  key: const Key('yt_config_sub_langs_field'),
                  controller: _subLangsCtrl,
                  decoration: InputDecoration(
                    labelText: l.ytConfigSubLangsLabel,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                DropdownButtonFormField<String>(
                  key: const Key('yt_config_cookies_browser_dropdown'),
                  initialValue: _cookiesBrowser,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: l.ytConfigCookiesBrowserLabel,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final b in _browserOptions)
                      DropdownMenuItem(
                        value: b,
                        child: Text(b.isEmpty ? '—' : b),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) {
                          if (v != null) setState(() => _cookiesBrowser = v);
                        },
                ),
                const SizedBox(height: FiraSpacing.sm),
                _PathPickerField(
                  fieldKey: const Key('yt_config_output_dir_field'),
                  controller: _outputDirCtrl,
                  label: l.ytConfigOutputDirLabel,
                  browseTooltip: l.ytSelectFolderTooltip,
                  icon: Icons.folder_open_rounded,
                  onBrowse: () => unawaited(_pickOutputDir()),
                ),
                if (_statusMsg != null) ...[
                  const SizedBox(height: FiraSpacing.sm),
                  Text(
                    _statusMsg!,
                    key: const Key('yt_config_status_msg'),
                    style: textTheme.bodySmall?.copyWith(
                      color: _statusIsError
                          ? colors.danger
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: FiraSpacing.md),
                FilledButton(
                  key: const Key('yt_config_save_btn'),
                  onPressed: (_saving || _installing) ? null : _saveConfig,
                  child: Text(l.save),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _PathPickerField extends StatelessWidget {
  const _PathPickerField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.browseTooltip,
    required this.onBrowse,
    this.icon = Icons.insert_drive_file_outlined,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final String browseTooltip;
  final VoidCallback onBrowse;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: fieldKey,
            controller: controller,
            decoration: InputDecoration(
              labelText: label,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: FiraSpacing.xs),
        IconButton(
          tooltip: browseTooltip,
          onPressed: onBrowse,
          icon: Icon(icon),
        ),
      ],
    );
  }
}
