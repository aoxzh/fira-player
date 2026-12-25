// Settings card & pre-launch BD-J setup prompt for Full Blu-ray Disc Menu
// (HDMV & BD-J) support. Displays real-time libmpv/libbluray, libbluray-j2se JAR,
// and Java 8-21 JVM status, Region Code (A/B/C), UO restriction bypass, and
// 1-click official Eclipse Temurin JRE 21 + LGPL libbluray-j2se installation.

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../player/bluray_runtime.dart';
import 'settings_card_primitives.dart';

/// User choice returned by [showBlurayBdjSetupPrompt] when opening a BD-J disc
/// before a compatible Java 8-21 JVM or `libbluray-j2se` JAR is installed.
enum BlurayBdjPromptOutcome {
  readyForMenu,
  continueAnyway,
  fallbackDirectPlay,
  cancelled,
}

/// Interactive pre-launch dialog shown when opening a BD-J Blu-ray disc whose
/// Java 8-21 JVM or `libbluray-j2se` JARs are not yet configured.
Future<BlurayBdjPromptOutcome> showBlurayBdjSetupPrompt(
  BuildContext context, {
  required BlurayRuntimeStatus status,
  required BlurayMenuSettings settings,
  required bool hasDirectFallback,
}) async {
  final res = await showDialog<BlurayBdjPromptOutcome>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _BlurayBdjSetupDialog(
      initialStatus: status,
      settings: settings,
      hasDirectFallback: hasDirectFallback,
    ),
  );
  return res ?? BlurayBdjPromptOutcome.cancelled;
}

class _BlurayBdjSetupDialog extends StatefulWidget {
  const _BlurayBdjSetupDialog({
    required this.initialStatus,
    required this.settings,
    required this.hasDirectFallback,
  });

  final BlurayRuntimeStatus initialStatus;
  final BlurayMenuSettings settings;
  final bool hasDirectFallback;

  @override
  State<_BlurayBdjSetupDialog> createState() => _BlurayBdjSetupDialogState();
}

class _BlurayBdjSetupDialogState extends State<_BlurayBdjSetupDialog> {
  late BlurayRuntimeStatus _status;
  bool _installing = false;
  double _progress = 0;
  String _stageText = '';
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _status = widget.initialStatus;
  }

  Future<void> _installNow(AppLocalizations l10n) async {
    if (_installing) return;
    final zhHint = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() {
      _installing = true;
      _progress = 0.02;
      _stageText = l10n.blurayBdjPrepSetup;
      _errorText = null;
    });
    try {
      final updated = await BlurayRuntimeManager.instance.installBdjRuntime(
        settings: widget.settings,
        isZh: zhHint,
        onProgress: (p, label) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            _stageText = label;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _status = updated;
        _installing = false;
      });
      if (updated.canPlayBdjMenu) {
        Navigator.of(context).pop(BlurayBdjPromptOutcome.readyForMenu);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _errorText = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final javaTooNew =
        _status.javaReadiness == BlurayJavaReadiness.incompatibleTooNew;
    final incompatibleVer = _status.incompatibleJava?.versionString ?? '24+';

    return AlertDialog(
      key: const Key('bluray_bdj_setup_dialog'),
      title: Row(
        children: [
          Icon(Icons.album_rounded, color: colors.cinemaCyan),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(l10n.blurayBdjDialogTitle),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              javaTooNew
                  ? l10n.blurayBdjJavaTooNewBody(incompatibleVer)
                  : l10n.blurayBdjSetupBody,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: FiraSpacing.md),
            _RuntimeStatusChipsRow(status: _status),
            if (_installing) ...[
              const SizedBox(height: FiraSpacing.md),
              LinearProgressIndicator(value: _progress.clamp(0.0, 1.0)),
              const SizedBox(height: FiraSpacing.xs),
              Text(
                _stageText,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            if (_errorText != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                _errorText!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _installing
              ? null
              : () =>
                    Navigator.of(context).pop(BlurayBdjPromptOutcome.cancelled),
          child: Text(l10n.serverCancel),
        ),
        if (widget.hasDirectFallback)
          TextButton(
            key: const Key('bluray_bdj_prompt_direct_btn'),
            onPressed: _installing
                ? null
                : () => Navigator.of(
                    context,
                  ).pop(BlurayBdjPromptOutcome.fallbackDirectPlay),
            child: Text(l10n.blurayBdjSkipMenu),
          ),
        OutlinedButton(
          key: const Key('bluray_bdj_prompt_try_anyway_btn'),
          onPressed: _installing
              ? null
              : () => Navigator.of(
                  context,
                ).pop(BlurayBdjPromptOutcome.continueAnyway),
          child: Text(l10n.blurayBdjTryAnyway),
        ),
        if (_status.supportsDesktopBdjInstall)
          FilledButton.icon(
            key: const Key('bluray_bdj_prompt_install_btn'),
            onPressed: _installing ? null : () => unawaited(_installNow(l10n)),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(l10n.blurayBdjInstallBtn),
          ),
      ],
    );
  }
}

/// Settings card for Full Blu-ray Disc Menu (HDMV & BD-J) configuration & runtime management.
class BlurayMenuSettingsCard extends ConsumerStatefulWidget {
  const BlurayMenuSettingsCard({super.key, this.statusOverride});

  /// Optional test override to inspect UI states deterministically without host IO.
  final BlurayRuntimeStatus? statusOverride;

  @override
  ConsumerState<BlurayMenuSettingsCard> createState() =>
      _BlurayMenuSettingsCardState();
}

class _BlurayMenuSettingsCardState
    extends ConsumerState<BlurayMenuSettingsCard> {
  BlurayRuntimeStatus? _status;
  bool _probing = false;
  bool _installing = false;
  double _installProgress = 0;
  String _installStage = '';
  String? _installError;

  @override
  void initState() {
    super.initState();
    _status = widget.statusOverride ?? BlurayRuntimeManager.instance.lastStatus;
    final inWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (widget.statusOverride == null && !inWidgetTest) {
      unawaited(_refreshStatus(showSpinner: false));
    }
  }

  Future<void> _refreshStatus({bool showSpinner = true}) async {
    if (_probing) return;
    if (showSpinner) {
      setState(() => _probing = true);
    } else {
      _probing = true;
    }
    try {
      final settings = ref.read(blurayMenuSettingsProvider);
      final st = await BlurayRuntimeManager.instance.syncWithSettings(settings);
      if (mounted) setState(() => _status = st);
    } catch (_) {
    } finally {
      if (mounted) {
        if (showSpinner) {
          setState(() => _probing = false);
        } else {
          _probing = false;
        }
      }
    }
  }

  Future<void> _runInstaller(AppLocalizations l10n) async {
    if (_installing) return;
    final zhHint = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() {
      _installing = true;
      _installProgress = 0.02;
      _installStage = l10n.blurayPrepInstall;
      _installError = null;
    });
    try {
      final settings = ref.read(blurayMenuSettingsProvider);
      final st = await BlurayRuntimeManager.instance.installBdjRuntime(
        settings: settings,
        isZh: zhHint,
        onProgress: (p, stage) {
          if (!mounted) return;
          setState(() {
            _installProgress = p;
            _installStage = stage;
          });
        },
      );
      if (mounted) {
        setState(() {
          _status = st;
          _installing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _installing = false;
          _installError = '$e';
        });
      }
    }
  }

  Future<void> _pickCustomJavaHome() async {
    // ignore: deprecated_member_use
    final dir = await FilePicker.getDirectoryPath();
    if (dir == null || dir.trim().isEmpty || !mounted) return;
    final cur = ref.read(blurayMenuSettingsProvider);
    await ref
        .read(blurayMenuSettingsProvider.notifier)
        .update(cur.copyWith(customJavaHome: dir.trim()));
    await _refreshStatus();
  }

  Future<void> _pickCustomJar() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jar'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || path.trim().isEmpty || !mounted) return;
    final cur = ref.read(blurayMenuSettingsProvider);
    await ref
        .read(blurayMenuSettingsProvider.notifier)
        .update(cur.copyWith(customLibblurayJar: path.trim()));
    await _refreshStatus();
  }

  Future<void> _pickKeyDbFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['cfg', 'txt'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || path.trim().isEmpty || !mounted) return;
    final cur = ref.read(blurayMenuSettingsProvider);
    await ref
        .read(blurayMenuSettingsProvider.notifier)
        .update(cur.copyWith(keyFilePath: path.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final settings = ref.watch(blurayMenuSettingsProvider);
    final notifier = ref.read(blurayMenuSettingsProvider.notifier);
    final status = widget.statusOverride ?? _status;

    return SettingsCardSurface(
      key: const Key('settings_bluray_menu_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.album_rounded,
            tint: colors.cinemaCyan,
            title: l10n.blurayCardTitle,
            subtitle: l10n.blurayCardSubtitle,
            trailing: IconButton(
              key: const Key('settings_bluray_refresh_btn'),
              tooltip: l10n.blurayRecheckTooltip,
              onPressed: _probing ? null : () => unawaited(_refreshStatus()),
              icon: _probing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 18),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),

            if (status != null) ...[
              _RuntimeStatusChipsRow(status: status),
              if (status.isAndroid && status.canPlayBdjMenu) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  key: const Key('settings_bluray_android_ready_notice'),
                  l10n.blurayAndroidReadyNotice,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.cinemaCyan),
                ),
              ] else if (status.isAndroid && !status.canPlayBdjMenu) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  key: const Key('settings_bluray_android_pending_notice'),
                  l10n.blurayAndroidPendingNotice,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
              if (status.javaReadiness ==
                  BlurayJavaReadiness.incompatibleTooNew) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  l10n.blurayJavaTooNewWarning(
                    status.incompatibleJava?.versionString ?? '24+',
                  ),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.flameGold),
                ),
              ],
              if (status.activeJava != null) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  key: const Key('settings_bluray_java_source_line'),
                  '${_javaSourcePrefix(status.activeJava!, l10n)} · ${status.activeJava!.versionString ?? "Java ${status.activeJava!.majorVersion ?? ""}"} · ${status.activeJava!.javaHome}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: status.hasBundledJre
                        ? colors.cinemaCyan
                        : colors.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: FiraSpacing.sm),
            ],

            SwitchListTile(
              key: const Key('settings_bluray_enable_menu_switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.blurayAlwaysBootMenuTitle),
              subtitle: Text(l10n.blurayAlwaysBootMenuSubtitle),
              value: settings.enableFullDiscMenu,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(enableFullDiscMenu: v)),
            ),

            SwitchListTile(
              key: const Key('settings_bluray_uo_bypass_switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.blurayBypassUoTitle),
              subtitle: Text(l10n.blurayBypassUoSubtitle),
              value: settings.bypassUoRestrictions,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(bypassUoRestrictions: v)),
            ),

            const SizedBox(height: FiraSpacing.xs),
            Text(
              l10n.blurayRegionCodeLabel,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final r in BlurayRegionCode.values)
                  ChoiceChip(
                    key: Key('settings_bluray_region_${r.mpvValue}'),
                    label: Text(_regionLabel(r, l10n)),
                    selected: settings.regionCode == r,
                    onSelected: (_) =>
                        notifier.update(settings.copyWith(regionCode: r)),
                  ),
              ],
            ),

            const SizedBox(height: FiraSpacing.md),
            if (_installing) ...[
              LinearProgressIndicator(value: _installProgress.clamp(0.0, 1.0)),
              const SizedBox(height: FiraSpacing.xs),
              Text(
                _installStage,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ],
            if (_installError != null) ...[
              Text(
                _installError!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ],

            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              children: [
                if ((status == null && BlurayHostOs.current() != BlurayHostOs.android) ||
                    (status != null && status.supportsDesktopBdjInstall))
                  FilledButton.tonalIcon(
                    key: const Key('settings_bluray_install_bdj_btn'),
                    onPressed: _installing
                        ? null
                        : () => unawaited(_runInstaller(l10n)),
                    icon: Icon(
                      (status?.canPlayBdjMenu ?? false)
                          ? Icons.verified_outlined
                          : Icons.download_for_offline_outlined,
                      size: 18,
                    ),
                    label: Text(
                      (status?.canPlayBdjMenu ?? false)
                          ? l10n.blurayVerifyRuntimeBtn
                          : l10n.blurayInstallRuntimeBtn,
                    ),
                  ),
                OutlinedButton.icon(
                  key: const Key('settings_bluray_pick_java_btn'),
                  onPressed: _pickCustomJavaHome,
                  icon: const Icon(Icons.coffee_rounded, size: 16),
                  label: Text(
                    settings.customJavaHome.isEmpty
                        ? l10n.blurayPickJavaEmpty
                        : l10n.blurayPickJavaSet,
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('settings_bluray_pick_jar_btn'),
                  onPressed: _pickCustomJar,
                  icon: const Icon(Icons.archive_outlined, size: 16),
                  label: Text(
                    settings.customLibblurayJar.isEmpty
                        ? l10n.blurayPickJarEmpty
                        : l10n.blurayPickJarSet,
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('settings_bluray_pick_keydb_btn'),
                  onPressed: _pickKeyDbFile,
                  icon: const Icon(Icons.key_outlined, size: 16),
                  label: Text(
                    settings.keyFilePath.isEmpty
                        ? l10n.blurayPickKeydbEmpty
                        : l10n.blurayPickKeydbSet,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
  }
}

String _regionLabel(BlurayRegionCode region, AppLocalizations l10n) =>
    switch (region) {
      BlurayRegionCode.regionA => l10n.blurayRegionA,
      BlurayRegionCode.regionB => l10n.blurayRegionB,
      BlurayRegionCode.regionC => l10n.blurayRegionC,
      BlurayRegionCode.auto => l10n.blurayRegionAuto,
    };

String _javaSourcePrefix(JavaRuntimeCandidate java, AppLocalizations l10n) {
  final major = java.majorVersion ?? 21;
  return switch (java.javaSource) {
    BlurayJavaSource.bundled => l10n.blurayJavaBundled(major),
    BlurayJavaSource.downloaded => l10n.blurayJavaDownloaded(major),
    BlurayJavaSource.custom => l10n.blurayJavaCustom(major),
    BlurayJavaSource.system => l10n.blurayJavaSystem(major),
  };
}

class _RuntimeStatusChipsRow extends StatelessWidget {
  const _RuntimeStatusChipsRow({required this.status});

  final BlurayRuntimeStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final activeJava = status.activeJava;
    final javaLabel = switch (status.javaReadiness) {
      BlurayJavaReadiness.ready when activeJava != null =>
        _javaSourcePrefix(activeJava, l10n),
      BlurayJavaReadiness.ready => 'JRE OK',
      BlurayJavaReadiness.incompatibleTooNew =>
        l10n.blurayJavaIncompatibleBadge(
          '${status.incompatibleJava?.majorVersion ?? "24+"}',
        ),
      BlurayJavaReadiness.missing =>
        status.isAndroid
            ? l10n.blurayJavaAndroidPendingBadge
            : l10n.blurayJavaMissingBadge,
      BlurayJavaReadiness.unsupportedOs => l10n.blurayJavaUnsupportedBadge,
    };

    final jarLabel = status.hasBdjJars
        ? '${status.bdjJars!.isBundled ? l10n.blurayJarBuiltInPrefix : "BD-J JAR "}${status.bdjJars!.version ?? "OK"}${status.bdjJars!.hasAwtJar ? " + AWT" : ""}'
        : l10n.blurayJarMissingBadge;

    return Wrap(
      spacing: FiraSpacing.xs,
      runSpacing: FiraSpacing.xs,
      children: [
        TechBadge(
          label: status.hasLibbluray
              ? l10n.blurayLibblurayReadyBadge
              : (status.isAndroid
                    ? l10n.blurayAndroidFallbackBadge
                    : l10n.blurayLibmpvNoLibblurayBadge),
          tone: status.hasLibbluray ? TechBadgeTone.cyan : TechBadgeTone.flame,
        ),
        TechBadge(
          label: jarLabel,
          tone: status.hasBdjJars ? TechBadgeTone.cyan : TechBadgeTone.gold,
        ),
        TechBadge(
          label: javaLabel,
          tone: status.javaReadiness == BlurayJavaReadiness.ready
              ? TechBadgeTone.cyan
              : TechBadgeTone.gold,
        ),
      ],
    );
  }
}
