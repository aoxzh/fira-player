// Live visual subtitle preview with interactive horizontal baseline guide
// and bitmap/image subtitle format guard (PGS / VobSub / DVB).

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'subtitle_style_sheet.dart';

/// Returns `true` when [track] is an image/bitmap-based subtitle track
/// (PGS / `hdmv_pgs_subtitle`, VobSub / `dvd_subtitle`, DVB / `dvb_subtitle`,
/// or Blu-ray `.sup`) whose glyphs are rendered as bitmaps rather than styled text.
bool isBitmapSubtitleTrack(SubtitleTrack? track) {
  if (track == null || track.id == 'no' || track.id == 'auto') return false;
  final codec = '${track.codec ?? ''} ${track.decoder ?? ''}'.toLowerCase();
  final titleAndId = '${track.title ?? ''} ${track.id}'.toLowerCase();

  if (codec.contains('hdmv_pgs_subtitle') ||
      codec.contains('pgs') ||
      codec.contains('dvd_subtitle') ||
      codec.contains('vobsub') ||
      codec.contains('dvb_subtitle') ||
      codec.contains('dvbsub') ||
      codec.contains('xsub') ||
      codec.contains('bitmap')) {
    return true;
  }

  if (titleAndId.endsWith('.sup') ||
      RegExp(r'\.(sup|idx)(?:\?|$)', caseSensitive: false).hasMatch(titleAndId)) {
    return true;
  }

  if (RegExp(r'(^|[\s\[\(\.\-_/])(pgs|vobsub|dvbsub|hdmv_pgs_subtitle|dvd_subtitle|dvb_subtitle)([\s\]\)\.\-_/]|$)',
          caseSensitive: false)
      .hasMatch(titleAndId)) {
    return true;
  }

  return false;
}

/// Returns a concise human-readable format tag (`PGS`, `VobSub`, `DVB`, or `Bitmap`)
/// for a detected bitmap subtitle track.
String bitmapSubtitleFormatLabel(SubtitleTrack? track) {
  if (track == null) return 'Bitmap';
  final combined =
      '${track.codec ?? ''} ${track.decoder ?? ''} ${track.title ?? ''} ${track.id}'
          .toLowerCase();
  if (combined.contains('pgs') || combined.contains('.sup')) return 'PGS';
  if (combined.contains('dvd_subtitle') ||
      combined.contains('vobsub') ||
      combined.contains('.idx')) {
    return 'VobSub';
  }
  if (combined.contains('dvb')) return 'DVB';
  return 'Bitmap';
}

/// Explicit, helpful notice shown in the subtitle style customizer and drawer
/// when the active track is a bitmap/image subtitle (PGS / VobSub / DVB).
class SubtitleBitmapFormatNotice extends StatelessWidget {
  const SubtitleBitmapFormatNotice({
    super.key,
    required this.track,
    this.compact = false,
  });

  final SubtitleTrack track;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    final format = bitmapSubtitleFormatLabel(track);

    final (String title, String body) = switch (locale.languageCode) {
      'zh' when isHant => (
        '目前為圖片字幕（$format）',
        '字體、字號、顏色、描邊與背景等文字樣式滑桿不會影響圖片字幕（僅垂直位置與時間偏移可能生效）。',
      ),
      'zh' => (
        '当前为图形/位图字幕（$format）',
        '字体、字号、颜色、描边与背景等文字样式滑块不会影响图形字幕（垂直位置与时间偏移仍可调整）。',
      ),
      'ja' => (
        '画像字幕（$format）を使用中',
        'フォント・サイズ・色・縁取り・背景などのテキスト設定は画像字幕には反映されません（位置と同期のみ有効）。',
      ),
      _ => (
        'Bitmap Subtitle Track ($format)',
        'Text-style sliders (font, size, color, outline, background) do not affect image-based $format subtitles.',
      ),
    };

    return Container(
      key: const Key('subtitle_bitmap_format_notice'),
      width: double.infinity,
      padding: EdgeInsets.all(compact ? FiraSpacing.sm : FiraSpacing.md),
      decoration: BoxDecoration(
        color: FiraPalette.darkFlameGold.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(
          color: FiraPalette.darkFlameGold.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.image_outlined,
            size: compact ? 18 : 20,
            color: FiraPalette.darkFlameGold,
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: compact ? 12.5 : 13,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12,
                    color: colors.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Interactive cinema preview box with a live horizontal baseline guide reacting
/// immediately to font size, scale, vertical position, outline/shadow, background,
/// and HDR luminance adjustments.
class SubtitleLivePreviewCard extends StatelessWidget {
  const SubtitleLivePreviewCard({
    super.key,
    required this.config,
    this.isBitmapSubtitle = false,
  });

  final SubtitleStyleConfig config;
  final bool isBitmapSubtitle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';

    final baselineLabel = switch (locale.languageCode) {
      'zh' when isHant => '基線 ${config.verticalPos}%',
      'zh' => '基线 ${config.verticalPos}%',
      'ja' => '基準線 ${config.verticalPos}%',
      _ => 'Baseline ${config.verticalPos}%',
    };

    // Scale preview text immediately with both fontSize and subScale.
    final effectiveSize = (config.fontSize * config.subScale).clamp(
      16.0,
      SubtitleStyleConfig.maxEffectiveFontSize,
    );
    final previewFontSize = (effectiveSize * 0.42).clamp(11.0, 30.0);

    // Map verticalPos (75..100%) linearly into the preview viewport (0.28..0.88 of height)
    // so both the baseline guide rule and the subtitle box move smoothly together.
    final posRatio = ((config.verticalPos.clamp(75, 100) - 75) / 25.0);
    const double viewportHeight = 136.0;
    final baselineTop = (viewportHeight * (0.30 + posRatio * 0.56)).clamp(
      36.0,
      viewportHeight - 16.0,
    );

    return Container(
      key: const Key('subtitle_style_preview_box'),
      height: viewportHeight,
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            FiraPalette.darkSurfaceVariant,
            FiraPalette.oledBackground,
          ],
        ),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(color: colors.outline),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Top-left live telemetry badges (Luminance + Size)
          Positioned(
            top: FiraSpacing.xs,
            left: FiraSpacing.sm,
            right: FiraSpacing.sm,
            child: Row(
              children: [
                _PreviewHudTag(
                  label: '${config.fontSize.round()}px · ${config.subScale.toStringAsFixed(2)}×',
                ),
                const SizedBox(width: FiraSpacing.xs),
                _PreviewHudTag(
                  label: 'HDR ${(config.luminance * 100).round()}%',
                  accent: config.luminance < 0.99
                      ? FiraPalette.darkFlameGold
                      : null,
                ),
                if (isBitmapSubtitle) ...[
                  const SizedBox(width: FiraSpacing.xs),
                  const _PreviewHudTag(
                    label: 'BITMAP',
                    accent: FiraPalette.darkFlameGold,
                  ),
                ],
              ],
            ),
          ),

          // Live horizontal baseline guide line moving with `verticalPos`
          Positioned(
            key: const Key('subtitle_style_baseline_guide'),
            left: 0,
            right: 0,
            top: baselineTop,
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    height: 1.25,
                    color: FiraPalette.darkCinemaCyan.withValues(alpha: 0.72),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.only(right: FiraSpacing.xs),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: FiraPalette.darkCinemaCyan.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(FiraRadius.tag),
                    border: Border.all(
                      color: FiraPalette.darkCinemaCyan.withValues(alpha: 0.6),
                      width: 0.75,
                    ),
                  ),
                  child: Text(
                    baselineLabel,
                    style: const TextStyle(
                      color: FiraPalette.darkCinemaCyan,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Live sample subtitle anchored directly above the baseline guide
          Positioned(
            left: FiraSpacing.md,
            right: FiraSpacing.md,
            bottom: (viewportHeight - baselineTop + 3).clamp(
              4.0,
              viewportHeight - 40.0,
            ),
            child: Center(
              child: Container(
                key: const Key('subtitle_style_preview_bg'),
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm,
                  vertical: FiraSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: FiraPalette.oledBackground.withValues(
                    alpha: config.bgOpacity,
                  ),
                  borderRadius: BorderRadius.circular(FiraRadius.xs),
                ),
                child: Text(
                  l10n.subtitlePreviewSample,
                  key: const Key('subtitle_style_preview_text'),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily:
                        config.fontFamily.isEmpty ? null : config.fontFamily,
                    fontSize: previewFontSize,
                    fontWeight:
                        config.bold ? FontWeight.w800 : FontWeight.w500,
                    color: config.effectiveTextColor,
                    shadows:
                        (config.outlineWidth <= 0 && config.shadowOffset <= 0)
                            ? null
                            : [
                                if (config.outlineWidth > 0) ...[
                                  Shadow(
                                    blurRadius: config.outlineWidth * 1.4,
                                    color: FiraPalette.oledBackground,
                                    offset: const Offset(0, 1),
                                  ),
                                  Shadow(
                                    blurRadius: config.outlineWidth,
                                    color: FiraPalette.oledBackground,
                                    offset: const Offset(1, 0),
                                  ),
                                  Shadow(
                                    blurRadius: config.outlineWidth,
                                    color: FiraPalette.oledBackground,
                                    offset: const Offset(-1, 0),
                                  ),
                                ],
                                if (config.shadowOffset > 0)
                                  Shadow(
                                    blurRadius: config.shadowOffset * 1.2,
                                    color: FiraPalette.oledBackground
                                        .withValues(alpha: 0.9),
                                    offset: Offset(
                                      config.shadowOffset,
                                      config.shadowOffset,
                                    ),
                                  ),
                              ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewHudTag extends StatelessWidget {
  const _PreviewHudTag({required this.label, this.accent});

  final String label;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final fg = accent ?? Colors.white70;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: FiraPalette.oledBackground.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(
          color: fg.withValues(alpha: 0.35),
          width: 0.75,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
