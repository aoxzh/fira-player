#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Shared Android LGPL libmpv & APK verification script used by GitHub Actions
# (reusable-android-lgpl-mpv.yml, release.yml) and local release verification.
#
# Modes:
#   --mode dist   Verify dist/android-lgpl-mpv artifacts, BD-J JARs, libdovi.a,
#                 manifest, LGPL compliance, and DoVi RPU ELF symbols.
#   --mode libmpv Verify a staged libmpv.so + companion manifest (and optional libdovi.a).
#   --mode apk    Verify a built Android release APK: required JNI libs & assets,
#                 bundled libmpv.so LGPL + DoVi RPU + manifest verification,
#                 and apksigner v1/v2/v3 + non-debug tag signing checks.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=tools/android-mpv/common.sh
source "$SCRIPT_DIR/common.sh"

MODE=""
DIST_DIR=""
LIBMPV_PATH=""
MANIFEST_FILE=""
LIBDOVI_ARCHIVE=""
APK_PATH=""
IS_RELEASE="false"
SDK_ROOT_OPT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
SKIP_BDJ_CHECK=0
SKIP_APKSIGNER=0

usage() {
  cat <<'EOF'
Usage: tools/android-mpv/verify-apk-bundle.sh --mode <dist|libmpv|apk> [options]

Options:
  --mode <dist|libmpv|apk>      Verification mode (required)
  --dist-dir <dir>              Built android-lgpl-mpv output directory (for --mode dist)
  --libbluray-version <ver>     Expected libbluray JAR version (default: 1.5.1)
  --skip-bdj-jars               Skip checking BD-J JARs/tarball (for --mode dist)
  --libmpv <path>               Path to libmpv.so (for --mode libmpv)
  --manifest <path>             Path to fira-dovi-capability-manifest.json (for --mode libmpv)
  --libdovi-archive <path>      Optional path to static libdovi.a for archive symbol probe
  --apk <path>                  Path to built Android APK (for --mode apk)
  --is-release <true|false>     Fail if APK is signed with Android Debug key (default: false)
  --android-sdk-root <dir>      Android SDK root containing build-tools/*/apksigner
  --skip-apksigner              Skip apksigner verification (for local unsigned testing)
  -h, --help                    Show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --mode)
      MODE="${2:?missing value for --mode}"
      shift 2
      ;;
    --dist-dir)
      DIST_DIR="${2:?missing value for --dist-dir}"
      shift 2
      ;;
    --libbluray-version)
      LIBBLURAY_VERSION="${2:?missing value for --libbluray-version}"
      shift 2
      ;;
    --skip-bdj-jars)
      SKIP_BDJ_CHECK=1
      shift
      ;;
    --libmpv)
      LIBMPV_PATH="${2:?missing value for --libmpv}"
      shift 2
      ;;
    --manifest)
      MANIFEST_FILE="${2:?missing value for --manifest}"
      shift 2
      ;;
    --libdovi-archive)
      LIBDOVI_ARCHIVE="${2:?missing value for --libdovi-archive}"
      shift 2
      ;;
    --apk)
      APK_PATH="${2:?missing value for --apk}"
      shift 2
      ;;
    --is-release)
      IS_RELEASE="${2:?missing value for --is-release}"
      shift 2
      ;;
    --android-sdk-root)
      SDK_ROOT_OPT="${2:?missing value for --android-sdk-root}"
      shift 2
      ;;
    --skip-apksigner)
      SKIP_APKSIGNER=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      log_err "Unknown option: $1"
      usage >&2
      exit 2
      ;;
  esac
done

verify_libmpv_triple() {
  local mpv="$1" manifest="$2" archive="${3:-}"
  resolve_python

  if command -v pwsh >/dev/null 2>&1; then
    pwsh -NoProfile -File "$TOOLS_DIR/check-lgpl-mpv.ps1" -BinaryPath "$mpv" -RequireBluray
  else
    log_warn "'pwsh' not installed; skipping check-lgpl-mpv.ps1 (LGPL + Blu-ray checks still enforced by verify-only & probe-libmpv-dovi.py)."
  fi

  bash "$TOOLS_DIR/build-android-lgpl-mpv.sh" \
    --verify-only "$mpv" \
    --require-dovi-rpu \
    --manifest "$manifest"

  local probe_args=(
    "$TOOLS_DIR/probe-libmpv-dovi.py"
    --binary "$mpv"
    --require-lgpl
    --require-pl-dovi
    --require-libdovi
    --require-ffmpeg-dovi
  )
  if [ -n "$archive" ]; then
    probe_args+=(--archive "$archive")
  fi
  "$PYTHON_BIN" "${probe_args[@]}"
}

case "$MODE" in
  dist)
    [ -n "$DIST_DIR" ] || die "--mode dist requires --dist-dir <dir>"
    mpv="$DIST_DIR/arm64-v8a/libmpv.so"
    helper="$DIST_DIR/arm64-v8a/libmediakitandroidhelper.so"
    manifest_json="$DIST_DIR/fira-dovi-capability-manifest.json"
    manifest_txt="$DIST_DIR/fira-dovi-capability-manifest.txt"
    bundle_tar="$DIST_DIR/fira-libmpv-android-lgpl-bluray-arm64-v8a.tar.gz"
    sums_txt="$DIST_DIR/SHA256SUMS.txt"

    for req in "$mpv" "$helper" "$manifest_json" "$manifest_txt" "$bundle_tar" "$sums_txt"; do
      test -s "$req" || die "Missing or empty build artifact: $req"
    done
    if [ "$SKIP_BDJ_CHECK" != "1" ]; then
      for req in \
        "$DIST_DIR/bdj/libbluray-j2se-${LIBBLURAY_VERSION}.jar" \
        "$DIST_DIR/bdj/libbluray-awt-j2se-${LIBBLURAY_VERSION}.jar" \
        "$DIST_DIR/fira-bdj-jars-android-${LIBBLURAY_VERSION}.tar.gz"; do
        test -s "$req" || die "Missing or empty BD-J artifact: $req"
      done
    fi
    if [ -n "$LIBDOVI_ARCHIVE" ]; then
      test -s "$LIBDOVI_ARCHIVE" || die "Missing or empty libdovi archive: $LIBDOVI_ARCHIVE"
    fi

    verify_libmpv_triple "$mpv" "$manifest_json" "$LIBDOVI_ARCHIVE"
    ;;

  libmpv)
    [ -n "$LIBMPV_PATH" ] || die "--mode libmpv requires --libmpv <path>"
    [ -n "$MANIFEST_FILE" ] || die "--mode libmpv requires --manifest <path>"
    test -s "$LIBMPV_PATH" || die "Missing or empty libmpv.so: $LIBMPV_PATH"
    test -s "$MANIFEST_FILE" || die "Missing or empty manifest: $MANIFEST_FILE"
    if [ -n "$LIBDOVI_ARCHIVE" ]; then
      test -s "$LIBDOVI_ARCHIVE" || die "Missing or empty libdovi archive: $LIBDOVI_ARCHIVE"
    fi

    verify_libmpv_triple "$LIBMPV_PATH" "$MANIFEST_FILE" "$LIBDOVI_ARCHIVE"
    ;;

  apk)
    [ -n "$APK_PATH" ] || die "--mode apk requires --apk <path>"
    test -s "$APK_PATH" || die "Missing or empty APK: $APK_PATH"

    log_step "Verifying $APK_PATH"
    apk_files="$(unzip -Z1 "$APK_PATH")"
    for entry in \
      'lib/arm64-v8a/libfira_bridge.so' \
      'lib/arm64-v8a/libmpv.so' \
      'lib/arm64-v8a/libmediakitandroidhelper.so' \
      'lib/arm64-v8a/libmedia_kit_event_loop.so' \
      'assets/fira-dovi-capability-manifest.json'; do
      grep -Fxq "$entry" <<<"$apk_files" || die "$APK_PATH is missing $entry"
    done

    verify_tmp="$(mktemp -d)"
    trap 'rm -rf "$verify_tmp"' EXIT
    unzip -p "$APK_PATH" 'lib/arm64-v8a/libmpv.so' > "$verify_tmp/libmpv.so"
    unzip -p "$APK_PATH" 'assets/fira-dovi-capability-manifest.json' > "$verify_tmp/fira-dovi-capability-manifest.json"
    test -s "$verify_tmp/fira-dovi-capability-manifest.json" || \
      die "$APK_PATH contains an empty assets/fira-dovi-capability-manifest.json"

    verify_libmpv_triple "$verify_tmp/libmpv.so" "$verify_tmp/fira-dovi-capability-manifest.json"

    if [ "$SKIP_APKSIGNER" != "1" ]; then
      [ -n "$SDK_ROOT_OPT" ] || die "ANDROID_SDK_ROOT (or --android-sdk-root) is required for apksigner verification"
      apksigner="$(ls -d "$SDK_ROOT_OPT"/build-tools/*/apksigner | sort -V | tail -n1)"
      test -x "$apksigner" || die "apksigner not found under $SDK_ROOT_OPT/build-tools"

      certs="$("$apksigner" verify --print-certs "$APK_PATH")"
      echo "$certs" | grep -E 'Signer #1 certificate (DN|SHA-256)' || echo "$certs"
      schemes="$("$apksigner" verify --verbose --min-sdk-version 23 "$APK_PATH")"
      echo "$schemes" | grep -E 'Verified using v[123] scheme' || true
      for scheme in \
        'v1 scheme (JAR signing)' \
        'v2 scheme (APK Signature Scheme v2)' \
        'v3 scheme (APK Signature Scheme v3)'; do
        grep -Fq "Verified using $scheme: true" <<<"$schemes" || \
          die "$APK_PATH is missing $scheme"
      done
      if [ "$IS_RELEASE" = "true" ] && grep -q 'CN=Android Debug' <<<"$certs"; then
        die "$APK_PATH is signed with the debug key"
      fi
    fi
    echo "PASS: Android APK bundle verified: $APK_PATH"
    ;;

  *)
    log_err "Missing or invalid --mode '${MODE}' (expected dist, libmpv, or apk)"
    usage >&2
    exit 2
    ;;
esac
