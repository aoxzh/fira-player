// SPDX-License-Identifier: MPL-2.0
// Step views (Probe, Live Color Card & Telemetry, Verdict & Report) for the
// built-in Synthetic Dolby Vision Profile 5 + RPU On-Device Self-Check Wizard.

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../player/dovi_p5_self_check_model.dart';
import '../player/dovi_p5_self_check_runner.dart';
import '../player/mpv_dovi_build_capability.dart';
import '../player/playback_backend_types.dart';
import 'settings_card_primitives.dart';

/// Shared localized route label for [FiraActivePlaybackKernel].
String localizedDoviRouteTitle(
  FiraActivePlaybackKernel kernel,
  AppLocalizations l10n,
) => switch (kernel) {
  FiraActivePlaybackKernel.androidMedia3 => l10n.doviWizardRouteTier3Media3,
  FiraActivePlaybackKernel.androidMpvHdr10 =>
    l10n.doviWizardRouteTier2AndroidHdr10,
  FiraActivePlaybackKernel.pcNativeHdrMpv => l10n.doviWizardRouteTier2DesktopHdr,
  FiraActivePlaybackKernel.libmpvTexture => l10n.doviWizardRouteTier1LibmpvSdr,
};

/// Shared localized quick-action label for [DoviP5QuickActionKind].
String localizedDoviQuickActionLabel(
  DoviP5QuickActionKind action,
  AppLocalizations l10n,
) => switch (action) {
  DoviP5QuickActionKind.switchBackendAuto => l10n.doviWizardActionBackendAuto,
  DoviP5QuickActionKind.switchBackendLibmpv =>
    l10n.doviWizardActionBackendLibmpv,
  DoviP5QuickActionKind.switchAndroidRendererGpuNext =>
    l10n.doviWizardActionAndroidGpuNext,
  DoviP5QuickActionKind.switchHwdecSoftware =>
    l10n.doviWizardActionHwdecSoftware,
  DoviP5QuickActionKind.enableFallbackShader =>
    l10n.doviWizardActionEnableShader,
  DoviP5QuickActionKind.disableFallbackShader =>
    l10n.doviWizardActionDisableShader,
  DoviP5QuickActionKind.enableAutoWindowsHdr =>
    l10n.doviWizardActionEnableWinHdr,
  DoviP5QuickActionKind.retestCurrentRoute => l10n.doviWizardActionRetest,
};

_CapRow _boolRow(String label, bool value, AppLocalizations l10n) => _CapRow(
  label,
  value ? l10n.doviWizardStatusYes : l10n.doviWizardStatusNo,
  value,
);

/// Step 1: Environment, capability manifest, display/decoder support, and
/// resolved Dolby Vision Profile 5 playback route.
class DoviP5ProbeStepView extends StatelessWidget {
  const DoviP5ProbeStepView({
    super.key,
    required this.environment,
    required this.isProbing,
    required this.onReprobe,
    required this.onStartPlayback,
  });

  final DoviP5EnvironmentSnapshot? environment;
  final bool isProbing;
  final VoidCallback onReprobe;
  final VoidCallback onStartPlayback;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    if (environment == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: FiraSpacing.md),
              Text(
                l10n.doviWizardStepProbe,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final env = environment!;
    final cap = env.mpvBuildCapability;
    final android = env.androidCapabilities;
    final desktop = env.desktopHdrCapability;

    final manifestRows = <_CapRow>[
      _CapRow(
        l10n.doviWizardManifestPresentLabel,
        cap.manifestPresent ? cap.schema : l10n.doviWizardStatusNo,
        cap.manifestPresent,
      ),
      _boolRow(l10n.doviWizardPlHaveDoviLabel, cap.libplaceboDoviEnabled, l10n),
      _boolRow(
        l10n.doviWizardPlHaveLibdoviLabel,
        cap.libplaceboLibdoviEnabled,
        l10n,
      ),
      _CapRow(
        l10n.doviWizardLibdoviVersionLabel,
        (cap.libdoviVersion ?? '').isNotEmpty
            ? cap.libdoviVersion!
            : l10n.doviWizardStatusUnavailable,
        (cap.libdoviVersion ?? '').isNotEmpty,
      ),
      _boolRow(
        l10n.doviWizardRpuSymbolsLabel(
          env.presentRpuSymbolCount,
          kRequiredLibdoviRpuSymbols.length,
        ),
        cap.hasAllRequiredRpuSymbols,
        l10n,
      ),
    ];

    final platformRows = env.isAndroid
        ? <_CapRow>[
            _boolRow(
              l10n.doviWizardAndroidDisplayDvLabel,
              android.displaySupportsDolbyVision,
              l10n,
            ),
            _boolRow(
              l10n.doviWizardAndroidDisplayHdr10Label,
              android.displaySupportsHdr10 || android.displaySupportsHdr10Plus,
              l10n,
            ),
            _boolRow(
              l10n.doviWizardAndroidHwDvP5Label,
              android.supportsNativeDolbyVisionProfile(5),
              l10n,
            ),
            _CapRow(
              l10n.doviWizardMaxLuminanceLabel,
              android.maxLuminanceNits > 0
                  ? l10n.doviWizardNitsValue(android.maxLuminanceNits.round())
                  : l10n.doviWizardStatusUnavailable,
              android.maxLuminanceNits > 0,
            ),
          ]
        : <_CapRow>[
            _CapRow(
              l10n.doviWizardDesktopBackendLabel,
              desktop.backend.isNotEmpty
                  ? desktop.backend
                  : l10n.doviWizardStatusUnavailable,
              desktop.backend.isNotEmpty,
            ),
            _CapRow(
              l10n.doviWizardDesktopRenderModeLabel,
              desktop.renderMode.isNotEmpty
                  ? desktop.renderMode
                  : l10n.doviWizardStatusUnavailable,
              desktop.renderMode.isNotEmpty,
            ),
            _boolRow(
              l10n.doviWizardDesktopHdrSupportedLabel,
              desktop.supported,
              l10n,
            ),
            _boolRow(
              l10n.doviWizardDesktopHdrActiveLabel,
              desktop.active,
              l10n,
            ),
            if (env.isWindows)
              _boolRow(
                l10n.doviWizardDesktopAcmLabel,
                desktop.acmActive,
                l10n,
              ),
            _CapRow(
              l10n.doviWizardMaxLuminanceLabel,
              desktop.maxLuminanceNits > 0
                  ? l10n.doviWizardNitsValue(desktop.maxLuminanceNits.round())
                  : l10n.doviWizardStatusUnavailable,
              desktop.maxLuminanceNits > 0,
            ),
            if (desktop.sdrWhiteNits > 0)
              _CapRow(
                l10n.doviWizardDesktopSdrWhiteLabel,
                l10n.doviWizardNitsValue(desktop.sdrWhiteNits.round()),
                true,
              ),
          ];

    final (String manifestStatusTag, FiraMetaTagTone manifestStatusTone) =
        cap.hasVerifiedDoviP5Output
        ? ('Verified DoVi P5', FiraMetaTagTone.success)
        : (cap.hasRuntimeVerifiedDoviRpu
              ? ('Runtime RPU', FiraMetaTagTone.accent)
              : (cap.hasBuildTimeLibdoviPath
                    ? ('libdovi (build only)', FiraMetaTagTone.neutral)
                    : (cap.hasLibplaceboDovi
                          ? ('PL_HAVE_DOVI', FiraMetaTagTone.neutral)
                          : (cap.schema, FiraMetaTagTone.neutral))));
    final routingDecision = env.routingDecision;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCardSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsCardHeader(
                icon: Icons.alt_route_rounded,
                title: l10n.doviWizardResolvedRouteTitle,
                subtitle: routingDecision?.isExperimentalCompatibilityAttempt ==
                        true
                    ? routingDecision!.reason
                    : null,
                trailing: FiraMetaTag(
                  label: env.resolvedKernel.shortTag,
                  tone:
                      env.resolvedKernel ==
                          FiraActivePlaybackKernel.libmpvTexture
                      ? FiraMetaTagTone.neutral
                      : FiraMetaTagTone.accent,
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              Text(
                localizedDoviRouteTitle(env.resolvedKernel, l10n),
                key: const Key('dovi_wizard_resolved_route_text'),
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  FilledButton.icon(
                    key: const Key('dovi_wizard_start_playback_btn'),
                    onPressed: isProbing ? null : onStartPlayback,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(l10n.doviWizardStartCardBtn),
                  ),
                  OutlinedButton.icon(
                    key: const Key('dovi_wizard_reprobe_btn'),
                    onPressed: isProbing ? null : onReprobe,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: Text(l10n.doviWizardReprobeBtn),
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
                icon: Icons.memory_rounded,
                title: l10n.doviWizardManifestSectionTitle,
                subtitle: cap.statusSummary,
                trailing: FiraMetaTag(
                  key: const Key('dovi_wizard_manifest_status_tag'),
                  label: manifestStatusTag,
                  tone: manifestStatusTone,
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              _CapabilityGrid(rows: manifestRows),
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        SettingsCardSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsCardHeader(
                icon: env.isAndroid
                    ? Icons.smartphone_rounded
                    : Icons.desktop_windows_rounded,
                title: l10n.doviWizardPlatformSectionTitle,
                trailing: FiraMetaTag(label: env.platform.toUpperCase()),
              ),
              const SizedBox(height: FiraSpacing.md),
              _CapabilityGrid(rows: platformRows),
            ],
          ),
        ),
      ],
    );
  }
}

/// Step 2 scrollable body (tier override, 6 calibrated reference swatches,
/// live telemetry, and 3 visual check buttons) rendered beneath the pinned
/// non-scrolling [DoviP5LiveViewportBanner].
class DoviP5LivePlaybackStepView extends StatelessWidget {
  const DoviP5LivePlaybackStepView({
    super.key,
    required this.runner,
    required this.environment,
    required this.selectedKernelOverride,
    required this.onSelectKernelOverride,
    required this.onVisualResponse,
    this.onEnterAndroidFullscreen,
  });

  final DoviP5SelfCheckRunner runner;
  final DoviP5EnvironmentSnapshot environment;
  final FiraActivePlaybackKernel? selectedKernelOverride;
  final ValueChanged<FiraActivePlaybackKernel?> onSelectKernelOverride;
  final ValueChanged<DoviP5VisualCheckResponse> onVisualResponse;
  final VoidCallback? onEnterAndroidFullscreen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final telemetry = runner.telemetry;
    final isTransparentCutout = runner.usesTransparentViewportCutout;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TierOverrideBar(
          environment: environment,
          selectedOverride: selectedKernelOverride,
          onSelected: onSelectKernelOverride,
        ),
        if (isTransparentCutout) ...[
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l10n.doviWizardUnderlayActiveHint,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (environment.isAndroid && onEnterAndroidFullscreen != null)
                FilledButton.tonalIcon(
                  key: const Key('dovi_wizard_android_fullscreen_hint_btn'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  onPressed: onEnterAndroidFullscreen,
                  icon: const Icon(Icons.fullscreen_rounded, size: 17),
                  label: Text(l10n.doviWizardFullscreenPreviewBtn),
                ),
            ],
          ),
        ],
        const SizedBox(height: FiraSpacing.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final swatchesCard = _ReferenceSwatchesCard(l10n: l10n);
            final telemetryCard = _LiveTelemetryCard(
              telemetry: telemetry,
              l10n: l10n,
            );
            if (constraints.maxWidth >= 760) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: swatchesCard),
                  const SizedBox(width: FiraSpacing.md),
                  Expanded(flex: 5, child: telemetryCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                swatchesCard,
                const SizedBox(height: FiraSpacing.md),
                telemetryCard,
              ],
            );
          },
        ),
        const SizedBox(height: FiraSpacing.md),
        SettingsCardSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.doviWizardVisualCheckPrompt,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  FilledButton.icon(
                    key: const Key('dovi_wizard_confirm_accurate_btn'),
                    onPressed: () => onVisualResponse(
                      DoviP5VisualCheckResponse.accurate,
                    ),
                    icon: const Icon(
                      Icons.check_circle_outline_rounded,
                      size: 18,
                    ),
                    label: Text(l10n.doviWizardConfirmAccurate),
                  ),
                  OutlinedButton.icon(
                    key: const Key('dovi_wizard_confirm_cast_btn'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.warning,
                      side: BorderSide(
                        color: colors.warning.withValues(alpha: 0.55),
                      ),
                    ),
                    onPressed: () => onVisualResponse(
                      DoviP5VisualCheckResponse.colorCast,
                    ),
                    icon: const Icon(Icons.palette_outlined, size: 18),
                    label: Text(l10n.doviWizardConfirmColorCast),
                  ),
                  OutlinedButton.icon(
                    key: const Key('dovi_wizard_confirm_black_btn'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.danger,
                      side: BorderSide(
                        color: colors.danger.withValues(alpha: 0.55),
                      ),
                    ),
                    onPressed: () => onVisualResponse(
                      DoviP5VisualCheckResponse.blackScreen,
                    ),
                    icon: const Icon(
                      Icons.visibility_off_outlined,
                      size: 18,
                    ),
                    label: Text(l10n.doviWizardConfirmBlackScreen),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Pinned non-scrolling 16:9 color card viewport placed directly below the
/// stepper header in Step 2 so desktop native `setRect` surfaces never slide
/// over the AppBar during scrolling.
class DoviP5LiveViewportBanner extends StatelessWidget {
  const DoviP5LiveViewportBanner({
    super.key,
    required this.viewportKey,
    required this.runner,
    required this.telemetry,
    required this.isTransparentCutout,
    required this.opaqueMarginColor,
    this.onEnterAndroidFullscreen,
  });

  final GlobalKey viewportKey;
  final DoviP5SelfCheckRunner runner;
  final DoviP5LiveTelemetrySnapshot? telemetry;
  final bool isTransparentCutout;
  final Color opaqueMarginColor;
  final VoidCallback? onEnterAndroidFullscreen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final videoController = runner.videoController;
    final screenH = MediaQuery.sizeOf(context).height;
    final maxViewportH = (screenH * 0.34).clamp(150.0, 320.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableW = (constraints.maxWidth - FiraSpacing.lg * 2)
            .clamp(120.0, 920.0);
        final fitW = (availableW / (16 / 9) <= maxViewportH)
            ? availableW
            : (maxViewportH * (16 / 9));
        final fitH = fitW / (16 / 9);

        final viewportBox = Container(
          key: viewportKey,
          width: fitW,
          height: fitH,
          decoration: BoxDecoration(
            color: isTransparentCutout
                ? Colors.transparent
                : const Color(0xFF181818),
            borderRadius: BorderRadius.circular(FiraRadius.card),
            border: Border.all(color: colors.hairlineBorder, width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (!isTransparentCutout && videoController != null)
                Video(
                  controller: videoController,
                  controls: NoVideoControls,
                  fill: const Color(0xFF181818),
                )
              else if (runner.isStartingPlayback)
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: FiraSpacing.sm),
                      Text(
                        l10n.doviWizardPlaybackStarting,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                )
              else if (telemetry?.playbackError != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    child: Text(
                      l10n.doviWizardPlaybackError(telemetry!.playbackError!),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.danger,
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: FiraSpacing.sm,
                top: FiraSpacing.sm,
                child: FiraMetaTag(
                  label:
                      telemetry?.activeKernel.shortTag ??
                      FiraActivePlaybackKernel.libmpvTexture.shortTag,
                  tone: (telemetry?.doviRpuActive ?? false)
                      ? FiraMetaTagTone.success
                      : FiraMetaTagTone.neutral,
                ),
              ),
              if (onEnterAndroidFullscreen != null)
                Positioned(
                  right: FiraSpacing.sm,
                  top: FiraSpacing.sm,
                  child: IconButton.filledTonal(
                    key: const Key('dovi_wizard_android_fullscreen_btn'),
                    tooltip: l10n.doviWizardFullscreenPreviewBtn,
                    visualDensity: VisualDensity.compact,
                    onPressed: onEnterAndroidFullscreen,
                    icon: const Icon(Icons.fullscreen_rounded, size: 18),
                  ),
                ),
            ],
          ),
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: FiraSpacing.sm,
              color: isTransparentCutout ? opaqueMarginColor : null,
            ),
            SizedBox(
              height: fitH,
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      color: isTransparentCutout ? opaqueMarginColor : null,
                    ),
                  ),
                  viewportBox,
                  Expanded(
                    child: Container(
                      color: isTransparentCutout ? opaqueMarginColor : null,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              height: FiraSpacing.sm,
              color: isTransparentCutout ? opaqueMarginColor : null,
            ),
          ],
        );
      },
    );
  }
}

class _TierOverrideBar extends StatelessWidget {
  const _TierOverrideBar({
    required this.environment,
    required this.selectedOverride,
    required this.onSelected,
  });

  final DoviP5EnvironmentSnapshot environment;
  final FiraActivePlaybackKernel? selectedOverride;
  final ValueChanged<FiraActivePlaybackKernel?> onSelected;

  String _kernelChipLabel(
    FiraActivePlaybackKernel kernel,
    AppLocalizations l10n,
  ) => switch (kernel) {
    FiraActivePlaybackKernel.androidMedia3 => l10n.doviWizardTierMedia3,
    FiraActivePlaybackKernel.androidMpvHdr10 =>
      l10n.doviWizardTierAndroidHdr10,
    FiraActivePlaybackKernel.pcNativeHdrMpv => l10n.doviWizardTierDesktopHdr,
    FiraActivePlaybackKernel.libmpvTexture => l10n.doviWizardTierLibmpvSdr,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    return Wrap(
      spacing: FiraSpacing.xs,
      runSpacing: FiraSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: FiraSpacing.xs),
          child: Text(
            l10n.doviWizardTierOverrideLabel,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        ChoiceChip(
          key: const Key('dovi_wizard_tier_auto'),
          label: Text(l10n.doviWizardTierAuto),
          selected: selectedOverride == null,
          onSelected: (_) => onSelected(null),
        ),
        for (final kernel in environment.availableTestKernels)
          ChoiceChip(
            key: Key('dovi_wizard_tier_${kernel.name}'),
            label: Text(_kernelChipLabel(kernel, l10n)),
            selected: selectedOverride == kernel,
            onSelected: (_) => onSelected(kernel),
          ),
      ],
    );
  }
}

class _ReferenceSwatchesCard extends StatelessWidget {
  const _ReferenceSwatchesCard({required this.l10n});

  final AppLocalizations l10n;

  String _swatchLabel(DoviP5SwatchId id) => switch (id) {
    DoviP5SwatchId.diffuseWhite => l10n.doviWizardSwatchDiffuseWhite,
    DoviP5SwatchId.neutralGray18 => l10n.doviWizardSwatchNeutralGray,
    DoviP5SwatchId.cinemaRed => l10n.doviWizardSwatchCinemaRed,
    DoviP5SwatchId.emeraldGreen => l10n.doviWizardSwatchEmeraldGreen,
    DoviP5SwatchId.cobaltBlue => l10n.doviWizardSwatchCobaltBlue,
    DoviP5SwatchId.warmSkin => l10n.doviWizardSwatchWarmSkin,
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.palette_outlined,
            title: l10n.doviWizardSwatchesTitle,
            subtitle: l10n.doviWizardSwatchesSubtitle,
          ),
          const SizedBox(height: FiraSpacing.md),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: kDoviP5ReferenceSwatches.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: FiraSpacing.sm,
              crossAxisSpacing: FiraSpacing.sm,
              childAspectRatio: 0.92,
            ),
            itemBuilder: (context, index) {
              final swatch = kDoviP5ReferenceSwatches[index];
              final bgColor = Color(swatch.targetArgb);
              final onSwatch =
                  ThemeData.estimateBrightnessForColor(bgColor) ==
                      Brightness.dark
                  ? Colors.white
                  : const Color(0xFF141418);
              return Container(
                key: Key('dovi_wizard_swatch_${swatch.id.name}'),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(color: colors.hairlineBorder, width: 0.8),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Container(
                        color: bgColor,
                        padding: const EdgeInsets.all(6),
                        alignment: Alignment.bottomLeft,
                        child: Text(
                          swatch.targetHex,
                          style: textTheme.labelSmall?.copyWith(
                            color: onSwatch,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            fontSize: 10.5,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 5,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _swatchLabel(swatch.id),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (swatch.hasDistinctUnreshapedCast) ...[
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: Color(swatch.unreshapedArgb!),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    l10n.doviWizardUnreshapedCue(
                                      swatch.unreshapedHex!,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.labelSmall?.copyWith(
                                      fontSize: 9.5,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _LiveTelemetryCard extends StatelessWidget {
  const _LiveTelemetryCard({required this.telemetry, required this.l10n});

  final DoviP5LiveTelemetrySnapshot? telemetry;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final t = telemetry;
    final transferVal = [
      if ((t?.videoPrimaries ?? '').isNotEmpty) t!.videoPrimaries!,
      if ((t?.videoGamma ?? '').isNotEmpty) t!.videoGamma!,
    ].join(' / ');
    final framesVal = t == null
        ? '—'
        : '${t.estimatedFrameNumber ?? 0} / ${t.totalDroppedFrames}';

    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.monitor_heart_outlined,
            title: l10n.doviWizardTelemetryTitle,
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              FiraMetaTag(
                key: const Key('dovi_wizard_badge_container'),
                label: l10n.doviWizardBadgeContainerP5,
                tone: (t?.doviContainerDetected ?? false)
                    ? FiraMetaTagTone.success
                    : FiraMetaTagTone.neutral,
              ),
              FiraMetaTag(
                key: const Key('dovi_wizard_badge_rpu'),
                label: (t?.doviRpuActive ?? false)
                    ? l10n.doviWizardBadgeRpuActive
                    : l10n.doviWizardBadgeRpuInactive,
                tone: (t?.doviRpuActive ?? false)
                    ? FiraMetaTagTone.success
                    : FiraMetaTagTone.danger,
              ),
              if (t?.fallbackShaderActive ?? false)
                FiraMetaTag(
                  key: const Key('dovi_wizard_badge_shader'),
                  label: l10n.doviWizardBadgeShaderFallback,
                  tone: FiraMetaTagTone.accent,
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          _CapabilityGrid(
            rows: <_CapRow>[
              _CapRow(l10n.doviWizardMetricVo, t?.currentVo ?? '—', (t?.currentVo ?? '').isNotEmpty),
              _CapRow(l10n.doviWizardMetricHwdec, t?.hwdecCurrent ?? '—', (t?.hwdecCurrent ?? '').isNotEmpty),
              _CapRow(
                l10n.doviWizardMetricMatrix,
                t?.colorMatrix ?? '—',
                (t?.colorMatrix ?? '').toLowerCase() == 'dolbyvision',
              ),
              _CapRow(
                l10n.doviWizardMetricTransfer,
                transferVal.isNotEmpty ? transferVal : '—',
                transferVal.isNotEmpty,
              ),
              _CapRow(
                l10n.doviWizardMetricOutTransfer,
                t?.videoOutGamma ?? '—',
                (t?.videoOutGamma ?? '').isNotEmpty,
              ),
              _CapRow(
                l10n.doviWizardMetricSigPeak,
                t?.sigPeak != null ? t!.sigPeak!.toStringAsFixed(2) : '—',
                t?.sigPeak != null,
              ),
              _CapRow(l10n.doviWizardMetricPixFmt, t?.pixelFormat ?? '—', (t?.pixelFormat ?? '').isNotEmpty),
              _CapRow(
                l10n.doviWizardMetricFrames,
                framesVal,
                (t?.totalDroppedFrames ?? 0) == 0,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CapRow {
  const _CapRow(this.label, this.value, this.positive);

  final String label;
  final String value;
  final bool positive;
}

class _CapabilityGrid extends StatelessWidget {
  const _CapabilityGrid({required this.rows});

  final List<_CapRow> rows;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0)
            Divider(height: 12, thickness: 0.65, color: colors.hairlineBorder),
          Row(
            children: [
              Expanded(
                child: Text(
                  rows[i].label,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Flexible(
                child: Text(
                  rows[i].value,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    color: rows[i].positive
                        ? colors.onSurface
                        : colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
