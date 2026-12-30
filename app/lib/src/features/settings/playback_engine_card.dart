// 设置页：4K HDR / 硬件解码 / libmpv 渲染与缓存引擎调优卡片。

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../player/device_memory_profile.dart';
import '../player/player_engine.dart';
import 'dovi_p5_self_check_wizard_page.dart';
import 'settings_card_primitives.dart';

/// Shared setting key for mobile cellular (non-Wi-Fi) streaming data warning
/// (default `true`; read/updated by both Settings and `VideoPlayerPage`).
const String kCellularWarnEnabledSettingKey = 'playback.cellular_warn_enabled';

/// Parses persisted `playback.cellular_warn_enabled` value (defaults to `true`).
bool parseCellularWarnEnabled(String? raw) {
  final normalized = raw?.trim().toLowerCase();
  if (normalized == 'false' || normalized == '0') return false;
  return true;
}

final cellularWarnEnabledProvider =
    NotifierProvider<CellularWarnEnabledNotifier, bool>(
      CellularWarnEnabledNotifier.new,
    );

class CellularWarnEnabledNotifier extends Notifier<bool> {
  bool _hydrated = false;

  @override
  bool build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(reload());
    }
    return true;
  }

  Future<void> reload() async {
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .getSetting(kCellularWarnEnabledSettingKey);
      if (!ref.mounted) return;
      state = parseCellularWarnEnabled(raw);
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            kCellularWarnEnabledSettingKey,
            enabled ? 'true' : 'false',
          );
    } catch (_) {}
  }
}

/// 判断当前播放引擎是否处于“最高硬件画质”默认基准配置。
bool isAtMaxHardwareQuality(PlayerEngineSettings s) =>
    s.hwdecMode == FiraHwdecMode.auto &&
    s.renderProfile == FiraRenderProfile.cinema &&
    s.hdrToneMapping == FiraHdrToneMapping.bt2446a &&
    s.hdrBrightnessPreset == FiraHdrBrightnessPreset.bright &&
    s.bufferSizeMb >= 128 &&
    s.enableLibass &&
    s.deband &&
    s.autoFrameRateMatching;

/// 构造当前画质引擎的精简摘要片段（如 `Cinema · HW Auto · BT.2446A · 128 MiB · AFR`）。
List<String> formatPlaybackQualitySummaryParts(
  PlayerEngineSettings s,
  AppLocalizations l10n,
) {
  final profile = switch (s.renderProfile) {
    FiraRenderProfile.cinema => 'Cinema',
    FiraRenderProfile.balanced => 'Balanced',
    FiraRenderProfile.smooth => 'Smooth',
  };
  final hwdec = switch (s.hwdecMode) {
    FiraHwdecMode.auto => 'HW Auto',
    FiraHwdecMode.gpuCopy => 'HW Copy',
    FiraHwdecMode.gpuDirect => 'HW Direct',
    FiraHwdecMode.software => 'SW Decode',
  };
  final hdr = switch (s.hdrToneMapping) {
    FiraHdrToneMapping.bt2446a => 'BT.2446a',
    FiraHdrToneMapping.spline => 'Spline',
    FiraHdrToneMapping.hable => 'Hable',
    FiraHdrToneMapping.reinhard => 'Reinhard',
    FiraHdrToneMapping.mobius => 'Mobius',
    FiraHdrToneMapping.passthrough => 'HDR Pass',
  };
  return [
    profile,
    hwdec,
    hdr,
    '${s.bufferSizeMb} MiB',
    if (s.autoFrameRateMatching) 'AFR',
  ];
}

/// Playback engine & picture-quality tuning card (persisted to SQLite `setting`).
class PlaybackEngineSettingsCard extends ConsumerStatefulWidget {
  const PlaybackEngineSettingsCard({
    super.key,
    this.initiallyExpandedAdvanced = false,
  });

  /// Whether the "Advanced Engine Tuning" section starts expanded.
  final bool initiallyExpandedAdvanced;

  @override
  ConsumerState<PlaybackEngineSettingsCard> createState() =>
      _PlaybackEngineSettingsCardState();
}

class _PlaybackEngineSettingsCardState
    extends ConsumerState<PlaybackEngineSettingsCard> {
  final TextEditingController _mpvConfCtrl = TextEditingController();
  bool _userEditedConf = false;
  String? _lastSyncedConf;

  @override
  void dispose() {
    _mpvConfCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isAndroid =
        (!kIsWeb && Platform.isAndroid) ||
        Theme.of(context).platform == TargetPlatform.android;
    final colors = context.firaColors;
    final settings = ref.watch(playerEngineSettingsProvider);
    final notifier = ref.read(playerEngineSettingsProvider.notifier);
    final deviceProfile = ref.watch(deviceProfileProvider);
    if (!_userEditedConf && _lastSyncedConf != settings.customMpvConf) {
      _mpvConfCtrl.text = settings.customMpvConf;
      _lastSyncedConf = settings.customMpvConf;
    }

    final locale = Localizations.localeOf(context);
    final atMaxQuality = isAtMaxHardwareQuality(settings);
    final summaryText = formatPlaybackQualitySummaryParts(
      settings,
      l10n,
    ).join(' · ');

    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.high_quality_rounded,
            tint: colors.cinemaCyan,
            title: l10n.engineCardTitle,
            subtitle: l10n.engineCardSubtitle,
            trailing: FiraMetaTag(
              label: atMaxQuality
                  ? _pickQualityLocale(
                      locale,
                      en: 'MAX QUALITY',
                      zhHans: '最高画质',
                      zhHant: '最高畫質',
                      ja: '最高画質',
                    )
                  : _pickQualityLocale(
                      locale,
                      en: 'CUSTOM',
                      zhHans: '自定义',
                      zhHant: '自訂',
                      ja: 'カスタム',
                    ),
              tone: atMaxQuality
                  ? FiraMetaTagTone.success
                  : FiraMetaTagTone.accent,
            ),
          ),
          const SizedBox(height: FiraSpacing.md),

          // Active Quality Summary Strip + 1-tap Restore Max Hardware Quality
          Container(
            key: const Key('playback_engine_quality_summary'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.sm + 2,
            ),
            decoration: BoxDecoration(
              color: colors.surfaceVariant.withValues(
                alpha: Theme.of(context).brightness == Brightness.dark
                    ? 0.65
                    : 0.72,
              ),
              borderRadius: BorderRadius.circular(FiraRadius.control),
              border: Border.all(
                color: atMaxQuality
                    ? colors.success.withValues(alpha: 0.30)
                    : colors.accent.withValues(alpha: 0.35),
                width: 0.85,
              ),
            ),
            child: Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.sm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      atMaxQuality
                          ? Icons.verified_rounded
                          : Icons.tune_rounded,
                      size: 16,
                      color: atMaxQuality ? colors.success : colors.accent,
                    ),
                    const SizedBox(width: FiraSpacing.xs + 2),
                    Flexible(
                      child: Text(
                        summaryText,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.15,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ),
                  ],
                ),
                if (!atMaxQuality)
                  FilledButton.tonalIcon(
                    key: const Key('playback_engine_restore_max_btn'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                    onPressed: () {
                      notifier.update(
                        settings.copyWith(
                          hwdecMode: FiraHwdecMode.auto,
                          renderProfile: FiraRenderProfile.cinema,
                          hdrToneMapping: FiraHdrToneMapping.bt2446a,
                          hdrBrightnessPreset: FiraHdrBrightnessPreset.bright,
                          bufferSizeMb: settings.bufferSizeMb < 128
                              ? 128
                              : settings.bufferSizeMb,
                          enableLibass: true,
                          deband: true,
                          autoFrameRateMatching: true,
                        ),
                      );
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        SnackBar(
                          content: Text(
                            _pickQualityLocale(
                              locale,
                              en: 'Restored Max Hardware Quality defaults',
                              zhHans: '已恢复最高硬件画质默认配置',
                              zhHant: '已還原最高硬體畫質預設組態',
                              ja: '最高ハードウェア画質の既定値に戻しました',
                            ),
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                    label: Text(
                      _pickQualityLocale(
                        locale,
                        en: 'Restore Max Hardware Quality',
                        zhHans: '恢复最高硬件画质',
                        zhHant: '還原最高硬體畫質',
                        ja: '最高ハードウェア画質に戻す',
                      ),
                    ),
                  ),
                if (deviceProfile.isConstrained || deviceProfile.isTv)
                  FiraMetaTag(
                    key: const Key('playback_engine_low_ram_profile_pill'),
                    label: () {
                      final base =
                          Localizations.of<AppLocalizations>(
                            context,
                            AppLocalizations,
                          )?.playerLowRamProfileBadge ??
                          'Low-RAM Adaptive Profile';
                      final summary = deviceProfile.formatCompactHardwareSummary();
                      return summary.isEmpty ? base : '$base · $summary';
                    }(),
                    tone: deviceProfile.isConstrained
                        ? FiraMetaTagTone.accent
                        : FiraMetaTagTone.neutral,
                  ),
              ],
            ),
          ),
          const SizedBox(height: FiraSpacing.md),

          // Primary playback settings (always visible): Render Profile, Language & Subtitles, Behavior
          Text(
            l10n.engineRenderProfileLabel,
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
              for (final profile in FiraRenderProfile.values)
                ChoiceChip(
                  label: Text(_renderProfileLabel(profile, l10n)),
                  selected: settings.renderProfile == profile,
                  onSelected: (_) => notifier.update(
                    settings.copyWith(renderProfile: profile),
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),

          Text(
            l10n.engineDemuxerCacheLabel,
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
              for (final mb in PlayerEngineSettings.bufferOptionsMb)
                ChoiceChip(
                  label: Text('$mb MB'),
                  selected: settings.bufferSizeMb == mb,
                  onSelected: (_) =>
                      notifier.update(settings.copyWith(bufferSizeMb: mb)),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),

          SwitchListTile(
            key: const Key('settings_dovi_p5_shader_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              Localizations.of<AppLocalizations>(
                    context,
                    AppLocalizations,
                  )?.playerDoviShaderFallback ??
                  'Experimental Dolby Vision P5 Static Shader',
            ),
            subtitle: Text(l10n.playerDoviShaderFallbackDesc),
            value: settings.enableDoviP5ShaderFallback,
            onChanged: (v) => notifier.update(
              settings.copyWith(enableDoviP5ShaderFallback: v),
            ),
          ),
          if (!kIsWeb && Platform.isWindows)
            SwitchListTile(
              key: const Key('settings_auto_windows_hdr_switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                _pickQualityLocale(
                  locale,
                  en: 'Auto-Enable Windows System HDR (Restore on Exit)',
                  zhHans: '播放 HDR 时自动开启 Windows 系统 HDR（退出恢复）',
                  zhHant: '播放 HDR 時自動開啟 Windows 系統 HDR（結束恢復）',
                  ja: 'HDR 再生時に Windows システム HDR を自動有効化（終了時に復元）',
                ),
              ),
              subtitle: Text(
                _pickQualityLocale(
                  locale,
                  en: 'Switches only the active monitor to HDR on Win10/Win11 24H2+ without touching ACM, and restores it when playback stops.',
                  zhHans: '仅在播放 HDR/杜比视界内容时切换当前显示器，兼容 Win11 24H2 ACM，退出或切换内核时自动恢复。',
                  zhHant: '僅在播放 HDR/杜比視界內容時切換目前顯示器，相容 Win11 24H2 ACM，結束或切換核心時自動恢復。',
                  ja: 'Win10/Win11 24H2+ で ACM に触れず現在のモニターのみ HDR に切り替え、終了時や切替時に元へ戻します。',
                ),
              ),
              value: settings.autoWindowsHdr,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(autoWindowsHdr: v)),
            ),
          const SizedBox(height: FiraSpacing.xs),
          const DoviP5SelfCheckSettingsRow(),
          const SizedBox(height: FiraSpacing.md),

          LayoutBuilder(
            key: const Key('settings_lang_dropdowns_layout'),
            builder: (context, constraints) {
              final audioDropdown = DropdownButtonFormField<FiraAudioLanguagePref>(
                key: const Key('settings_audio_lang_dropdown'),
                initialValue: settings.preferredAudioLanguage,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: l10n.enginePreferredAudioLang,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final pref in FiraAudioLanguagePref.values)
                    DropdownMenuItem(
                      value: pref,
                      child: Text(
                        pref.localizedLabel(l10n),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (pref) {
                  if (pref != null) {
                    notifier.update(
                      settings.copyWith(preferredAudioLanguage: pref),
                    );
                  }
                },
              );
              final subDropdown =
                  DropdownButtonFormField<FiraSubtitleLanguagePref>(
                    key: const Key('settings_sub_lang_dropdown'),
                    initialValue: settings.preferredSubtitleLanguage,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: l10n.enginePreferredSubLang,
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final pref in FiraSubtitleLanguagePref.values)
                        DropdownMenuItem(
                          value: pref,
                          child: Text(
                            pref.localizedLabel(l10n),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (pref) {
                      if (pref != null) {
                        notifier.update(
                          settings.copyWith(preferredSubtitleLanguage: pref),
                        );
                      }
                    },
                  );
              if (constraints.maxWidth < 480) {
                return Column(
                  key: const Key('settings_lang_dropdowns_stacked'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    audioDropdown,
                    const SizedBox(height: FiraSpacing.sm),
                    subDropdown,
                  ],
                );
              }
              return Row(
                key: const Key('settings_lang_dropdowns_row'),
                children: [
                  Expanded(child: audioDropdown),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(child: subDropdown),
                ],
              );
            },
          ),
          const SizedBox(height: FiraSpacing.xs),
          SwitchListTile(
            key: const Key('settings_auto_forced_sub_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.engineAutoForcedSubTitle),
            subtitle: Text(l10n.engineAutoForcedSubSubtitle),
            value: settings.autoSelectForcedSubtitles,
            onChanged: (v) => notifier.update(
              settings.copyWith(autoSelectForcedSubtitles: v),
            ),
          ),
          SwitchListTile(
            key: const Key('settings_prefer_sdh_sub_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.enginePreferSdhTitle),
            subtitle: Text(l10n.enginePreferSdhSubtitle),
            value: settings.preferSdhSubtitles,
            onChanged: (v) =>
                notifier.update(settings.copyWith(preferSdhSubtitles: v)),
          ),
          SwitchListTile(
            key: const Key('settings_remember_speed_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.engineRememberSpeedTitle),
            subtitle: Text(l10n.engineRememberSpeedSubtitle),
            value: settings.rememberSpeed,
            onChanged: (v) =>
                notifier.update(settings.copyWith(rememberSpeed: v)),
          ),
          SwitchListTile(
            key: const Key('settings_background_audio_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.engineBackgroundAudioTitle),
            subtitle: Text(l10n.engineBackgroundAudioSubtitle),
            value: settings.backgroundAudioPlayback,
            onChanged: (v) => notifier.update(
              settings.copyWith(backgroundAudioPlayback: v),
            ),
          ),
          SwitchListTile(
            key: const Key('settings_cellular_warn_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              _pickQualityLocale(
                locale,
                en: 'Warn Before Streaming on Cellular Data',
                zhHans: '移动蜂窝网络播放提醒',
                zhHant: '行動網路播放提醒',
                ja: 'モバイルデータ通信での再生前に確認',
              ),
            ),
            subtitle: Text(
              _pickQualityLocale(
                locale,
                en: 'Pause and confirm once per session before streaming remote media over mobile data.',
                zhHans: '在移动数据网络下播放远端/NAS 视频前弹窗确认（每次会话仅提醒一次）。',
                zhHant: '在行動數據網路下播放遠端/NAS 影片前彈窗確認（每次工作階段僅提醒一次）。',
                ja: 'モバイル回線でリモート/NAS動画を再生する前に確認ダイアログを表示します。',
              ),
            ),
            value: ref.watch(cellularWarnEnabledProvider),
            onChanged: (v) => ref
                .read(cellularWarnEnabledProvider.notifier)
                .setEnabled(v),
          ),
          if (isAndroid) ...[
            SwitchListTile(
              key: const Key('settings_afr_switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.engineAfrTitle),
              subtitle: Text(l10n.engineAfrSubtitle),
              value: settings.autoFrameRateMatching,
              onChanged: (v) => notifier.update(
                settings.copyWith(autoFrameRateMatching: v),
              ),
            ),
            if (settings.autoFrameRateMatching)
              Padding(
                padding: const EdgeInsets.only(left: FiraSpacing.lg),
                child: SwitchListTile(
                  key: const Key('settings_afr_non_seamless_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.engineAfrAllowNonSeamlessTitle),
                  subtitle: Text(l10n.engineAfrAllowNonSeamlessSubtitle),
                  value: settings.afrAllowNonSeamless,
                  onChanged: (v) => notifier.update(
                    settings.copyWith(afrAllowNonSeamless: v),
                  ),
                ),
              ),
          ],
          const SizedBox(height: FiraSpacing.sm),

          // Collapsible expert decoder / renderer / HDR / audio / mpv.conf tuning
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const Key('playback_engine_advanced_tile'),
              initiallyExpanded: widget.initiallyExpandedAdvanced,
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: FiraSpacing.sm),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              leading: Icon(
                Icons.tune_rounded,
                size: 19,
                color: colors.onSurfaceVariant,
              ),
              title: Text(
                l10n.engineAdvancedTuningTitle,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                l10n.engineAdvancedTuningSubtitle,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              children: [
                Text(
                  l10n.engineHwdecLabel,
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
                    for (final mode in FiraHwdecMode.values)
                      ChoiceChip(
                        label: Text(_hwdecLabel(mode, l10n)),
                        selected: settings.hwdecMode == mode,
                        onSelected: (_) =>
                            notifier.update(settings.copyWith(hwdecMode: mode)),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                Text(
                  l10n.enginePlaybackBackendLabel,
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
                    for (final backend in FiraPlaybackBackendMode.values)
                      ChoiceChip(
                        label: Text(_playbackBackendLabel(backend, l10n)),
                        selected: settings.playbackBackendMode == backend,
                        onSelected: (_) => notifier.update(
                          settings.copyWith(playbackBackendMode: backend),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  l10n.enginePlaybackBackendHint,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (!kIsWeb && Platform.isAndroid) ...[
                  const SizedBox(height: FiraSpacing.md),
                  Text(
                    l10n.engineAndroidRendererLabel,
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
                      for (final renderer in FiraAndroidVideoRenderer.values)
                        ChoiceChip(
                          label: Text(_androidRendererLabel(renderer, l10n)),
                          selected: settings.androidVideoRenderer == renderer,
                          onSelected: (_) => notifier.update(
                            settings.copyWith(androidVideoRenderer: renderer),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: FiraSpacing.md),
                Text(
                  l10n.engineHdrToneMappingLabel,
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
                    for (final tm in FiraHdrToneMapping.values)
                      ChoiceChip(
                        label: Text(_hdrToneMappingLabel(tm, l10n)),
                        selected: settings.hdrToneMapping == tm,
                        onSelected: (_) => notifier.update(
                          settings.copyWith(hdrToneMapping: tm),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                Text(
                  l10n.engineHdrBrightnessLabel,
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
                    for (final preset in FiraHdrBrightnessPreset.values)
                      ChoiceChip(
                        label: Text(_hdrBrightnessLabel(preset, l10n)),
                        selected: settings.hdrBrightnessPreset == preset,
                        onSelected: (_) => notifier.update(
                          settings.copyWith(hdrBrightnessPreset: preset),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.sm),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.engineLibassTitle),
                  subtitle: Text(
                    isAndroid
                        ? '${l10n.engineLibassSubtitle} (${l10n.engineLibassAndroidHint})'
                        : l10n.engineLibassSubtitle,
                  ),
                  value: settings.enableLibass,
                  onChanged: (v) =>
                      notifier.update(settings.copyWith(enableLibass: v)),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  l10n.enginePassthroughLabel,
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
                    for (final mode in FiraAudioPassthroughMode.values)
                      ChoiceChip(
                        label: Text(_audioPassthroughLabel(mode, l10n)),
                        selected: settings.effectiveAudioPassthroughMode == mode,
                        onSelected: (_) => notifier.update(
                          settings.copyWith(audioPassthroughMode: mode),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.engineDebandTitle),
                  subtitle: Text(l10n.engineDebandSubtitle),
                  value: settings.deband,
                  onChanged: (v) =>
                      notifier.update(settings.copyWith(deband: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.engineLoudnormTitle),
                  subtitle: Text(l10n.engineLoudnormSubtitle),
                  value: settings.audioLoudnorm,
                  onChanged: (v) =>
                      notifier.update(settings.copyWith(audioLoudnorm: v)),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  l10n.engineDeinterlaceLabel,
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
                    for (final mode in FiraDeinterlaceMode.values)
                      ChoiceChip(
                        label: Text(_deinterlaceLabel(mode, l10n)),
                        selected: settings.deinterlaceMode == mode,
                        onSelected: (_) => notifier.update(
                          settings.copyWith(deinterlaceMode: mode),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                Text(
                  l10n.engineCustomMpvLabel,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                TextField(
                  key: const Key('settings_custom_mpv_conf_input'),
                  controller: _mpvConfCtrl,
                  onChanged: (_) => _userEditedConf = true,
                  maxLines: 4,
                  minLines: 2,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                  ),
                  decoration: const InputDecoration(
                    hintText: '# e.g.\nsub-auto=all\naudio-channels=stereo',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    key: const Key('settings_custom_mpv_conf_save_btn'),
                    onPressed: () {
                      final parsed = parseCustomMpvConf(_mpvConfCtrl.text);
                      _userEditedConf = false;
                      _lastSyncedConf = _mpvConfCtrl.text;
                      notifier.update(
                        settings.copyWith(customMpvConf: _mpvConfCtrl.text),
                      );
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        SnackBar(
                          content: Text(
                            l10n.engineCustomMpvSaved(parsed.length),
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label: Text(l10n.engineCustomMpvApplyBtn),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _hwdecLabel(FiraHwdecMode mode, AppLocalizations l10n) =>
      switch (mode) {
        FiraHwdecMode.auto => l10n.engineHwdecAuto,
        FiraHwdecMode.gpuCopy => l10n.engineHwdecGpuCopy,
        FiraHwdecMode.gpuDirect => l10n.engineHwdecGpuDirect,
        FiraHwdecMode.software => l10n.engineHwdecSoftware,
      };

  static String _renderProfileLabel(
    FiraRenderProfile profile,
    AppLocalizations l10n,
  ) => switch (profile) {
    FiraRenderProfile.smooth => l10n.engineRenderSmooth,
    FiraRenderProfile.balanced => l10n.engineRenderBalanced,
    FiraRenderProfile.cinema => l10n.engineRenderCinema,
  };

  static String _playbackBackendLabel(
    FiraPlaybackBackendMode mode,
    AppLocalizations l10n,
  ) => switch (mode) {
    FiraPlaybackBackendMode.auto => l10n.enginePlaybackBackendAuto,
    FiraPlaybackBackendMode.nativeHdr => (!kIsWeb && Platform.isAndroid)
        ? l10n.enginePlaybackBackendNativeHdrAndroid
        : l10n.enginePlaybackBackendNativeHdrPc,
    FiraPlaybackBackendMode.libmpv => l10n.enginePlaybackBackendLibmpv,
  };

  static String _androidRendererLabel(
    FiraAndroidVideoRenderer renderer,
    AppLocalizations l10n,
  ) => switch (renderer) {
    FiraAndroidVideoRenderer.auto => l10n.engineAndroidRendererAuto,
    FiraAndroidVideoRenderer.gpuNext => 'gpu-next (Vulkan)',
    FiraAndroidVideoRenderer.gpu => 'gpu (OpenGL)',
    FiraAndroidVideoRenderer.mediacodecEmbed =>
      l10n.engineAndroidRendererMediacodec,
  };

  static String _hdrToneMappingLabel(
    FiraHdrToneMapping tm,
    AppLocalizations l10n,
  ) => switch (tm) {
    FiraHdrToneMapping.bt2446a => 'BT.2446A',
    FiraHdrToneMapping.spline => 'Spline',
    FiraHdrToneMapping.hable => 'Hable',
    FiraHdrToneMapping.reinhard => 'Reinhard',
    FiraHdrToneMapping.mobius => 'Mobius',
    FiraHdrToneMapping.passthrough => l10n.engineHdrPassthrough,
  };

  static String _hdrBrightnessLabel(
    FiraHdrBrightnessPreset p,
    AppLocalizations l10n,
  ) => switch (p) {
    FiraHdrBrightnessPreset.natural => l10n.engineHdrBrightNatural,
    FiraHdrBrightnessPreset.bright => l10n.engineHdrBrightBright,
    FiraHdrBrightnessPreset.vivid => l10n.engineHdrBrightVivid,
    FiraHdrBrightnessPreset.raw => l10n.engineHdrBrightRaw,
  };

  static String _audioPassthroughLabel(
    FiraAudioPassthroughMode m,
    AppLocalizations l10n,
  ) => switch (m) {
    FiraAudioPassthroughMode.off => l10n.enginePassthroughOff,
    FiraAudioPassthroughMode.all => l10n.enginePassthroughAll,
    FiraAudioPassthroughMode.dolbyOnly => l10n.enginePassthroughDolby,
    FiraAudioPassthroughMode.dtsOnly => l10n.enginePassthroughDts,
  };

  static String _pickQualityLocale(
    Locale locale, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) => switch (locale.languageCode.toLowerCase()) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };

  static String _deinterlaceLabel(
    FiraDeinterlaceMode mode,
    AppLocalizations l10n,
  ) => switch (mode) {
    FiraDeinterlaceMode.no => l10n.engineDeinterlaceOff,
    FiraDeinterlaceMode.auto => l10n.engineDeinterlaceAuto,
    FiraDeinterlaceMode.yes => l10n.engineDeinterlaceOn,
  };
}
