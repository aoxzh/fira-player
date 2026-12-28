// Clean-room MPL-2.0 libmpv `decoder-list` PGS capability prober and strict
// bitmap-vs-text subtitle rendering mutual-exclusion helper.
//
// Prevents silent blank subtitles on stripped `libmpv` builds that omit
// `pgssub` (`hdmv_pgs_subtitle`), and guarantees that `libmpv` native subtitle
// rendering and Flutter's custom text overlay are never enabled simultaneously.

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

/// Active subtitle rendering pipeline enforced by mutual exclusion.
enum FiraSubtitleRenderPipeline {
  /// No subtitle track active (or unsupported PGS track disabled).
  none,

  /// `libmpv` renders bitmap subtitles natively (`sub-visibility=yes`);
  /// Flutter text overlay MUST be disabled.
  mpvNativeBitmap,

  /// `libmpv` renders text/ASS subtitles via `libass` (`sub-visibility=yes`);
  /// Flutter text overlay MUST be disabled.
  mpvLibassText,

  /// Flutter renders styled text overlay; `libmpv` `sub-visibility` MUST be `no`.
  flutterCustomText,
}

/// Mutual-exclusion rendering decision for the currently selected subtitle track.
@immutable
class FiraSubtitleRenderDecision {
  const FiraSubtitleRenderDecision({
    required this.pipeline,
    required this.enableMpvSubVisibility,
    required this.enableFlutterTextOverlay,
    this.pgsUnsupportedWarning = false,
  }) : assert(
         !(enableMpvSubVisibility && enableFlutterTextOverlay),
         'libmpv native subtitle rendering and Flutter text overlay must be mutually exclusive.',
       );

  final FiraSubtitleRenderPipeline pipeline;
  final bool enableMpvSubVisibility;
  final bool enableFlutterTextOverlay;
  final bool pgsUnsupportedWarning;

  String get mpvSubVisibilityValue => enableMpvSubVisibility ? 'yes' : 'no';

  @override
  bool operator ==(Object other) =>
      other is FiraSubtitleRenderDecision &&
      other.pipeline == pipeline &&
      other.enableMpvSubVisibility == enableMpvSubVisibility &&
      other.enableFlutterTextOverlay == enableFlutterTextOverlay &&
      other.pgsUnsupportedWarning == pgsUnsupportedWarning;

  @override
  int get hashCode => Object.hash(
    pipeline,
    enableMpvSubVisibility,
    enableFlutterTextOverlay,
    pgsUnsupportedWarning,
  );
}

const Set<String> _kPgsDecoderTokens = {
  'pgssub',
  'hdmv_pgs_subtitle',
  'hdmv_pgs',
  'pgs',
};

const Set<String> _kBitmapSubtitleCodecs = {
  'hdmv_pgs_subtitle',
  'pgssub',
  'pgs',
  'dvd_subtitle',
  'dvdsub',
  'vobsub',
  'dvb_subtitle',
  'dvbsub',
  'xsub',
};

final RegExp _kPlainTextPgsRe = RegExp(
  r'(?:^|[\s,:;/()\[\]-])(?:pgssub|hdmv_pgs_subtitle|hdmv_pgs)(?:$|[\s,:;/()\[\]-])',
  caseSensitive: false,
);

/// Parses `libmpv`'s `decoder-list` property (JSON array or plain-text listing)
/// and returns `true` when an HDMV PGS subtitle decoder (`pgssub` /
/// `hdmv_pgs_subtitle`) is compiled into the active `libmpv` build.
bool hasPgsDecoderInList(String? rawDecoderList) {
  final raw = rawDecoderList?.trim() ?? '';
  if (raw.isEmpty) return false;

  if (raw.startsWith('[')) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final entry in decoded) {
          if (entry is Map) {
            final codec = (entry['codec']?.toString() ?? '').trim().toLowerCase();
            final driver =
                (entry['driver']?.toString() ?? '').trim().toLowerCase();
            final desc =
                (entry['description']?.toString() ?? '').trim().toLowerCase();
            if (_kPgsDecoderTokens.contains(codec) ||
                _kPgsDecoderTokens.contains(driver) ||
                codec.contains('hdmv_pgs') ||
                driver.contains('pgssub') ||
                desc.contains('hdmv presentation graphic stream')) {
              return true;
            }
          } else if (entry is String) {
            final token = entry.trim().toLowerCase();
            if (_kPgsDecoderTokens.contains(token) ||
                _kPlainTextPgsRe.hasMatch(token)) {
              return true;
            }
          }
        }
        return false;
      }
    } catch (_) {
      // Fall through to plain-text matching if malformed JSON.
    }
  }

  return _kPlainTextPgsRe.hasMatch(raw);
}

/// Extracts all recognized subtitle decoder names from `libmpv`'s `decoder-list`
/// for diagnostics and troubleshooting.
Set<String> extractSubtitleDecodersFromList(String? rawDecoderList) {
  final raw = rawDecoderList?.trim() ?? '';
  if (raw.isEmpty) return const {};
  final out = <String>{};

  if (raw.startsWith('[')) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final entry in decoded) {
          if (entry is! Map) continue;
          final codec = (entry['codec']?.toString() ?? '').trim().toLowerCase();
          final driver =
              (entry['driver']?.toString() ?? '').trim().toLowerCase();
          final desc =
              (entry['description']?.toString() ?? '').trim().toLowerCase();
          final looksLikeSub =
              codec.contains('sub') ||
              codec == 'ass' ||
              codec == 'ssa' ||
              codec == 'srt' ||
              codec == 'subrip' ||
              codec == 'webvtt' ||
              codec == 'mov_text' ||
              driver.contains('sub') ||
              desc.contains('subtitle');
          if (!looksLikeSub) continue;
          if (driver.isNotEmpty) out.add(driver);
          if (codec.isNotEmpty) out.add(codec);
        }
        return out;
      }
    } catch (_) {}
  }

  for (final line in raw.split(RegExp(r'[\r\n,]+'))) {
    final trimmed = line.trim().toLowerCase();
    if (trimmed.isEmpty) continue;
    if (_kPlainTextPgsRe.hasMatch(trimmed)) {
      out.add('pgssub');
    }
  }
  return out;
}

/// Returns `true` when [codec] or [filePathOrUri] identifies a Blu-ray HDMV PGS
/// bitmap subtitle track.
bool isPgsSubtitleTrack({
  String? codec,
  String? filePathOrUri,
  String? title,
}) {
  final c = (codec ?? '').trim().toLowerCase();
  if (_kPgsDecoderTokens.contains(c) || c.contains('hdmv_pgs')) {
    return true;
  }
  final path = (filePathOrUri ?? '').trim().toLowerCase();
  if (path.endsWith('.sup')) return true;
  final cleanPath = path.split('?').first;
  if (cleanPath.endsWith('.sup')) return true;
  final t = (title ?? '').trim().toLowerCase();
  if (c.isEmpty && RegExp(r'\bpgs\b').hasMatch(t)) {
    return true;
  }
  return false;
}

/// Returns `true` when [codec] or [filePathOrUri] identifies any image/bitmap
/// subtitle format (PGS, VobSub/DVD, DVB, XSUB).
bool isBitmapSubtitleTrack({
  String? codec,
  String? filePathOrUri,
}) {
  final c = (codec ?? '').trim().toLowerCase();
  if (_kBitmapSubtitleCodecs.contains(c) ||
      c.contains('hdmv_pgs') ||
      c.contains('dvd_sub') ||
      c.contains('dvb_sub') ||
      c.contains('vobsub')) {
    return true;
  }
  final cleanPath = (filePathOrUri ?? '').trim().toLowerCase().split('?').first;
  return cleanPath.endsWith('.sup') || cleanPath.endsWith('.idx');
}

/// Enforces strict mutual exclusion between bitmap and text subtitle renderers
/// and flags unsupported PGS tracks when `decoder-list` lacks `pgssub`.
FiraSubtitleRenderDecision resolveSubtitleRenderDecision({
  required bool hasSelectedSubtitle,
  String? codec,
  String? filePathOrUri,
  bool? isBitmapOverride,
  bool? isPgsOverride,
  bool? pgsDecoderAvailable,
  bool preferFlutterTextOverlay = false,
}) {
  if (!hasSelectedSubtitle) {
    return const FiraSubtitleRenderDecision(
      pipeline: FiraSubtitleRenderPipeline.none,
      enableMpvSubVisibility: false,
      enableFlutterTextOverlay: false,
    );
  }

  final isPgs =
      isPgsOverride ??
      isPgsSubtitleTrack(codec: codec, filePathOrUri: filePathOrUri);
  final isBitmap =
      isBitmapOverride ??
      (isPgs ||
          isBitmapSubtitleTrack(codec: codec, filePathOrUri: filePathOrUri));

  if (isPgs && pgsDecoderAvailable == false) {
    return const FiraSubtitleRenderDecision(
      pipeline: FiraSubtitleRenderPipeline.none,
      enableMpvSubVisibility: false,
      enableFlutterTextOverlay: false,
      pgsUnsupportedWarning: true,
    );
  }

  if (isBitmap) {
    return const FiraSubtitleRenderDecision(
      pipeline: FiraSubtitleRenderPipeline.mpvNativeBitmap,
      enableMpvSubVisibility: true,
      enableFlutterTextOverlay: false,
    );
  }

  if (preferFlutterTextOverlay) {
    return const FiraSubtitleRenderDecision(
      pipeline: FiraSubtitleRenderPipeline.flutterCustomText,
      enableMpvSubVisibility: false,
      enableFlutterTextOverlay: true,
    );
  }

  return const FiraSubtitleRenderDecision(
    pipeline: FiraSubtitleRenderPipeline.mpvLibassText,
    enableMpvSubVisibility: true,
    enableFlutterTextOverlay: false,
  );
}
