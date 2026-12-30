#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Stage: package
# Stages arm64-v8a JNI libraries, rebuilds & verifies patched BD-J JARs
# (patch 008), runs final LGPL & capability compliance checks, bundles tarballs,
# and generates SHA256SUMS.txt.

_FIRA_PACKAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/android-mpv/common.sh
source "$_FIRA_PACKAGE_DIR/common.sh"
# shellcheck source=tools/android-mpv/verify-dovi.sh
source "$_FIRA_PACKAGE_DIR/verify-dovi.sh"
# shellcheck source=tools/android-mpv/generate-capability-manifest.sh
source "$_FIRA_PACKAGE_DIR/generate-capability-manifest.sh"

build_and_package_bdj_jars() {
  if ! command -v ant >/dev/null 2>&1; then
    die "'ant' is required to rebuild patched BD-J JARs (or pass --skip-bdj-jars)."
  fi
  local bdj_jdk="${JAVA8_HOME_OVERRIDE:-${JAVA_HOME:-}}"
  if [ -z "$bdj_jdk" ] || [ ! -x "$bdj_jdk/bin/javac" ]; then
    die "Set --java8-home or JAVA8_HOME to a JDK 8 installation to build BD-J JARs."
  fi

  log_step "Rebuilding patched BD-J JARs from deps/libbluray using $bdj_jdk..."
  local bdj_build_tmp="$WORK_DIR/bdj-ant-build"
  rm -rf "$bdj_build_tmp"
  mkdir -p "$bdj_build_tmp" "$OUTPUT_DIR/bdj"

  local javac_ver java_ver_bdj="1.4" java_ver_asm="1.5" javac_arg="-Xlint:-deprecation"
  javac_ver="$("$bdj_jdk/bin/javac" -version 2>&1 | head -n1)"
  echo "   javac: $javac_ver"
  if grep -Eq 'javac (1[89]|[2-9][0-9])\.' <<<"$javac_ver"; then
    java_ver_bdj="1.8"
    java_ver_asm="1.8"
    javac_arg="-Xlint:-removal"
  elif grep -Eq 'javac 1[2-7]\.' <<<"$javac_ver"; then
    java_ver_bdj="1.7"
    java_ver_asm="1.7"
  elif grep -Eq 'javac (9|10|11)\.' <<<"$javac_ver"; then
    java_ver_bdj="1.6"
    java_ver_asm="1.6"
  fi

  JAVA_HOME="$bdj_jdk" PATH="$bdj_jdk/bin:$PATH" ant -f "$BS_DIR/deps/libbluray/src/libbluray/bdj/build.xml" \
    -Dbuild="$bdj_build_tmp" \
    -Ddist="$OUTPUT_DIR/bdj" \
    -Dbootclasspath="" \
    -Dsrc_awt=":java-j2se:java-build-support" \
    -Djavac_path="$bdj_jdk/bin/javac" \
    -Djavac_arg="$javac_arg" \
    -Dversion="j2se-${LIBBLURAY_VERSION}" \
    -Djava_version_asm="$java_ver_asm" \
    -Djava_version_bdj="$java_ver_bdj"

  local j2se_jar="$OUTPUT_DIR/bdj/libbluray-j2se-${LIBBLURAY_VERSION}.jar"
  local awt_jar="$OUTPUT_DIR/bdj/libbluray-awt-j2se-${LIBBLURAY_VERSION}.jar"
  test -s "$j2se_jar" || die "Missing compiled JAR: $j2se_jar"
  test -s "$awt_jar" || die "Missing compiled JAR: $awt_jar"

  # Verify patch 008 actually landed in compiled bytecode of libbluray-awt-j2se-*.jar
  # Avoid grep -q under set -euo pipefail (SIGPIPE 141 when javap output exceeds pipe buffer).
  if [ -x "$bdj_jdk/bin/javap" ]; then
    "$bdj_jdk/bin/javap" -cp "$awt_jar" java.awt.BDImageConsumer | grep 'waitForCompletion' >/dev/null || \
      die "Patched BDImageConsumer.waitForCompletion not found in $awt_jar!"
    echo "PASS: Verified patch 008 (BDImageConsumer.waitForCompletion) in $awt_jar"
  fi

  tar -C "$OUTPUT_DIR/bdj" -czf \
    "$OUTPUT_DIR/fira-bdj-jars-android-${LIBBLURAY_VERSION}.tar.gz" \
    "libbluray-j2se-${LIBBLURAY_VERSION}.jar" \
    "libbluray-awt-j2se-${LIBBLURAY_VERSION}.jar"
}

stage_package_artifacts() {
  mkdir -p "$OUTPUT_DIR/arm64-v8a" "$OUTPUT_DIR/bdj"

  local built_libmpv built_helper
  built_libmpv="$(resolve_built_libmpv)"
  built_helper="$(resolve_built_helper)"

  if [ -f "$built_libmpv" ]; then
    cp -f "$built_libmpv" "$OUTPUT_DIR/arm64-v8a/libmpv.so"
  fi
  if [ -f "$built_helper" ]; then
    cp -f "$built_helper" "$OUTPUT_DIR/arm64-v8a/libmediakitandroidhelper.so"
  fi

  test -s "$OUTPUT_DIR/arm64-v8a/libmpv.so" || die "Missing staged libmpv.so at $OUTPUT_DIR/arm64-v8a/libmpv.so"
  test -s "$OUTPUT_DIR/arm64-v8a/libmediakitandroidhelper.so" || die "Missing staged libmediakitandroidhelper.so at $OUTPUT_DIR/arm64-v8a/libmediakitandroidhelper.so"

  # Ensure capability manifest exists and matches staged libmpv.so
  if [ ! -s "$OUTPUT_DIR/fira-dovi-capability-manifest.json" ] || [ ! -s "$OUTPUT_DIR/fira-dovi-capability-manifest.txt" ]; then
    write_dovi_capability_manifest \
      "$BS_DIR" \
      "$OUTPUT_DIR/arm64-v8a/libmpv.so" \
      "$OUTPUT_DIR/fira-dovi-capability-manifest.json" \
      "$OUTPUT_DIR/fira-dovi-capability-manifest.txt"
  fi

  # Final LGPL & DoVi compliance gate on staged binary + companion manifest
  verify_android_libmpv "$OUTPUT_DIR/arm64-v8a/libmpv.so"
  if [ "$REQUIRE_DOVI_RPU" = "1" ]; then
    verify_dovi_companion_manifest \
      "$OUTPUT_DIR/arm64-v8a/libmpv.so" \
      "$OUTPUT_DIR/fira-dovi-capability-manifest.json"
  fi

  if [ "$SKIP_BDJ_JARS" != "1" ]; then
    build_and_package_bdj_jars
  fi

  # Package media_kit-ready arm64-v8a native bundle (strictly .so files only;
  # companion manifests stay at $OUTPUT_DIR/fira-dovi-capability-manifest.{json,txt}).
  tar -C "$OUTPUT_DIR/arm64-v8a" -czf \
    "$OUTPUT_DIR/fira-libmpv-android-lgpl-bluray-arm64-v8a.tar.gz" \
    libmpv.so \
    libmediakitandroidhelper.so

  # Generate SHA256SUMS.txt for all produced artifacts
  (
    cd "$OUTPUT_DIR"
    find . -maxdepth 2 -type f ! -name 'SHA256SUMS.txt' | sed 's|^\./||' | sort |
      while IFS= read -r rel; do sha256sum "$rel"; done > SHA256SUMS.txt
  )

  log_step "Build & verification complete! Artifacts in $OUTPUT_DIR:"
  cat "$OUTPUT_DIR/SHA256SUMS.txt"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  init_workspace_paths
  stage_package_artifacts
fi
