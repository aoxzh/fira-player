#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Stage: libmpv
# Builds libplacebo (with -Ddovi=enabled -Dlibdovi=enabled) and LGPL libmpv.so
# (arm64-v8a, -Dgpl=false -Dlibbluray=enabled), plus libmediakitandroidhelper.so.

_FIRA_BUILD_LIBMPV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/android-mpv/common.sh
source "$_FIRA_BUILD_LIBMPV_DIR/common.sh"
# shellcheck source=tools/android-mpv/build-third-party.sh
source "$_FIRA_BUILD_LIBMPV_DIR/build-third-party.sh"
# shellcheck source=tools/android-mpv/verify-dovi.sh
source "$_FIRA_BUILD_LIBMPV_DIR/verify-dovi.sh"

build_libplacebo_and_mpv() {
  unset ENCODERS_GPL || true
  [ -d "$BS_DIR" ] || die "Upstream buildscripts missing at $BS_DIR (run --stage apply-patches first)."
  cd "$BS_DIR"

  local third_party_stamp="$BS_DIR/prefix/arm64-v8a/.fira-third-party-built"
  if [ -f "$third_party_stamp" ] && upstream_build_sh_supports_nodeps; then
    log_step "Building arm64-v8a libplacebo (PL_HAVE_DOVI + PL_HAVE_LIBDOVI)..."
    ./build.sh -n --arch arm64 libplacebo
    log_step "Building arm64-v8a LGPL libmpv.so (-Dgpl=false -Dlibbluray=enabled)..."
    ./build.sh -n --arch arm64 mpv
  else
    log_step "Building arm64-v8a LGPL libmpv.so with libdovi + libbluray + libudfread..."
    ./build.sh --arch arm64 mpv
  fi

  local built_libmpv
  built_libmpv="$(resolve_built_libmpv)"
  test -s "$built_libmpv" || die "Expected built libmpv.so at $built_libmpv"
  # Fail fast on LGPL/libbluray/JVM-path issues before spending time on Gradle helper build
  verify_android_libmpv "$built_libmpv"
  log_ok "Built libmpv.so: $built_libmpv"
}

build_mediakit_helper() {
  [ -d "$BS_DIR/deps/media-kit-android-helper" ] || die "deps/media-kit-android-helper missing at $BS_DIR/deps/media-kit-android-helper"
  log_step "Building libmediakitandroidhelper.so (arm64-v8a)..."
  pushd "$BS_DIR/deps/media-kit-android-helper" >/dev/null
  chmod +x gradlew
  local attempt
  for attempt in 1 2 3; do
    if ANDROID_HOME="$HOST_ANDROID_SDK" ANDROID_SDK_ROOT="$HOST_ANDROID_SDK" ./gradlew --no-daemon assembleRelease; then
      break
    fi
    if [ "$attempt" -eq 3 ]; then
      popd >/dev/null
      die "media-kit-android-helper Gradle build failed after 3 attempts"
    fi
    log_warn "media-kit-android-helper Gradle attempt $attempt failed; retrying in $((attempt * 15))s..."
    sleep $((attempt * 15))
  done
  local helper_apk="app/build/outputs/apk/release/app-release.apk"
  unzip -o "$helper_apk" "lib/arm64-v8a/libmediakitandroidhelper.so" -d app/build/outputs/apk/release >/dev/null
  local built_helper="$PWD/app/build/outputs/apk/release/lib/arm64-v8a/libmediakitandroidhelper.so"
  test -s "$built_helper" || {
    popd >/dev/null
    die "libmediakitandroidhelper.so missing after Gradle build at $built_helper"
  }
  if command -v file >/dev/null 2>&1; then
    local helper_desc
    helper_desc="$(file "$built_helper")"
    echo "   helper file: $helper_desc"
    if ! grep -qi 'aarch64\|ARM aarch64' <<<"$helper_desc"; then
      popd >/dev/null
      die "Expected ARM64 (aarch64) libmediakitandroidhelper.so, got: $helper_desc"
    fi
  fi
  popd >/dev/null
  log_ok "Built libmediakitandroidhelper.so: $(resolve_built_helper)"
}

stage_build_libmpv() {
  build_libplacebo_and_mpv
  if [ "${SKIP_MEDIAKIT_HELPER:-0}" != "1" ]; then
    build_mediakit_helper
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  preflight_build_environment
  init_workspace_paths
  stage_build_libmpv
fi
