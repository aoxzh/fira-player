// SPDX-License-Identifier: MPL-2.0
// Settings entry row and full-page 3-step Synthetic Dolby Vision Profile 5 +
// RPU On-Device Self-Check Color Card Wizard (`DoviP5SelfCheckWizardPage`).

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import '../player/dovi_p5_self_check_model.dart';
import '../player/dovi_p5_self_check_runner.dart';
import '../player/playback_backend_types.dart';
import '../player/player_engine.dart';
import 'dovi_p5_self_check_steps.dart';
import 'settings_card_primitives.dart';

/// Compact Settings entry row mounted inside [PlaybackEngineSettingsCard].
class DoviP5SelfCheckSettingsRow extends StatelessWidget {
  const DoviP5SelfCheckSettingsRow({super.key, this.onTapOverride});

  final VoidCallback? onTapOverride;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SettingsGroupContainer(
      children: [
        SettingsInteractiveRow(
          key: const Key('settings_dovi_p5_self_check_row'),
          icon: Icons.verified_outlined,
          title: l10n.doviWizardEntryTitle,
          subtitle: l10n.doviWizardEntrySubtitle,
          badge: const FiraMetaTag(
            label: 'P5 + RPU',
            tone: FiraMetaTagTone.accent,
          ),
          onTap:
              onTapOverride ??
              () => Navigator.of(context).push(
                FiraCinemaPageRoute<void>(
                  builder: (_) => const DoviP5SelfCheckWizardPage(),
                ),
              ),
        ),
      ],
    );
  }
}

/// Full-page 3-step wizard guiding users through:
/// 1. Environment & Capability Probe
/// 2. Live Profile 5 + RPU Color Card Playback & Real Telemetry
/// 3. Verdict, 1-Tap Quick Actions & Privacy-Clean Diagnostic JSON Report
class DoviP5SelfCheckWizardPage extends ConsumerStatefulWidget {
  const DoviP5SelfCheckWizardPage({
    super.key,
    this.runnerOverride,
  });

  /// Optional test-injected runner so widget tests can drive all 3 steps
  /// without initializing native `libmpv` or platform channels.
  final DoviP5SelfCheckRunner? runnerOverride;

  @override
  ConsumerState<DoviP5SelfCheckWizardPage> createState() =>
      _DoviP5SelfCheckWizardPageState();
}

class _DoviP5SelfCheckWizardPageState
    extends ConsumerState<DoviP5SelfCheckWizardPage>
    with WidgetsBindingObserver {
  late final DoviP5SelfCheckRunner _runner;
  late final bool _ownsRunner;
  final GlobalKey _viewportKey = GlobalKey();

  int _step = 0; // 0 = Probe, 1 = Live Card, 2 = Verdict
  FiraActivePlaybackKernel? _selectedKernelOverride;
  DoviP5LiveTelemetrySnapshot? _capturedTelemetry;
  DoviP5VerdictEvaluation? _evaluation;
  String? _reportJson;
  bool _rectSyncScheduled = false;
  bool _popping = false;
  bool _androidFullscreenPreview = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsRunner = widget.runnerOverride == null;
    _runner = widget.runnerOverride ?? DoviP5SelfCheckRunner();
    _runner.addListener(_onRunnerChanged);
    unawaited(Future<void>.microtask(_runProbe));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_step == 1) {
      unawaited(_runner.handleAppLifecycleState(state));
    }
  }

  @override
  void didChangeMetrics() {
    if (_step == 1 && _runner.usesDesktopNativeViewportRect) {
      _scheduleViewportRectSync();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _runner.removeListener(_onRunnerChanged);
    if (_ownsRunner) {
      _runner.dispose();
    } else {
      unawaited(_runner.stopPlayback());
    }
    super.dispose();
  }

  void _onRunnerChanged() {
    if (!mounted) return;
    if (_androidFullscreenPreview && !_runner.usesTransparentViewportCutout) {
      _androidFullscreenPreview = false;
    }
    setState(() {});
    if (_step == 1 && _runner.usesDesktopNativeViewportRect) {
      _scheduleViewportRectSync();
    }
  }

  Future<void> _runProbe() async {
    final settings = ref.read(playerEngineSettingsProvider);
    await _runner.probeEnvironment(settings);
  }

  Future<void> _enterStep2({FiraActivePlaybackKernel? kernelOverride}) async {
    final settings = ref.read(playerEngineSettingsProvider);
    if (!mounted) return;
    setState(() {
      _step = 1;
      _selectedKernelOverride = kernelOverride;
      _androidFullscreenPreview = false;
      _evaluation = null;
      _reportJson = null;
    });
    await _runner.startPlayback(
      settings: settings,
      kernelOverride: kernelOverride,
    );
    if (mounted && _step == 1 && _runner.usesDesktopNativeViewportRect) {
      _scheduleViewportRectSync();
    }
  }

  Future<void> _returnToStep1() async {
    await _runner.stopPlayback();
    if (!mounted) return;
    setState(() {
      _step = 0;
      _selectedKernelOverride = null;
      _androidFullscreenPreview = false;
    });
    await _runProbe();
  }

  Future<void> _submitVisualResponse(DoviP5VisualCheckResponse response) async {
    final env = _runner.environment;
    if (env == null) return;
    final snap =
        _runner.telemetry ??
        DoviP5LiveTelemetrySnapshot(
          activeKernel: _selectedKernelOverride ?? env.resolvedKernel,
          requestedKernel: _selectedKernelOverride ?? env.resolvedKernel,
        );
    final eval = evaluateDoviP5SelfCheckVerdict(
      environment: env,
      telemetry: snap,
      visualResponse: response,
    );
    final json = formatDoviP5SelfCheckReportJson(
      environment: env,
      telemetry: snap,
      evaluation: eval,
      timestampUtc: DateTime.now().toUtc(),
    );

    // Tear down playback & restore Windows HDR / detach Android underlay
    // immediately before presenting Step 3.
    await _runner.stopPlayback();
    if (!mounted) return;
    setState(() {
      _capturedTelemetry = snap;
      _evaluation = eval;
      _reportJson = json;
      _androidFullscreenPreview = false;
      _step = 2;
    });
  }

  Future<void> _handleQuickAction(DoviP5QuickActionKind action) async {
    final l10n = AppLocalizations.of(context);
    if (action == DoviP5QuickActionKind.retestCurrentRoute) {
      await _runProbe();
      if (!mounted) return;
      await _enterStep2(kernelOverride: _selectedKernelOverride);
      return;
    }

    final current = ref.read(playerEngineSettingsProvider);
    final updated = applyDoviP5QuickAction(current, action);
    await ref.read(playerEngineSettingsProvider.notifier).update(updated);
    if (!mounted) return;
    final label = localizedDoviQuickActionLabel(action, l10n);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(l10n.doviWizardActionAppliedSnack(label))),
    );
    await _runProbe();
    if (!mounted) return;
    // Clear any stale override when user changes backend/renderer setting so
    // re-test exercises the newly configured default route.
    setState(() => _selectedKernelOverride = null);
  }

  Future<void> _copyReportJson() async {
    final json = _reportJson;
    if (json == null || json.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    await Clipboard.setData(ClipboardData(text: json));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(l10n.doviWizardReportCopiedSnack)),
    );
  }

  void _scheduleViewportRectSync() {
    if (_rectSyncScheduled || !mounted) return;
    _rectSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rectSyncScheduled = false;
      if (!mounted || _step != 1 || !_runner.usesDesktopNativeViewportRect) {
        return;
      }
      final ro = _viewportKey.currentContext?.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize || !ro.attached) {
        unawaited(
          _runner.updateNativeViewportRect(left: 0, top: 0, width: 0, height: 0),
        );
        return;
      }
      if (ro.size.width <= 1.0 || ro.size.height <= 1.0) {
        unawaited(
          _runner.updateNativeViewportRect(left: 0, top: 0, width: 0, height: 0),
        );
        return;
      }
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
      final origin = ro.localToGlobal(Offset.zero);
      final left = (origin.dx * dpr).round().clamp(0, 16384);
      final top = (origin.dy * dpr).round().clamp(0, 16384);
      final width = (ro.size.width * dpr).round().clamp(1, 16384);
      final height = (ro.size.height * dpr).round().clamp(1, 16384);
      unawaited(
        _runner.updateNativeViewportRect(
          left: left,
          top: top,
          width: width,
          height: height,
        ),
      );
    });
  }

  Future<void> _handleExit() async {
    if (_popping) return;
    _popping = true;
    try {
      await _runner.stopPlayback();
    } finally {
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final baseScaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final transparentSurface =
        _step == 1 && _runner.usesTransparentViewportCutout;
    final showAndroidFullscreen =
        transparentSurface &&
        (_runner.environment?.isAndroid ?? false) &&
        _androidFullscreenPreview;

    if (_step == 1 && _runner.usesDesktopNativeViewportRect) {
      _scheduleViewportRectSync();
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_androidFullscreenPreview) {
          setState(() => _androidFullscreenPreview = false);
          return;
        }
        unawaited(_handleExit());
      },
      child: showAndroidFullscreen
          ? _buildAndroidFullscreenPreviewScaffold(context, l10n)
          : Scaffold(
              backgroundColor: transparentSurface
                  ? Colors.transparent
                  : baseScaffoldBg,
              appBar: AppBar(
                backgroundColor: transparentSurface ? baseScaffoldBg : null,
                leading: IconButton(
                  key: const Key('dovi_wizard_back_btn'),
                  tooltip: l10n.doviWizardBackBtn,
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () {
                    if (_step == 1) {
                      unawaited(_returnToStep1());
                    } else if (_step == 2) {
                      unawaited(
                        _enterStep2(kernelOverride: _selectedKernelOverride),
                      );
                    } else {
                      unawaited(_handleExit());
                    }
                  },
                ),
                title: Text(l10n.doviWizardPageTitle),
              ),
              body: Column(
                children: [
                  Container(
                    width: double.infinity,
                    color: transparentSurface ? baseScaffoldBg : null,
                    padding: const EdgeInsets.fromLTRB(
                      FiraSpacing.lg,
                      FiraSpacing.xs,
                      FiraSpacing.lg,
                      FiraSpacing.md,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 920),
                        child: _WizardStepIndicator(
                          activeStep: _step,
                          labels: <String>[
                            l10n.doviWizardStepProbe,
                            l10n.doviWizardStepCard,
                            l10n.doviWizardStepVerdict,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Divider(
                    height: 1,
                    thickness: 0.75,
                    color: colors.hairlineBorder,
                  ),
                  if (_step == 1 && _runner.environment != null)
                    DoviP5LiveViewportBanner(
                      viewportKey: _viewportKey,
                      runner: _runner,
                      telemetry: _runner.telemetry,
                      isTransparentCutout: transparentSurface,
                      opaqueMarginColor: baseScaffoldBg,
                      onEnterAndroidFullscreen:
                          (transparentSurface && _runner.environment!.isAndroid)
                          ? () => setState(
                              () => _androidFullscreenPreview = true,
                            )
                          : null,
                    ),
                  Expanded(
                    child: Container(
                      color: transparentSurface ? baseScaffoldBg : null,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(
                          FiraSpacing.lg,
                          FiraSpacing.md,
                          FiraSpacing.lg,
                          FiraSpacing.xxl,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 920),
                            child: _buildCurrentStep(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildAndroidFullscreenPreviewScaffold(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    final colors = context.firaColors;
    final kernelTag =
        _runner.telemetry?.activeKernel.shortTag ??
        FiraActivePlaybackKernel.androidMpvHdr10.shortTag;
    return Scaffold(
      key: const Key('dovi_wizard_android_fullscreen_overlay'),
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(FiraSpacing.md),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(FiraRadius.pill),
                      ),
                      child: Text(
                        kernelTag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  FilledButton.tonalIcon(
                    key: const Key('dovi_wizard_android_exit_fullscreen_btn'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                    onPressed: () =>
                        setState(() => _androidFullscreenPreview = false),
                    icon: const Icon(Icons.fullscreen_exit_rounded, size: 17),
                    label: Text(l10n.doviWizardExitFullscreenBtn),
                  ),
                ],
              ),
            ),
            const Spacer(),
            Container(
              margin: const EdgeInsets.all(FiraSpacing.md),
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(FiraRadius.card),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.16),
                  width: 0.8,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final swatch in kDoviP5ReferenceSwatches)
                        Container(
                          width: 24,
                          height: 16,
                          decoration: BoxDecoration(
                            color: Color(swatch.targetArgb),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.35),
                              width: 0.7,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        key: const Key(
                          'dovi_wizard_fullscreen_confirm_accurate_btn',
                        ),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => unawaited(
                          _submitVisualResponse(
                            DoviP5VisualCheckResponse.accurate,
                          ),
                        ),
                        icon: const Icon(
                          Icons.check_circle_outline_rounded,
                          size: 16,
                        ),
                        label: Text(l10n.doviWizardConfirmAccurate),
                      ),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: colors.warning,
                        ),
                        onPressed: () => unawaited(
                          _submitVisualResponse(
                            DoviP5VisualCheckResponse.colorCast,
                          ),
                        ),
                        child: Text(l10n.doviWizardConfirmColorCast),
                      ),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: colors.danger,
                        ),
                        onPressed: () => unawaited(
                          _submitVisualResponse(
                            DoviP5VisualCheckResponse.blackScreen,
                          ),
                        ),
                        child: Text(l10n.doviWizardConfirmBlackScreen),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCurrentStep() {
    if (_step == 1 && _runner.environment != null) {
      final transparentSurface = _runner.usesTransparentViewportCutout;
      return DoviP5LivePlaybackStepView(
        runner: _runner,
        environment: _runner.environment!,
        selectedKernelOverride: _selectedKernelOverride,
        onSelectKernelOverride: (override) =>
            unawaited(_enterStep2(kernelOverride: override)),
        onVisualResponse: (response) =>
            unawaited(_submitVisualResponse(response)),
        onEnterAndroidFullscreen:
            (transparentSurface && _runner.environment!.isAndroid)
            ? () => setState(() => _androidFullscreenPreview = true)
            : null,
      );
    }
    if (_step == 2 &&
        _runner.environment != null &&
        _capturedTelemetry != null &&
        _evaluation != null &&
        _reportJson != null) {
      return DoviP5VerdictStepView(
        environment: _runner.environment!,
        telemetry: _capturedTelemetry!,
        evaluation: _evaluation!,
        reportJson: _reportJson!,
        onApplyQuickAction: (action) => unawaited(_handleQuickAction(action)),
        onCopyReport: () => unawaited(_copyReportJson()),
        onDone: () => unawaited(_handleExit()),
      );
    }
    return DoviP5ProbeStepView(
      environment: _runner.environment,
      isProbing: _runner.isProbing,
      onReprobe: () => unawaited(_runProbe()),
      onStartPlayback: () => unawaited(_enterStep2()),
    );
  }
}

class _WizardStepIndicator extends StatelessWidget {
  const _WizardStepIndicator({
    required this.activeStep,
    required this.labels,
  });

  final int activeStep;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0)
            Container(
              width: 14,
              height: 1.5,
              margin: const EdgeInsets.symmetric(horizontal: FiraSpacing.xs),
              color: i <= activeStep ? colors.accent : colors.hairlineBorder,
            ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: i == activeStep
                    ? colors.accentSoft
                    : (i < activeStep
                          ? colors.success.withValues(alpha: 0.14)
                          : colors.surfaceVariant),
                borderRadius: BorderRadius.circular(FiraRadius.pill),
                border: Border.all(
                  color: i == activeStep
                      ? colors.accent.withValues(alpha: 0.55)
                      : (i < activeStep
                            ? colors.success.withValues(alpha: 0.45)
                            : colors.hairlineBorder),
                  width: 0.85,
                ),
              ),
              child: Text(
                labels[i],
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  fontWeight:
                      i == activeStep ? FontWeight.w700 : FontWeight.w500,
                  color: i == activeStep
                      ? colors.accent
                      : (i < activeStep
                            ? colors.success
                            : colors.onSurfaceVariant),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Step 3: Verdict banner, 1-tap quick actions, Re-test CTA, and privacy-clean
/// copyable JSON report (`fira.dovi-p5-self-check.v1`).
class DoviP5VerdictStepView extends StatelessWidget {
  const DoviP5VerdictStepView({
    super.key,
    required this.environment,
    required this.telemetry,
    required this.evaluation,
    required this.reportJson,
    required this.onApplyQuickAction,
    required this.onCopyReport,
    required this.onDone,
  });

  final DoviP5EnvironmentSnapshot environment;
  final DoviP5LiveTelemetrySnapshot telemetry;
  final DoviP5VerdictEvaluation evaluation;
  final String reportJson;
  final ValueChanged<DoviP5QuickActionKind> onApplyQuickAction;
  final VoidCallback onCopyReport;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final (icon, toneColor, tagTone, title, desc) = switch (evaluation.verdict) {
      DoviP5SelfCheckVerdict.tier3NativeDvVerified => (
        Icons.verified_rounded,
        colors.success,
        FiraMetaTagTone.success,
        l10n.doviWizardVerdictTier3Title,
        l10n.doviWizardVerdictTier3Desc,
      ),
      DoviP5SelfCheckVerdict.tier2Hdr10ReshapedVerified => (
        Icons.verified_rounded,
        colors.success,
        FiraMetaTagTone.success,
        l10n.doviWizardVerdictTier2Title,
        l10n.doviWizardVerdictTier2Desc,
      ),
      DoviP5SelfCheckVerdict.tier1SdrReshapedVerified => (
        Icons.check_circle_rounded,
        colors.success,
        FiraMetaTagTone.success,
        l10n.doviWizardVerdictTier1Title,
        l10n.doviWizardVerdictTier1Desc,
      ),
      DoviP5SelfCheckVerdict.fallbackShaderActive => (
        Icons.auto_fix_high_rounded,
        colors.warning,
        FiraMetaTagTone.accent,
        l10n.doviWizardVerdictShaderTitle,
        l10n.doviWizardVerdictShaderDesc,
      ),
      DoviP5SelfCheckVerdict.colorCastDetected => (
        Icons.warning_amber_rounded,
        colors.danger,
        FiraMetaTagTone.danger,
        l10n.doviWizardVerdictCastTitle,
        l10n.doviWizardVerdictCastDesc,
      ),
      DoviP5SelfCheckVerdict.blackScreenDetected => (
        Icons.error_outline_rounded,
        colors.danger,
        FiraMetaTagTone.danger,
        l10n.doviWizardVerdictBlackTitle,
        l10n.doviWizardVerdictBlackDesc,
      ),
      DoviP5SelfCheckVerdict.misconfiguredOrUnverified => (
        Icons.help_outline_rounded,
        colors.danger,
        FiraMetaTagTone.danger,
        l10n.doviWizardVerdictUnverifiedTitle,
        l10n.doviWizardVerdictUnverifiedDesc,
      ),
    };

    final settingsActions = evaluation.recommendedActions
        .where((a) => a != DoviP5QuickActionKind.retestCurrentRoute)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCardSurface(
          isError: tagTone == FiraMetaTagTone.danger,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 22, color: toneColor),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      title,
                      key: const Key('dovi_wizard_verdict_title'),
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FiraMetaTag(
                    label: telemetry.activeKernel.shortTag,
                    tone: tagTone,
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              Text(
                desc,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        SettingsCardSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsCardHeader(
                icon: Icons.build_outlined,
                title: l10n.doviWizardQuickActionsTitle,
              ),
              const SizedBox(height: FiraSpacing.md),
              Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  for (final action in settingsActions)
                    FilledButton.tonalIcon(
                      key: Key('dovi_wizard_action_${action.name}'),
                      onPressed: () => onApplyQuickAction(action),
                      icon: const Icon(Icons.tune_rounded, size: 16),
                      label: Text(localizedDoviQuickActionLabel(action, l10n)),
                    ),
                  FilledButton.icon(
                    key: const Key('dovi_wizard_retest_btn'),
                    onPressed: () => onApplyQuickAction(
                      DoviP5QuickActionKind.retestCurrentRoute,
                    ),
                    icon: const Icon(Icons.replay_rounded, size: 17),
                    label: Text(l10n.doviWizardActionRetest),
                  ),
                  OutlinedButton(
                    key: const Key('dovi_wizard_done_btn'),
                    onPressed: onDone,
                    child: Text(l10n.doviWizardDoneBtn),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        SettingsCardSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsCardHeader(
                icon: Icons.shield_outlined,
                title: l10n.doviWizardReportTitle,
                subtitle: l10n.doviWizardReportPrivacyNote,
                trailing: FilledButton.tonalIcon(
                  key: const Key('dovi_wizard_copy_json_btn'),
                  onPressed: onCopyReport,
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: Text(l10n.doviWizardCopyReportBtn),
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 240),
                padding: const EdgeInsets.all(FiraSpacing.md),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(color: colors.hairlineBorder, width: 0.75),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    reportJson,
                    key: const Key('dovi_wizard_report_json_text'),
                    style: textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
