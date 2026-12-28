// Pure-Dart FIPS-197 AES-128-CBC decryption, HLS media playlist parsing
// (`#EXT-X-KEY`, `#EXT-X-MAP`, `#EXT-X-BYTERANGE`, `#EXT-X-MEDIA-SEQUENCE`),
// and disguised image-header stripping for MPEG-TS segments.
//
// Zero external dependencies; works identically on Windows, macOS, Linux,
// Android, and iOS.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'nsfw_surfsave_engine.dart';

/// Encryption metadata attached to an HLS media segment (`#EXT-X-KEY`).
class SurfSaveHlsKeySpec {
  const SurfSaveHlsKeySpec({
    required this.method,
    this.uri,
    this.ivHex,
  });

  /// Normalized uppercase method (`NONE` or `AES-128`).
  final String method;

  /// Resolved HTTP(S) or `data:` URI for the 16-byte AES-128 key.
  final String? uri;

  /// Optional explicit `IV=0x...` hex string from `#EXT-X-KEY`.
  final String? ivHex;

  bool get isAes128 => method == 'AES-128' && uri != null && uri!.isNotEmpty;
}

/// Single parsed entry (init segment or media segment) in an HLS media playlist.
class SurfSaveHlsSegment {
  const SurfSaveHlsSegment({
    required this.url,
    required this.sequenceNumber,
    this.byteRangeStart,
    this.byteRangeEnd,
    this.key,
    this.isInitSegment = false,
  });

  final String url;
  final int sequenceNumber;
  final int? byteRangeStart;
  final int? byteRangeEnd;
  final SurfSaveHlsKeySpec? key;
  final bool isInitSegment;

  String? get rangeHeader =>
      (byteRangeStart != null && byteRangeEnd != null)
      ? 'bytes=$byteRangeStart-$byteRangeEnd'
      : null;
}

/// Parsed HLS media playlist ready for concurrent download & decryption.
class SurfSaveHlsParsedPlaylist {
  const SurfSaveHlsParsedPlaylist({
    required this.mediaSequence,
    required this.segments,
  });

  final int mediaSequence;
  final List<SurfSaveHlsSegment> segments;
}

final RegExp _hlsAttrUriRe = RegExp(
  r'''(?:^|,)\s*URI\s*=\s*(?:"([^"]+)"|'([^']+)'|([^,\s]+))''',
  caseSensitive: false,
);
final RegExp _hlsAttrMethodRe = RegExp(
  r'(?:^|,)\s*METHOD\s*=\s*([A-Za-z0-9_-]+)',
  caseSensitive: false,
);
final RegExp _hlsAttrIvRe = RegExp(
  r'(?:^|,)\s*IV\s*=\s*(?:0x)?([0-9a-fA-F]+)',
  caseSensitive: false,
);
final RegExp _hlsAttrByteRangeRe = RegExp(
  r'''(?:^|,)\s*BYTERANGE\s*=\s*(?:"(\d+)(?:@(\d+))?"|'(\d+)(?:@(\d+))?'|(\d+)(?:@(\d+))?)''',
  caseSensitive: false,
);
final RegExp _hlsTagByteRangeRe = RegExp(
  r'^#EXT-X-BYTERANGE:\s*(\d+)(?:@(\d+))?',
  caseSensitive: false,
);
final RegExp _hlsMediaSeqRe = RegExp(
  r'^#EXT-X-MEDIA-SEQUENCE:\s*(\d+)',
  caseSensitive: false,
);

/// Returns true only for unsupported DRM / non-standard encryption schemes
/// (`SAMPLE-AES`, Widevine, FairPlay, or missing key URI). Standard HLS
/// `METHOD=NONE` and `METHOD=AES-128` (with `URI`) are supported.
bool hasUnsupportedHlsEncryption(String m3u8Content) {
  final lower = m3u8Content.toLowerCase();
  if (lower.contains('com.widevine') || lower.contains('com.apple.fps')) {
    return true;
  }
  for (final rawLine in m3u8Content.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (!line.toUpperCase().startsWith('#EXT-X-KEY:')) continue;
    final attrs = line.substring('#EXT-X-KEY:'.length);
    final method = _hlsAttrMethodRe.firstMatch(attrs)?.group(1)?.toUpperCase();
    if (method == null) return true;
    if (method == 'NONE') continue;
    if (method == 'AES-128') {
      final uriMatch = _hlsAttrUriRe.firstMatch(attrs);
      final rawUri =
          uriMatch?.group(1) ?? uriMatch?.group(2) ?? uriMatch?.group(3);
      if (rawUri == null || rawUri.trim().isEmpty) return true;
      continue;
    }
    return true;
  }
  return false;
}

/// Resolves an `#EXT-X-KEY` URI, preserving inline `data:` base64 key URIs
/// while resolving HTTP(S) relative paths against [baseUri].
String? resolveHlsKeyUri(String raw, Uri? baseUri) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.toLowerCase().startsWith('data:')) return trimmed;
  return SurfSaveMediaSniffer.normalizeCandidateUrl(trimmed, baseUri: baseUri);
}

/// Decodes a `data:` URI containing an inline 16-byte AES-128 key.
Uint8List? tryDecodeDataKeyUri(String uri) {
  final lower = uri.toLowerCase();
  if (!lower.startsWith('data:')) return null;
  final comma = uri.indexOf(',');
  if (comma < 0) return null;
  final meta = lower.substring(5, comma);
  final payload = uri.substring(comma + 1).trim();
  if (meta.contains(';base64')) {
    return Uint8List.fromList(base64Decode(payload));
  }
  return Uint8List.fromList(utf8.encode(Uri.decodeComponent(payload)));
}

/// Parses an HLS media playlist into ordered [SurfSaveHlsSegment] entries,
/// preserving `#EXT-X-MAP`, `#EXT-X-KEY` (AES-128), `#EXT-X-BYTERANGE`, and
/// `#EXT-X-MEDIA-SEQUENCE`.
SurfSaveHlsParsedPlaylist parseHlsMediaPlaylist(
  String m3u8Content,
  String playlistUrl,
) {
  final baseUri = Uri.tryParse(playlistUrl);
  final lines = m3u8Content.split(RegExp(r'\r?\n'));
  var mediaSeq = 0;
  for (final rawLine in lines) {
    final m = _hlsMediaSeqRe.firstMatch(rawLine.trim());
    if (m != null) {
      mediaSeq = int.tryParse(m.group(1)!) ?? 0;
      break;
    }
  }

  final out = <SurfSaveHlsSegment>[];
  var hasMediaSegment = false;
  var currentSeq = mediaSeq;
  SurfSaveHlsKeySpec? activeKey;
  int? pendingRangeLen;
  int? pendingRangeStart;
  final runningByteOffsetByUrl = <String, int>{};

  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final upper = line.toUpperCase();

    if (upper.startsWith('#EXT-X-KEY:')) {
      final attrs = line.substring('#EXT-X-KEY:'.length);
      final method =
          _hlsAttrMethodRe.firstMatch(attrs)?.group(1)?.toUpperCase() ?? '';
      if (method == 'NONE') {
        activeKey = null;
      } else if (method == 'AES-128') {
        final um = _hlsAttrUriRe.firstMatch(attrs);
        final rawUri = um?.group(1) ?? um?.group(2) ?? um?.group(3);
        final resolvedKey = rawUri != null
            ? resolveHlsKeyUri(rawUri, baseUri)
            : null;
        final ivHex = _hlsAttrIvRe.firstMatch(attrs)?.group(1);
        activeKey = SurfSaveHlsKeySpec(
          method: 'AES-128',
          uri: resolvedKey,
          ivHex: ivHex,
        );
      }
      continue;
    }

    if (upper.startsWith('#EXT-X-MAP:')) {
      final attrs = line.substring('#EXT-X-MAP:'.length);
      final um = _hlsAttrUriRe.firstMatch(attrs);
      final rawUri = um?.group(1) ?? um?.group(2) ?? um?.group(3);
      final resolved = rawUri != null
          ? SurfSaveMediaSniffer.normalizeCandidateUrl(rawUri, baseUri: baseUri)
          : null;
      if (resolved != null) {
        int? start;
        int? end;
        final br = _hlsAttrByteRangeRe.firstMatch(attrs);
        if (br != null) {
          final len = int.tryParse(
            br.group(1) ?? br.group(3) ?? br.group(5) ?? '',
          );
          final off =
              int.tryParse(br.group(2) ?? br.group(4) ?? br.group(6) ?? '') ??
              0;
          if (len != null && len > 0) {
            start = off;
            end = off + len - 1;
          }
        }
        out.add(
          SurfSaveHlsSegment(
            url: resolved,
            sequenceNumber: currentSeq,
            byteRangeStart: start,
            byteRangeEnd: end,
            isInitSegment: true,
          ),
        );
      }
      continue;
    }

    if (upper.startsWith('#EXT-X-BYTERANGE:')) {
      final m = _hlsTagByteRangeRe.firstMatch(line);
      if (m != null) {
        pendingRangeLen = int.tryParse(m.group(1)!);
        pendingRangeStart = m.group(2) != null
            ? int.tryParse(m.group(2)!)
            : null;
      }
      continue;
    }

    if (line.startsWith('#')) continue;

    final resolved = SurfSaveMediaSniffer.normalizeCandidateUrl(
      line,
      baseUri: baseUri,
    );
    if (resolved == null) {
      pendingRangeLen = null;
      pendingRangeStart = null;
      continue;
    }

    int? rangeStart;
    int? rangeEnd;
    if (pendingRangeLen != null && pendingRangeLen > 0) {
      final start = pendingRangeStart ?? (runningByteOffsetByUrl[resolved] ?? 0);
      rangeStart = start;
      rangeEnd = start + pendingRangeLen - 1;
      runningByteOffsetByUrl[resolved] = rangeEnd + 1;
    }
    pendingRangeLen = null;
    pendingRangeStart = null;

    out.add(
      SurfSaveHlsSegment(
        url: resolved,
        sequenceNumber: currentSeq,
        byteRangeStart: rangeStart,
        byteRangeEnd: rangeEnd,
        key: activeKey,
      ),
    );
    currentSeq++;
    hasMediaSegment = true;
  }

  return SurfSaveHlsParsedPlaylist(
    mediaSequence: mediaSeq,
    segments: hasMediaSegment ? out : const [],
  );
}

/// Computes the 16-byte AES-128-CBC Initialization Vector per RFC 8216 §5.2:
/// uses explicit [ivHex] when present, otherwise big-endian [sequenceNumber].
Uint8List buildHlsAes128Iv(String? ivHex, int sequenceNumber) {
  final iv = Uint8List(16);
  if (ivHex != null && ivHex.trim().isNotEmpty) {
    var clean = ivHex.trim();
    if (clean.startsWith('0x') || clean.startsWith('0X')) {
      clean = clean.substring(2);
    }
    if (clean.length > 32) {
      clean = clean.substring(clean.length - 32);
    }
    clean = clean.padLeft(32, '0');
    for (var i = 0; i < 16; i++) {
      iv[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return iv;
  }
  var seq = sequenceNumber;
  for (var i = 15; i >= 8 && seq > 0; i--) {
    iv[i] = seq & 0xff;
    seq >>= 8;
  }
  return iv;
}

/// Strips disguised image headers (PNG/JPEG/GIF/BMP/WebP/junk prefix) that
/// some HLS CDNs prepend before MPEG-TS (`0x47`, 188-byte packet stride).
/// Preserves native MPEG-TS, fMP4 (`ftyp`/`styp`/`moof`/`moov`/`sidx`/`mdat`),
/// and WebM EBML segments untouched.
Uint8List stripDisguisedTsHeader(Uint8List data) {
  if (data.length < 188) return data;
  // Already starts with MPEG-TS sync byte.
  if (data[0] == 0x47) return data;
  // Preserve ISO-BMFF / fMP4 boxes (`ftyp`, `styp`, `moof`, `moov`, `sidx`, `mdat`).
  if (data.length >= 8) {
    final b4 = data[4];
    final b5 = data[5];
    final b6 = data[6];
    final b7 = data[7];
    final isIsoBmff =
        (b4 == 0x66 && b5 == 0x74 && b6 == 0x79 && b7 == 0x70) || // ftyp
        (b4 == 0x73 && b5 == 0x74 && b6 == 0x79 && b7 == 0x70) || // styp
        (b4 == 0x6d && b5 == 0x6f && b6 == 0x6f && b7 == 0x66) || // moof
        (b4 == 0x6d && b5 == 0x6f && b6 == 0x6f && b7 == 0x76) || // moov
        (b4 == 0x73 && b5 == 0x69 && b6 == 0x64 && b7 == 0x78) || // sidx
        (b4 == 0x6d && b5 == 0x64 && b6 == 0x61 && b7 == 0x74); // mdat
    if (isIsoBmff) return data;
  }
  // Preserve WebM / Matroska EBML header.
  if (data[0] == 0x1a && data[1] == 0x45 && data[2] == 0xdf && data[3] == 0xa3) {
    return data;
  }

  final isKnownFakeImage =
      // PNG: 89 50 4E 47
      (data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4e && data[3] == 0x47) ||
      // JPEG: FF D8 FF
      (data[0] == 0xff && data[1] == 0xd8 && data[2] == 0xff) ||
      // GIF8
      (data[0] == 0x47 && data[1] == 0x49 && data[2] == 0x46 && data[3] == 0x38) ||
      // BMP: BM
      (data[0] == 0x42 && data[1] == 0x4d) ||
      // RIFF (WebP)
      (data[0] == 0x52 && data[1] == 0x49 && data[2] == 0x46 && data[3] == 0x46);

  final scanLimit = math.min(data.length - 189, isKnownFakeImage ? 8192 : 2048);
  if (scanLimit <= 0) return data;

  for (var i = 1; i <= scanLimit; i++) {
    if (data[i] != 0x47 || data[i + 188] != 0x47) continue;
    if (i + 376 < data.length && data[i + 376] != 0x47) continue;
    return Uint8List.sublistView(data, i);
  }
  return data;
}

/// Pure-Dart FIPS-197 AES-128-CBC decryption with PKCS#7 unpadding.
Uint8List decryptAes128Cbc(Uint8List ciphertext, Uint8List key, Uint8List iv) {
  if (key.length != 16) {
    throw ArgumentError.value(key.length, 'key', 'AES-128 key must be 16 bytes');
  }
  if (iv.length != 16) {
    throw ArgumentError.value(iv.length, 'iv', 'AES-128 IV must be 16 bytes');
  }
  if (ciphertext.isEmpty) return Uint8List(0);
  if (ciphertext.length % 16 != 0) {
    throw ArgumentError(
      'AES-128-CBC ciphertext length (${ciphertext.length}) is not a multiple of 16',
    );
  }

  final roundKeys = _expandKey128(key);
  final out = Uint8List(ciphertext.length);
  final block = Uint8List(16);
  var prevOffset = -1;

  for (var off = 0; off < ciphertext.length; off += 16) {
    for (var i = 0; i < 16; i++) {
      block[i] = ciphertext[off + i];
    }
    _invCipher128(block, roundKeys);
    if (prevOffset < 0) {
      for (var i = 0; i < 16; i++) {
        out[off + i] = block[i] ^ iv[i];
      }
    } else {
      for (var i = 0; i < 16; i++) {
        out[off + i] = block[i] ^ ciphertext[prevOffset + i];
      }
    }
    prevOffset = off;
  }

  // Strip valid PKCS#7 padding (1..16 bytes).
  final pad = out[out.length - 1];
  if (pad >= 1 && pad <= 16 && pad <= out.length) {
    var validPad = true;
    for (var i = out.length - pad; i < out.length; i++) {
      if (out[i] != pad) {
        validPad = false;
        break;
      }
    }
    if (validPad) {
      return Uint8List.sublistView(out, 0, out.length - pad);
    }
  }
  return out;
}

/// Pure-Dart FIPS-197 AES-128-CBC encryption with PKCS#7 padding (used in unit tests).
Uint8List encryptAes128Cbc(Uint8List plaintext, Uint8List key, Uint8List iv) {
  if (key.length != 16 || iv.length != 16) {
    throw ArgumentError('AES-128 key and IV must be 16 bytes');
  }
  final padLen = 16 - (plaintext.length % 16);
  final padded = Uint8List(plaintext.length + padLen);
  padded.setAll(0, plaintext);
  for (var i = plaintext.length; i < padded.length; i++) {
    padded[i] = padLen;
  }

  final roundKeys = _expandKey128(key);
  final out = Uint8List(padded.length);
  final block = Uint8List(16);

  for (var off = 0; off < padded.length; off += 16) {
    for (var i = 0; i < 16; i++) {
      block[i] = padded[off + i] ^ (off == 0 ? iv[i] : out[off - 16 + i]);
    }
    _cipher128(block, roundKeys);
    for (var i = 0; i < 16; i++) {
      out[off + i] = block[i];
    }
  }
  return out;
}

// ---- FIPS-197 AES-128 tables & block primitives ----

const List<int> _sbox = <int>[
  0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
  0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
  0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
  0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
  0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
  0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
  0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
  0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
  0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
  0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
  0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
  0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
  0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
  0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
  0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
  0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
];

const List<int> _invSbox = <int>[
  0x52, 0x09, 0x6a, 0xd5, 0x30, 0x36, 0xa5, 0x38, 0xbf, 0x40, 0xa3, 0x9e, 0x81, 0xf3, 0xd7, 0xfb,
  0x7c, 0xe3, 0x39, 0x82, 0x9b, 0x2f, 0xff, 0x87, 0x34, 0x8e, 0x43, 0x44, 0xc4, 0xde, 0xe9, 0xcb,
  0x54, 0x7b, 0x94, 0x32, 0xa6, 0xc2, 0x23, 0x3d, 0xee, 0x4c, 0x95, 0x0b, 0x42, 0xfa, 0xc3, 0x4e,
  0x08, 0x2e, 0xa1, 0x66, 0x28, 0xd9, 0x24, 0xb2, 0x76, 0x5b, 0xa2, 0x49, 0x6d, 0x8b, 0xd1, 0x25,
  0x72, 0xf8, 0xf6, 0x64, 0x86, 0x68, 0x98, 0x16, 0xd4, 0xa4, 0x5c, 0xcc, 0x5d, 0x65, 0xb6, 0x92,
  0x6c, 0x70, 0x48, 0x50, 0xfd, 0xed, 0xb9, 0xda, 0x5e, 0x15, 0x46, 0x57, 0xa7, 0x8d, 0x9d, 0x84,
  0x90, 0xd8, 0xab, 0x00, 0x8c, 0xbc, 0xd3, 0x0a, 0xf7, 0xe4, 0x58, 0x05, 0xb8, 0xb3, 0x45, 0x06,
  0xd0, 0x2c, 0x1e, 0x8f, 0xca, 0x3f, 0x0f, 0x02, 0xc1, 0xaf, 0xbd, 0x03, 0x01, 0x13, 0x8a, 0x6b,
  0x3a, 0x91, 0x11, 0x41, 0x4f, 0x67, 0xdc, 0xea, 0x97, 0xf2, 0xcf, 0xce, 0xf0, 0xb4, 0xe6, 0x73,
  0x96, 0xac, 0x74, 0x22, 0xe7, 0xad, 0x35, 0x85, 0xe2, 0xf9, 0x37, 0xe8, 0x1c, 0x75, 0xdf, 0x6e,
  0x47, 0xf1, 0x1a, 0x71, 0x1d, 0x29, 0xc5, 0x89, 0x6f, 0xb7, 0x62, 0x0e, 0xaa, 0x18, 0xbe, 0x1b,
  0xfc, 0x56, 0x3e, 0x4b, 0xc6, 0xd2, 0x79, 0x20, 0x9a, 0xdb, 0xc0, 0xfe, 0x78, 0xcd, 0x5a, 0xf4,
  0x1f, 0xdd, 0xa8, 0x33, 0x88, 0x07, 0xc7, 0x31, 0xb1, 0x12, 0x10, 0x59, 0x27, 0x80, 0xec, 0x5f,
  0x60, 0x51, 0x7f, 0xa9, 0x19, 0xb5, 0x4a, 0x0d, 0x2d, 0xe5, 0x7a, 0x9f, 0x93, 0xc9, 0x9c, 0xef,
  0xa0, 0xe0, 0x3b, 0x4d, 0xae, 0x2a, 0xf5, 0xb0, 0xc8, 0xeb, 0xbb, 0x3c, 0x83, 0x53, 0x99, 0x61,
  0x17, 0x2b, 0x04, 0x7e, 0xba, 0x77, 0xd6, 0x26, 0xe1, 0x69, 0x14, 0x63, 0x55, 0x21, 0x0c, 0x7d,
];

const List<int> _rcon = <int>[
  0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36,
];

Uint8List _expandKey128(Uint8List key) {
  final w = Uint8List(176);
  w.setAll(0, key);
  var i = 16;
  var rconIdx = 1;
  while (i < 176) {
    var t0 = w[i - 4];
    var t1 = w[i - 3];
    var t2 = w[i - 2];
    var t3 = w[i - 1];
    if (i % 16 == 0) {
      final tmp = t0;
      t0 = _sbox[t1] ^ _rcon[rconIdx++];
      t1 = _sbox[t2];
      t2 = _sbox[t3];
      t3 = _sbox[tmp];
    }
    w[i] = w[i - 16] ^ t0;
    w[i + 1] = w[i - 15] ^ t1;
    w[i + 2] = w[i - 14] ^ t2;
    w[i + 3] = w[i - 13] ^ t3;
    i += 4;
  }
  return w;
}

int _xtime(int x) => ((x << 1) ^ (((x >> 7) & 1) * 0x1b)) & 0xff;

int _gfMul(int a, int b) {
  var res = 0;
  var aa = a;
  var bb = b;
  for (var i = 0; i < 8; i++) {
    if ((bb & 1) != 0) res ^= aa;
    aa = _xtime(aa);
    bb >>= 1;
  }
  return res;
}

void _addRoundKey(Uint8List s, Uint8List rk, int round) {
  final off = round * 16;
  for (var i = 0; i < 16; i++) {
    s[i] ^= rk[off + i];
  }
}

void _cipher128(Uint8List s, Uint8List rk) {
  _addRoundKey(s, rk, 0);
  for (var round = 1; round <= 10; round++) {
    for (var i = 0; i < 16; i++) {
      s[i] = _sbox[s[i]];
    }
    // ShiftRows (column-major state)
    var t = s[1];
    s[1] = s[5];
    s[5] = s[9];
    s[9] = s[13];
    s[13] = t;
    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;
    t = s[15];
    s[15] = s[11];
    s[11] = s[7];
    s[7] = s[3];
    s[3] = t;

    if (round < 10) {
      for (var c = 0; c < 4; c++) {
        final i = c * 4;
        final a0 = s[i], a1 = s[i + 1], a2 = s[i + 2], a3 = s[i + 3];
        final x = a0 ^ a1 ^ a2 ^ a3;
        s[i] ^= x ^ _xtime(a0 ^ a1);
        s[i + 1] ^= x ^ _xtime(a1 ^ a2);
        s[i + 2] ^= x ^ _xtime(a2 ^ a3);
        s[i + 3] ^= x ^ _xtime(a3 ^ a0);
      }
    }
    _addRoundKey(s, rk, round);
  }
}

void _invCipher128(Uint8List s, Uint8List rk) {
  _addRoundKey(s, rk, 10);
  for (var round = 9; round >= 0; round--) {
    // InvShiftRows (column-major state)
    var t = s[13];
    s[13] = s[9];
    s[9] = s[5];
    s[5] = s[1];
    s[1] = t;
    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;
    t = s[3];
    s[3] = s[7];
    s[7] = s[11];
    s[11] = s[15];
    s[15] = t;

    for (var i = 0; i < 16; i++) {
      s[i] = _invSbox[s[i]];
    }
    _addRoundKey(s, rk, round);

    if (round > 0) {
      for (var c = 0; c < 4; c++) {
        final i = c * 4;
        final a0 = s[i], a1 = s[i + 1], a2 = s[i + 2], a3 = s[i + 3];
        s[i] = _gfMul(a0, 0x0e) ^ _gfMul(a1, 0x0b) ^ _gfMul(a2, 0x0d) ^ _gfMul(a3, 0x09);
        s[i + 1] = _gfMul(a0, 0x09) ^ _gfMul(a1, 0x0e) ^ _gfMul(a2, 0x0b) ^ _gfMul(a3, 0x0d);
        s[i + 2] = _gfMul(a0, 0x0d) ^ _gfMul(a1, 0x09) ^ _gfMul(a2, 0x0e) ^ _gfMul(a3, 0x0b);
        s[i + 3] = _gfMul(a0, 0x0b) ^ _gfMul(a1, 0x0d) ^ _gfMul(a2, 0x09) ^ _gfMul(a3, 0x0e);
      }
    }
  }
}
