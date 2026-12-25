#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Fetches and SHA-256 verifies the pinned LGPLv2.1+ libbluray-j2se &
# libbluray-awt-j2se JARs for Blu-ray BD-J interactive menus on Linux & macOS.
#
# Usage:
#   tools/fetch-bdj-jars.sh --target-dir dist/fira-player-linux-x64
#   tools/fetch-bdj-jars.sh --output-dir app.AppDir/usr/share/bdj

set -euo pipefail

BDJ_URLS=(
  "https://geo.mirror.pkgbuild.com/extra/os/x86_64/libbluray-1.5.1-1-x86_64.pkg.tar.zst"
  "https://archive.archlinux.org/packages/l/libbluray/libbluray-1.5.1-1-x86_64.pkg.tar.zst"
)
BDJ_PKG_SHA256="69f006d2a282f28fee68b01f617528f04bec475ac67c03e334f03c606b7cb104"
BDJ_J2SE_SHA256="0dfff300ca4e79d18267132fce499b487581dff23d2ae264fdfd0323242718cc"
BDJ_AWT_SHA256="3e4f273ced50fb58919175457c5c9c211b5019a46880058f99e8cc8dcfa9489c"

TARGET_DIR=""
OUTPUT_DIR=""
CACHE_DIR=""

while [ $# -gt 0 ]; do
  case "$1" in
    --target-dir)
      TARGET_DIR="${2:?missing value for --target-dir}"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="${2:?missing value for --output-dir}"
      shift 2
      ;;
    --cache-dir)
      CACHE_DIR="${2:?missing value for --cache-dir}"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$OUTPUT_DIR" ]; then
  if [ -z "$TARGET_DIR" ]; then
    echo "Error: specify --target-dir or --output-dir" >&2
    exit 2
  fi
  OUTPUT_DIR="${TARGET_DIR%/}/bdj"
fi

if [ -z "$CACHE_DIR" ]; then
  SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
  ROOT_DIR="$(dirname "$SCRIPT_DIR")"
  CACHE_DIR="$ROOT_DIR/app/.dart_tool/fira_bluray_runtime"
fi

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print tolower($1)}'
  else
    shasum -a 256 "$1" | awk '{print tolower($1)}'
  fi
}

assert_sha256() {
  local file="$1"
  local expected="$2"
  local actual
  actual="$(sha256_of "$file")"
  if [ "$actual" != "$expected" ]; then
    echo "SHA256 mismatch for $file (expected $expected, got $actual)" >&2
    return 1
  fi
}

mkdir -p "$CACHE_DIR" "$OUTPUT_DIR"
ARCHIVE="$CACHE_DIR/libbluray-1.5.1-1-x86_64.pkg.tar.zst"
EXTRACT_DIR="$CACHE_DIR/bdj-extracted"
CACHED_J2SE="$EXTRACT_DIR/libbluray-j2se-1.5.1.jar"
CACHED_AWT="$EXTRACT_DIR/libbluray-awt-j2se-1.5.1.jar"

NEED_EXTRACT=0
if [ ! -f "$CACHED_J2SE" ] || [ ! -f "$CACHED_AWT" ]; then
  NEED_EXTRACT=1
elif [ "$(sha256_of "$CACHED_J2SE")" != "$BDJ_J2SE_SHA256" ] || [ "$(sha256_of "$CACHED_AWT")" != "$BDJ_AWT_SHA256" ]; then
  NEED_EXTRACT=1
fi

if [ "$NEED_EXTRACT" = "1" ]; then
  if [ ! -f "$ARCHIVE" ] || [ "$(sha256_of "$ARCHIVE")" != "$BDJ_PKG_SHA256" ]; then
    rm -f "$ARCHIVE" "${ARCHIVE}.part"
    DOWNLOADED=0
    for url in "${BDJ_URLS[@]}"; do
      for attempt in 1 2 3; do
        echo "Downloading $url (attempt $attempt)..."
        if curl -fsSL --retry 2 --connect-timeout 20 -A "FiraPlayer-Build/0.2" -o "${ARCHIVE}.part" "$url"; then
          if assert_sha256 "${ARCHIVE}.part" "$BDJ_PKG_SHA256"; then
            mv -f "${ARCHIVE}.part" "$ARCHIVE"
            DOWNLOADED=1
            break 2
          fi
        fi
        rm -f "${ARCHIVE}.part"
        sleep $((attempt * 2))
      done
    done
    if [ "$DOWNLOADED" != "1" ]; then
      echo "Error: failed to download pinned libbluray-1.5.1 BD-J JAR package" >&2
      exit 1
    fi
  fi

  rm -rf "$EXTRACT_DIR"
  mkdir -p "$EXTRACT_DIR"
  if command -v zstd >/dev/null 2>&1; then
    zstd -dc "$ARCHIVE" | tar -xf - -C "$EXTRACT_DIR" usr/share/java
  else
    tar -xf "$ARCHIVE" -C "$EXTRACT_DIR" usr/share/java
  fi

  J2SE_SRC="$(find "$EXTRACT_DIR" -type f -name 'libbluray-j2se-*.jar' | head -n1)"
  AWT_SRC="$(find "$EXTRACT_DIR" -type f -name 'libbluray-awt-j2se-*.jar' | head -n1)"
  if [ -z "$J2SE_SRC" ] || [ -z "$AWT_SRC" ]; then
    echo "Error: BD-J JAR files not found inside $ARCHIVE" >&2
    exit 1
  fi
  cp -f "$J2SE_SRC" "$CACHED_J2SE"
  cp -f "$AWT_SRC" "$CACHED_AWT"
  assert_sha256 "$CACHED_J2SE" "$BDJ_J2SE_SHA256"
  assert_sha256 "$CACHED_AWT" "$BDJ_AWT_SHA256"
fi

cp -f "$CACHED_J2SE" "$OUTPUT_DIR/libbluray-j2se-1.5.1.jar"
cp -f "$CACHED_AWT" "$OUTPUT_DIR/libbluray-awt-j2se-1.5.1.jar"
echo "PASS: Installed LGPL libbluray-j2se 1.5.1 JARs -> $OUTPUT_DIR"
