// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// 纯 Flutter 轻量二维码生成器（ISO/IEC 18004 Byte Mode, EC Level L, Versions 1–10，零外部依赖）
// 与 `fira://` 影片分享弹窗（GAP-10b）：支持复制 `fira://item/<id>` / `fira://play?tmdb=<id>` 并扫码直达。

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../platform/fira_deep_link.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// 不可变二维二维码模块矩阵（`true` = 深色模块，`false` = 浅色模块）。
@immutable
class FiraQrMatrix {
  const FiraQrMatrix({
    required this.version,
    required this.size,
    required this.modules,
  });

  final int version;
  final int size;
  final List<bool> modules;

  bool isDark(int row, int col) {
    if (row < 0 || row >= size || col < 0 || col >= size) return false;
    return modules[row * size + col];
  }
}

/// Maximum UTF-8 byte payload supported by [FiraQrEncoder] (ISO/IEC 18004 V10-L).
const int kFiraQrMaxBytes = 271;

/// Raised by [FiraQrEncoder.encode] when a payload exceeds [kFiraQrMaxBytes].
class FiraQrCapacityException implements Exception {
  const FiraQrCapacityException(this.byteLength, [this.maxBytes = kFiraQrMaxBytes]);

  final int byteLength;
  final int maxBytes;

  @override
  String toString() =>
      'FiraQrCapacityException: payload ($byteLength bytes) exceeds QR V10-L capacity ($maxBytes bytes).';
}

/// 纯 Dart ISO/IEC 18004 二维码编码器（Byte 模式 · 纠错等级 L · Version 1–10，最大 271 字节）。
abstract final class FiraQrEncoder {
  // Version 1..10 EC Level L table:
  // (totalDataCw, ecCwPerBlock, group1Blocks, group1DataCw, group2Blocks, group2DataCw, alignmentCenters)
  static const List<(int, int, int, int, int, int, List<int>)> _versionTable = [
    (19, 7, 1, 19, 0, 0, []), // V1: 21x21, max 17 bytes
    (34, 10, 1, 34, 0, 0, [6, 18]), // V2: 25x25, max 32 bytes
    (55, 15, 1, 55, 0, 0, [6, 22]), // V3: 29x29, max 53 bytes
    (80, 20, 1, 80, 0, 0, [6, 26]), // V4: 33x33, max 78 bytes
    (108, 26, 1, 108, 0, 0, [6, 30]), // V5: 37x37, max 106 bytes
    (136, 18, 2, 68, 0, 0, [6, 34]), // V6: 41x41, max 134 bytes
    (156, 20, 2, 78, 0, 0, [6, 22, 38]), // V7: 45x45, max 154 bytes
    (194, 24, 2, 97, 0, 0, [6, 24, 42]), // V8: 49x49, max 192 bytes
    (232, 30, 2, 116, 0, 0, [6, 26, 46]), // V9: 53x53, max 230 bytes
    (274, 18, 2, 68, 2, 69, [6, 28, 50]), // V10: 57x57, max 271 bytes (16-bit len)
  ];

  /// Attempts to encode [input] into a [FiraQrMatrix], returning `null` if the
  /// UTF-8 byte length exceeds [kFiraQrMaxBytes] (never silently truncates).
  static FiraQrMatrix? tryEncode(String input) {
    final bytes = utf8.encode(input);
    if (bytes.length > kFiraQrMaxBytes) return null;
    return encode(input);
  }

  /// 将 UTF-8 字符串编码为标准可扫描的 [FiraQrMatrix]；超出 [kFiraQrMaxBytes] 时抛出 [FiraQrCapacityException]。
  static FiraQrMatrix encode(String input) {
    final bytes = utf8.encode(input);
    var version = 0;
    for (var v = 1; v <= _versionTable.length; v++) {
      final (dataCw, _, _, _, _, _, _) = _versionTable[v - 1];
      // ISO/IEC 18004 Table 3: Byte mode count indicator is 8 bits for V1-V9
      // (overhead = 12 bits -> max dataCw - 2 bytes) and 16 bits for V10+
      // (overhead = 20 bits -> max dataCw - 3 bytes).
      final maxBytesForVersion = v >= 10 ? dataCw - 3 : dataCw - 2;
      if (bytes.length <= maxBytesForVersion) {
        version = v;
        break;
      }
    }
    if (version == 0) {
      throw FiraQrCapacityException(bytes.length, kFiraQrMaxBytes);
    }

    final (
      dataCw,
      ecPerBlock,
      g1Blocks,
      g1DataCw,
      g2Blocks,
      g2DataCw,
      alignCenters,
    ) = _versionTable[version - 1];
    final size = 17 + version * 4;

    // 1. Build bit stream (Mode 0100 = Byte, 8/16-bit length, payload, terminator, pad bytes).
    final bits = <int>[];
    void appendBits(int value, int count) {
      for (var i = count - 1; i >= 0; i--) {
        bits.add((value >> i) & 1);
      }
    }

    appendBits(0x4, 4); // Byte mode
    appendBits(bytes.length, version >= 10 ? 16 : 8);
    for (final b in bytes) {
      appendBits(b, 8);
    }
    final maxDataBits = dataCw * 8;
    final terminatorLen = (maxDataBits - bits.length).clamp(0, 4);
    appendBits(0, terminatorLen);
    while (bits.length % 8 != 0) {
      bits.add(0);
    }

    final dataCodewords = <int>[];
    for (var i = 0; i < bits.length; i += 8) {
      var cw = 0;
      for (var j = 0; j < 8; j++) {
        cw = (cw << 1) | bits[i + j];
      }
      dataCodewords.add(cw);
    }
    var padToggle = true;
    while (dataCodewords.length < dataCw) {
      dataCodewords.add(padToggle ? 0xEC : 0x11);
      padToggle = !padToggle;
    }

    // 2. Split into EC blocks (supporting uneven group1/group2 blocks such as V10) & compute RS EC.
    final dataBlocks = <List<int>>[];
    final ecBlocks = <List<int>>[];
    var offset = 0;
    for (var b = 0; b < g1Blocks; b++) {
      final block = dataCodewords.sublist(offset, offset + g1DataCw);
      offset += g1DataCw;
      dataBlocks.add(block);
      ecBlocks.add(_rsCompute(block, ecPerBlock));
    }
    for (var b = 0; b < g2Blocks; b++) {
      final block = dataCodewords.sublist(offset, offset + g2DataCw);
      offset += g2DataCw;
      dataBlocks.add(block);
      ecBlocks.add(_rsCompute(block, ecPerBlock));
    }

    // 3. Interleave data & EC codewords.
    final finalCodewords = <int>[];
    final maxDataBlockLen = g2Blocks > 0 ? g2DataCw : g1DataCw;
    for (var i = 0; i < maxDataBlockLen; i++) {
      for (final block in dataBlocks) {
        if (i < block.length) {
          finalCodewords.add(block[i]);
        }
      }
    }
    for (var i = 0; i < ecPerBlock; i++) {
      for (final block in ecBlocks) {
        finalCodewords.add(block[i]);
      }
    }

    final finalBits = <int>[];
    for (final cw in finalCodewords) {
      for (var bit = 7; bit >= 0; bit--) {
        finalBits.add((cw >> bit) & 1);
      }
    }

    // 4. Construct function-pattern base matrix.
    final baseModules = List<bool>.filled(size * size, false);
    final isFunction = List<bool>.filled(size * size, false);

    void setFunc(int r, int c, bool dark) {
      if (r < 0 || r >= size || c < 0 || c >= size) return;
      baseModules[r * size + c] = dark;
      isFunction[r * size + c] = true;
    }

    void drawFinder(int top, int left) {
      for (var dr = -1; dr <= 7; dr++) {
        for (var dc = -1; dc <= 7; dc++) {
          final r = top + dr;
          final c = left + dc;
          if (r < 0 || r >= size || c < 0 || c >= size) continue;
          final inOuter = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
          final onBorder = dr == 0 || dr == 6 || dc == 0 || dc == 6;
          final inCenter = dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4;
          setFunc(r, c, inOuter && (onBorder || inCenter));
        }
      }
    }

    drawFinder(0, 0);
    drawFinder(0, size - 7);
    drawFinder(size - 7, 0);

    // Timing patterns
    for (var i = 8; i < size - 8; i++) {
      setFunc(6, i, i.isEven);
      setFunc(i, 6, i.isEven);
    }

    // Alignment patterns (V2..V10)
    for (final cy in alignCenters) {
      for (final cx in alignCenters) {
        final overlapsFinder =
            (cy <= 8 && cx <= 8) ||
            (cy <= 8 && cx >= size - 9) ||
            (cy >= size - 9 && cx <= 8);
        if (overlapsFinder) continue;
        for (var dr = -2; dr <= 2; dr++) {
          for (var dc = -2; dc <= 2; dc++) {
            final dist = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
            setFunc(cy + dr, cx + dc, dist != 1);
          }
        }
      }
    }

    // Reserve format info areas & dark module
    for (var i = 0; i <= 8; i++) {
      if (i != 6) {
        setFunc(8, i, false);
        setFunc(i, 8, false);
      }
    }
    for (var i = 0; i < 8; i++) {
      setFunc(8, size - 1 - i, false);
      setFunc(size - 1 - i, 8, false);
    }
    setFunc(size - 8, 8, true); // Dark module

    // Write 18-bit BCH(18, 6) Version Information for Versions 7..10.
    if (version >= 7) {
      var rem = version;
      for (var i = 0; i < 12; i++) {
        rem = (rem << 1) ^ (((rem >> 11) & 1) * 0x1F25);
      }
      final versionBits = (version << 12) | rem;
      for (var i = 0; i < 18; i++) {
        final bit = ((versionBits >> i) & 1) != 0;
        final a = size - 11 + (i % 3);
        final b = i ~/ 3;
        setFunc(b, a, bit); // Top-right 6x3 block
        setFunc(a, b, bit); // Bottom-left 3x6 block
      }
    }

    // 5. Place data bits in standard upward/downward zigzag columns.
    var bitIdx = 0;
    var upward = true;
    for (var col = size - 1; col >= 1; col -= 2) {
      if (col == 6) col--; // Skip vertical timing column
      for (var step = 0; step < size; step++) {
        final row = upward ? (size - 1 - step) : step;
        for (var dx = 0; dx < 2; dx++) {
          final c = col - dx;
          final idx = row * size + c;
          if (!isFunction[idx]) {
            final dark = bitIdx < finalBits.length && finalBits[bitIdx] == 1;
            baseModules[idx] = dark;
            bitIdx++;
          }
        }
      }
      upward = !upward;
    }

    // 6. Evaluate all 8 standard masks and pick the lowest penalty matrix.
    List<bool>? bestModules;
    var bestPenalty = 1 << 30;
    for (var mask = 0; mask < 8; mask++) {
      final candidate = List<bool>.of(baseModules);
      for (var r = 0; r < size; r++) {
        for (var c = 0; c < size; c++) {
          final idx = r * size + c;
          if (!isFunction[idx] && _maskCondition(mask, r, c)) {
            candidate[idx] = !candidate[idx];
          }
        }
      }
      _writeFormatBits(candidate, size, mask);
      final penalty = _evaluatePenalty(candidate, size);
      if (penalty < bestPenalty) {
        bestPenalty = penalty;
        bestModules = candidate;
      }
    }

    return FiraQrMatrix(
      version: version,
      size: size,
      modules: List<bool>.unmodifiable(bestModules ?? baseModules),
    );
  }

  static bool _maskCondition(int mask, int r, int c) => switch (mask) {
    0 => (r + c) % 2 == 0,
    1 => r % 2 == 0,
    2 => c % 3 == 0,
    3 => (r + c) % 3 == 0,
    4 => ((r ~/ 2) + (c ~/ 3)) % 2 == 0,
    5 => ((r * c) % 2) + ((r * c) % 3) == 0,
    6 => (((r * c) % 2) + ((r * c) % 3)) % 2 == 0,
    _ => (((r + c) % 2) + ((r * c) % 3)) % 2 == 0,
  };

  /// Writes BCH(15,5) format bits for EC Level L (01) + 3-bit [mask].
  static void _writeFormatBits(List<bool> modules, int size, int mask) {
    final data = (0x01 << 3) | (mask & 0x7); // EC Level L = 01
    var rem = data;
    for (var i = 0; i < 10; i++) {
      rem = (rem << 1) ^ (((rem >> 9) & 1) * 0x537);
    }
    final bits = ((data << 10) | rem) ^ 0x5412;

    bool bitAt(int i) => ((bits >> i) & 1) != 0;

    // Copy 1: around top-left finder
    for (var i = 0; i <= 5; i++) {
      modules[8 * size + i] = bitAt(14 - i);
    }
    modules[8 * size + 7] = bitAt(8);
    modules[8 * size + 8] = bitAt(7);
    modules[7 * size + 8] = bitAt(6);
    for (var i = 0; i <= 5; i++) {
      modules[(5 - i) * size + 8] = bitAt(5 - i);
    }

    // Copy 2: bottom-left & top-right
    for (var i = 0; i < 7; i++) {
      modules[(size - 1 - i) * size + 8] = bitAt(14 - i);
    }
    for (var i = 0; i < 8; i++) {
      modules[8 * size + (size - 8 + i)] = bitAt(7 - i);
    }
  }

  static int _evaluatePenalty(List<bool> m, int size) {
    var penalty = 0;
    // Rule 1: runs of 5+ identical modules in rows/cols
    for (var r = 0; r < size; r++) {
      var runColor = m[r * size];
      var runLen = 1;
      for (var c = 1; c < size; c++) {
        final cur = m[r * size + c];
        if (cur == runColor) {
          runLen++;
          if (runLen == 5) {
            penalty += 3;
          } else if (runLen > 5) {
            penalty++;
          }
        } else {
          runColor = cur;
          runLen = 1;
        }
      }
    }
    for (var c = 0; c < size; c++) {
      var runColor = m[c];
      var runLen = 1;
      for (var r = 1; r < size; r++) {
        final cur = m[r * size + c];
        if (cur == runColor) {
          runLen++;
          if (runLen == 5) {
            penalty += 3;
          } else if (runLen > 5) {
            penalty++;
          }
        } else {
          runColor = cur;
          runLen = 1;
        }
      }
    }
    // Rule 2: 2x2 blocks of same color
    for (var r = 0; r < size - 1; r++) {
      for (var c = 0; c < size - 1; c++) {
        final v = m[r * size + c];
        if (v == m[r * size + c + 1] &&
            v == m[(r + 1) * size + c] &&
            v == m[(r + 1) * size + c + 1]) {
          penalty += 3;
        }
      }
    }
    // Rule 4: dark/light balance
    var darkCount = 0;
    for (final v in m) {
      if (v) darkCount++;
    }
    final pct = (darkCount * 100) ~/ m.length;
    final k = ((pct - 50).abs()) ~/ 5;
    penalty += k * 10;
    return penalty;
  }

  static int _gfMul(int x, int y) {
    var z = 0;
    for (var i = 7; i >= 0; i--) {
      z = (z << 1) ^ ((z >> 7) * 0x11D);
      if (((y >> i) & 1) != 0) z ^= x;
    }
    return z;
  }

  static List<int> _rsGenerator(int degree) {
    var poly = <int>[1];
    var root = 1;
    for (var i = 0; i < degree; i++) {
      final next = List<int>.filled(poly.length + 1, 0);
      for (var j = 0; j < poly.length; j++) {
        next[j] ^= poly[j];
        next[j + 1] ^= _gfMul(poly[j], root);
      }
      poly = next;
      root = _gfMul(root, 2);
    }
    return poly;
  }

  static List<int> _rsCompute(List<int> data, int ecCount) {
    final gen = _rsGenerator(ecCount);
    final rem = List<int>.filled(ecCount, 0);
    for (final b in data) {
      final factor = b ^ rem.first;
      for (var i = 0; i < ecCount - 1; i++) {
        rem[i] = rem[i + 1] ^ _gfMul(gen[i + 1], factor);
      }
      rem[ecCount - 1] = _gfMul(gen[ecCount], factor);
    }
    return rem;
  }
}

/// 纯 Flutter 自绘高对比二维码视图（严格遵循 ISO/IEC 18004 4-module 纯白 `#FFFFFF` 静区）。
class FiraQrCodeView extends StatelessWidget {
  const FiraQrCodeView({
    super.key,
    required this.data,
    this.dimension = 204,
  });

  /// ISO/IEC 18004 standard minimum quiet zone width in modules.
  static const int quietZoneModules = 4;

  final String data;
  final double dimension;

  @override
  Widget build(BuildContext context) {
    final matrix = FiraQrEncoder.tryEncode(data);
    final colors = context.firaColors;
    if (matrix == null) {
      final locale = Localizations.localeOf(context);
      return Container(
        key: const Key('fira_qr_overflow_error'),
        width: dimension,
        height: dimension,
        padding: const EdgeInsets.all(FiraSpacing.md),
        decoration: BoxDecoration(
          color: colors.surfaceVariant,
          borderRadius: BorderRadius.circular(FiraRadius.card),
          border: Border.all(color: colors.warning, width: 0.75),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.qr_code_2_rounded,
              size: 32,
              color: colors.warning,
            ),
            const SizedBox(height: FiraSpacing.sm),
            Text(
              // TODO(l10n-051): migrate qrPayloadTooLongError to ARB
              deepLinkLocalized(
                locale,
                en: 'Link is too long for a QR code. Use Copy instead.',
                zhHans: '链接过长，无法生成二维码，请直接复制链接。',
                zhHant: '連結過長，無法產生 QR Code，請直接複製連結。',
                ja: 'リンクが長すぎて QR コードを生成できません。コピーを使用してください。',
              ),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurface,
                height: 1.35,
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      width: dimension,
      height: dimension,
      decoration: BoxDecoration(
        color: FiraPalette.lightSurface, // Pure #FFFFFF for maximum QR scanner contrast
        borderRadius: BorderRadius.circular(FiraRadius.card),
        border: Border.all(color: colors.hairlineBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        size: Size.square(dimension),
        painter: _FiraQrPainter(matrix: matrix),
      ),
    );
  }
}

class _FiraQrPainter extends CustomPainter {
  const _FiraQrPainter({required this.matrix});

  final FiraQrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    const quietZone = FiraQrCodeView.quietZoneModules;
    final totalModules = matrix.size + quietZone * 2;
    final moduleSize = size.shortestSide / totalModules;
    final offsetX = (size.width - moduleSize * totalModules) / 2;
    final offsetY = (size.height - moduleSize * totalModules) / 2;

    final bgPaint = Paint()
      ..color = FiraPalette.lightSurface
      ..style = PaintingStyle.fill;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final darkPaint = Paint()
      ..color = FiraPalette.oledBackground
      ..style = PaintingStyle.fill;

    for (var r = 0; r < matrix.size; r++) {
      for (var c = 0; c < matrix.size; c++) {
        if (!matrix.isDark(r, c)) continue;
        final rect = Rect.fromLTWH(
          offsetX + (c + quietZone) * moduleSize,
          offsetY + (r + quietZone) * moduleSize,
          moduleSize + 0.35,
          moduleSize + 0.35,
        );
        canvas.drawRect(rect, darkPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FiraQrPainter oldDelegate) =>
      oldDelegate.matrix != matrix;
}

/// 打开 `fira://` 深度链接与二维码分享面板。
Future<void> showMediaShareSheet(
  BuildContext context, {
  required FiraMediaItem item,
  int? tmdbIdOverride,
}) {
  final locale = Localizations.localeOf(context);
  final title = deepLinkLocalized(
    locale,
    en: 'Share & Deep Link',
    zhHans: '分享与深度链接',
    zhHant: '分享與深度連結',
    ja: '共有とディープリンク',
  );
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: title,
    builder: (_) => _MediaShareSheetBody(
      item: item,
      tmdbIdOverride: tmdbIdOverride,
    ),
  );
}

enum _ShareLinkMode { item, tmdbPlay }

class _MediaShareSheetBody extends StatefulWidget {
  const _MediaShareSheetBody({
    required this.item,
    this.tmdbIdOverride,
  });

  final FiraMediaItem item;
  final int? tmdbIdOverride;

  @override
  State<_MediaShareSheetBody> createState() => _MediaShareSheetBodyState();
}

class _MediaShareSheetBodyState extends State<_MediaShareSheetBody> {
  _ShareLinkMode _mode = _ShareLinkMode.item;
  bool _copied = false;

  int? get _tmdbId =>
      widget.tmdbIdOverride ?? extractTmdbIdFromMediaItem(widget.item);

  String get _activeUri {
    final tmdbId = _tmdbId;
    if (_mode == _ShareLinkMode.tmdbPlay && tmdbId != null && tmdbId > 0) {
      return buildFiraPlayTmdbDeepLink(tmdbId);
    }
    return buildFiraItemDeepLink(widget.item.id);
  }

  Future<void> _copyLink() async {
    final uri = _activeUri;
    await Clipboard.setData(ClipboardData(text: uri));
    if (!mounted) return;
    setState(() => _copied = true);
    final locale = Localizations.localeOf(context);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1600),
          content: Text(
            deepLinkLocalized(
              locale,
              en: 'Copied $uri',
              zhHans: '已复制 $uri',
              zhHant: '已複製 $uri',
              ja: '$uri をコピーしました',
            ),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context);
    final tmdbId = _tmdbId;
    final activeUri = _activeUri;

    final subtitleParts = <String>[
      if (widget.item.year != null) '${widget.item.year}',
      if (widget.item.resolutionBadge != null) widget.item.resolutionBadge!,
      if (widget.item.hdrBadge != null) widget.item.hdrBadge!,
    ];

    return SingleChildScrollView(
      key: const Key('media_share_sheet'),
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.xl,
        FiraSpacing.sm,
        FiraSpacing.xl,
        FiraSpacing.xl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.item.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (subtitleParts.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.xs),
            Text(
              subtitleParts.join(' · '),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (tmdbId != null && tmdbId > 0) ...[
            const SizedBox(height: FiraSpacing.md),
            SegmentedButton<_ShareLinkMode>(
              key: const Key('media_share_mode_segmented'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: _ShareLinkMode.item,
                  label: Text(
                    deepLinkLocalized(
                      locale,
                      en: 'Item Link',
                      zhHans: '片库链接',
                      zhHant: '片庫連結',
                      ja: '項目リンク',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ButtonSegment(
                  value: _ShareLinkMode.tmdbPlay,
                  label: Text(
                    deepLinkLocalized(
                      locale,
                      en: 'TMDB Play',
                      zhHans: 'TMDB 播放',
                      zhHant: 'TMDB 播放',
                      ja: 'TMDB 再生',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: (set) => setState(() {
                _mode = set.first;
                _copied = false;
              }),
            ),
          ],
          const SizedBox(height: FiraSpacing.lg),
          FiraQrCodeView(
            key: const Key('media_share_qr_view'),
            data: activeUri,
            dimension: 204,
          ),
          const SizedBox(height: FiraSpacing.sm),
          Text(
            deepLinkLocalized(
              locale,
              en: 'Scan with another device or paste in Fira Command Palette (Ctrl+K)',
              zhHans: '用另一台设备扫码，或在焰狮命令面板（Ctrl+K）粘贴直达',
              zhHant: '用另一台裝置掃碼，或在焰獅命令面板（Ctrl+K）貼上直達',
              ja: '別デバイスでスキャン、またはコマンドパレット（Ctrl+K）に貼り付け',
            ),
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: FiraSpacing.md),
          FiraSurfaceCard(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.link_rounded,
                  size: 18,
                  color: colors.accent,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: SelectableText(
                    activeUri,
                    key: const Key('media_share_uri_text'),
                    maxLines: 1,
                    style: textTheme.bodyMedium?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('media_share_copy_btn'),
              onPressed: _copyLink,
              icon: Icon(
                _copied ? Icons.check_rounded : Icons.copy_rounded,
                size: 18,
              ),
              label: Text(
                _copied
                    ? deepLinkLocalized(
                        locale,
                        en: 'Link Copied',
                        zhHans: '已复制链接',
                        zhHant: '已複製連結',
                        ja: 'リンクをコピーしました',
                      )
                    : deepLinkLocalized(
                        locale,
                        en: 'Copy fira:// Link',
                        zhHans: '复制 fira:// 链接',
                        zhHant: '複製 fira:// 連結',
                        ja: 'fira:// リンクをコピー',
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
