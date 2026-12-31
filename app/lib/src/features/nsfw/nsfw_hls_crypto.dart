// Compatibility shim re-exporting shared pure-Dart FIPS-197 AES-128-CBC
// decryption and HLS media playlist parsing from `features/downloads/`.

import '../downloads/web_hls_crypto.dart';

export '../downloads/web_hls_crypto.dart'
    show
        buildHlsAes128Iv,
        decryptAes128Cbc,
        encryptAes128Cbc,
        hasUnsupportedHlsEncryption,
        parseHlsMediaPlaylist,
        resolveHlsKeyUri,
        stripDisguisedTsHeader,
        tryDecodeDataKeyUri;

typedef SurfSaveHlsKeySpec = WebHlsKeySpec;
typedef SurfSaveHlsSegment = WebHlsSegment;
typedef SurfSaveHlsParsedPlaylist = WebHlsParsedPlaylist;
