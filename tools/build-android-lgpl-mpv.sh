#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Builds and verifies an LGPLv2.1+/LGPLv3 Android arm64-v8a libmpv.so with full
# Blu-ray Disc Menu (HDMV & BD-J) and MIT libdovi RPU support:
#   - Base recipe: Predidit/libmpv-android-video-build (LGPL `default` flavor)
#   - Added static deps: MIT libdovi (3.5.0), LGPL libudfread (1.2.0), patched libbluray (1.5.1)
#   - Applied Android libbluray patches (fandangos 005..008):
#       005: aarch64 java_arch='aarch64' (supports BOTH JDK 8 & JDK 17/21 JREs)
#       006: HDMV VM INSN_BC bitwise-AND fix per BD-ROM spec (PSR25/26)
#       007: navigation.c _fill_mark() clip->angle OOB fix (verified on 1.5.1+)
#       008: BD-J synchronous image decode wait (rebuilt into BD-J JARs!)
#   - FFmpeg LGPL Blu-ray decoders/parsers: pgssub, vc1, truehd, mlp
#   - libplacebo: -Ddovi=enabled -Dlibdovi=enabled
#   - mpv: -Dgpl=false -Dlibbluray=enabled
#   - MediaKit helper: libmediakitandroidhelper.so (arm64-v8a)
#   - Modular implementation lives under tools/android-mpv/*.sh.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODULES_DIR="$SCRIPT_DIR/android-mpv"

# shellcheck source=tools/android-mpv/common.sh
source "$MODULES_DIR/common.sh"
# shellcheck source=tools/android-mpv/apply-patches.sh
source "$MODULES_DIR/apply-patches.sh"
# shellcheck source=tools/android-mpv/build-third-party.sh
source "$MODULES_DIR/build-third-party.sh"
# shellcheck source=tools/android-mpv/build-libmpv.sh
source "$MODULES_DIR/build-libmpv.sh"
# shellcheck source=tools/android-mpv/verify-dovi.sh
source "$MODULES_DIR/verify-dovi.sh"
# shellcheck source=tools/android-mpv/generate-capability-manifest.sh
source "$MODULES_DIR/generate-capability-manifest.sh"
# shellcheck source=tools/android-mpv/package-artifacts.sh
source "$MODULES_DIR/package-artifacts.sh"

usage() {
  cat <<'EOF'
Usage: tools/build-android-lgpl-mpv.sh [options]

Options:
  --work-dir <dir>            Working directory for source & NDK build (default: ./build-android-lgpl-mpv)
  --output-dir <dir>          Output directory for verified artifacts (default: ./dist/android-lgpl-mpv)
  --upstream-ref <tag|sha>    Predidit/libmpv-android-video-build ref (default: v1.3.2)
  --libudfread-version <ver>  VideoLAN libudfread git tag (default: 1.2.0)
  --libbluray-version <ver>   VideoLAN libbluray git tag (default: 1.5.1)
  --java8-home <dir>          JDK 8 home used by ant to rebuild patched BD-J JARs
  --skip-bdj-jars             Skip rebuilding BD-J JARs with ant
  --require-dovi-rpu          Fail unless the source and libmpv binary expose
                              the markers required for a verified libdovi RPU path
  --manifest <path>           Path to companion fira-dovi-capability-manifest.{json,txt}
                              for --verify-only --require-dovi-rpu
  --verify-only <libmpv.so>   Run strict LGPL + libbluray + JVM-path verification on an existing libmpv.so
                              (also accepts trailing positional <libmpv.so> after other flags)
  --stage <stage>             Run a single build stage for CI/debugging instead of all stages:
                              all | apply-patches | third-party | libmpv | verify-dovi | manifest | package
  -h, --help                  Show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --work-dir)
      WORK_DIR="${2:?missing value for --work-dir}"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="${2:?missing value for --output-dir}"
      shift 2
      ;;
    --upstream-ref)
      UPSTREAM_REF="${2:?missing value for --upstream-ref}"
      shift 2
      ;;
    --libudfread-version)
      LIBUDFREAD_VERSION="${2:?missing value for --libudfread-version}"
      shift 2
      ;;
    --libbluray-version)
      LIBBLURAY_VERSION="${2:?missing value for --libbluray-version}"
      shift 2
      ;;
    --java8-home)
      JAVA8_HOME_OVERRIDE="${2:?missing value for --java8-home}"
      shift 2
      ;;
    --skip-bdj-jars)
      SKIP_BDJ_JARS=1
      shift
      ;;
    --require-dovi-rpu)
      REQUIRE_DOVI_RPU=1
      shift
      ;;
    --manifest)
      MANIFEST_PATH="${2:?missing value for --manifest}"
      shift 2
      ;;
    --stage)
      TARGET_STAGE="${2:?missing value for --stage}"
      if ! is_valid_stage "$TARGET_STAGE"; then
        echo "ERROR: Invalid --stage value: $TARGET_STAGE (expected: all|apply-patches|third-party|libmpv|verify-dovi|manifest|package)" >&2
        usage >&2
        exit 2
      fi
      shift 2
      ;;
    --verify-only)
      VERIFY_ONLY_MODE=1
      if [ $# -ge 2 ] && [[ "${2:-}" != -* ]]; then
        if [ -n "$VERIFY_ONLY" ]; then
          echo "ERROR: Duplicate libmpv.so path for --verify-only: $2" >&2
          exit 2
        fi
        VERIFY_ONLY="$2"
        shift 2
      else
        shift
      fi
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [ "$VERIFY_ONLY_MODE" = "1" ] && [ -z "$VERIFY_ONLY" ]; then
        VERIFY_ONLY="$1"
        shift
      else
        echo "ERROR: Unknown option: $1" >&2
        usage >&2
        exit 2
      fi
      ;;
  esac
done

if [ "$VERIFY_ONLY_MODE" = "1" ] && [ -z "$VERIFY_ONLY" ]; then
  echo "ERROR: missing <libmpv.so> path for --verify-only" >&2
  usage >&2
  exit 2
fi

if [ -n "$VERIFY_ONLY" ]; then
  verify_android_libmpv "$VERIFY_ONLY"
  if [ "$REQUIRE_DOVI_RPU" = "1" ]; then
    verify_dovi_companion_manifest "$VERIFY_ONLY" "$MANIFEST_PATH"
  fi
  exit 0
fi

# Strictly refuse any GPL build override
unset ENCODERS_GPL || true

case "$TARGET_STAGE" in
  all)
    preflight_build_environment
    init_workspace_paths
    stage_apply_patches
    stage_build_third_party
    stage_build_libmpv
    stage_generate_manifest
    stage_verify_dovi "$OUTPUT_DIR/arm64-v8a/libmpv.so"
    stage_package_artifacts
    ;;
  apply-patches)
    preflight_build_environment
    init_workspace_paths
    stage_apply_patches
    ;;
  third-party)
    preflight_build_environment
    init_workspace_paths
    stage_build_third_party
    ;;
  libmpv)
    preflight_build_environment
    init_workspace_paths
    stage_build_libmpv
    ;;
  verify-dovi)
    init_workspace_paths
    stage_verify_dovi
    ;;
  manifest)
    init_workspace_paths
    stage_generate_manifest
    ;;
  package)
    init_workspace_paths
    stage_package_artifacts
    ;;
esac
