#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Builds a stripped minimal OpenJDK 21 LTS JRE (Azul Zulu / Eclipse Temurin) via `jlink`
# for zero-setup Blu-ray BD-J interactive disc menus on Linux and macOS.
#
# Hard requirements:
#   - MUST use Java 21 LTS (NEVER Java 24+ due to JEP 486 SecurityManager removal,
#     which breaks libbluray BD-J Xlet sandboxing).
#   - Kept as an isolated `bdj/jre/` runtime directory (OpenJDK GPLv2 + Classpath
#     Exception, with `legal/` preserved; never statically linked into MPL-2.0 code).
#
# Usage:
#   tools/build-bdj-jre.sh --target-dir dist/fira-player-linux-x64
#   tools/build-bdj-jre.sh --output-dir app.AppDir/usr/share/bdj/jre
#   tools/build-bdj-jre.sh --target-dir "Fira Player.app/Contents/Resources" --force
#   tools/build-bdj-jre.sh --dry-run --target-dir /tmp/test

set -euo pipefail

MODULES="java.base,java.desktop,java.logging,java.xml,java.datatransfer,java.naming,java.prefs"
TARGET_DIR=""
OUTPUT_DIR=""
JDK_HOME=""
FORCE=0
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: build-bdj-jre.sh [options]
  --target-dir <dir>   Parent directory (output goes to <dir>/bdj/jre)
  --output-dir <dir>   Exact output directory for the minimal JRE
  --jdk-home <dir>     Explicit JDK 21 home directory
  --force              Rebuild even if a valid Java 21 JRE already exists
  --dry-run            Validate arguments and print jlink command without building
  -h, --help           Show this help
EOF
}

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
    --jdk-home)
      JDK_HOME="${2:?missing value for --jdk-home}"
      shift 2
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ -z "$OUTPUT_DIR" ]; then
  if [ -z "$TARGET_DIR" ]; then
    echo "Error: specify --target-dir or --output-dir" >&2
    exit 2
  fi
  OUTPUT_DIR="${TARGET_DIR%/}/bdj/jre"
fi

OS_NAME="$(uname -s)"
case "$OS_NAME" in
  Darwin) JVM_REL="lib/server/libjvm.dylib" ;;
  Linux)  JVM_REL="lib/server/libjvm.so" ;;
  *)
    echo "Error: unsupported OS '$OS_NAME' for build-bdj-jre.sh (use build-bdj-jre.ps1 on Windows)" >&2
    exit 1
    ;;
esac

read_jdk_version() {
  local home="$1"
  [ -x "$home/bin/jlink" ] || return 1
  [ -f "$home/release" ] || return 1
  local ver
  ver=$(sed -n 's/^JAVA_VERSION="\([^"]*\)".*/\1/p' "$home/release" | head -n1 | tr -d '\r')
  [ -n "$ver" ] || return 1
  printf '%s' "$ver"
}

major_of() {
  printf '%s' "$1" | sed -E 's/^([0-9]+).*/\1/'
}

RESOLVED_JDK=""
RESOLVED_VER=""
REJECTED=""

normalize_jdk_home() {
  local cand="$1"
  if [ -d "$cand/Contents/Home" ] && [ ! -x "$cand/bin/jlink" ]; then
    printf '%s' "$cand/Contents/Home"
  else
    printf '%s' "$cand"
  fi
}

try_candidate() {
  local cand="$1"
  [ -n "$cand" ] || return 1
  cand="$(normalize_jdk_home "$cand")"
  [ -d "$cand" ] || return 1
  local ver
  ver="$(read_jdk_version "$cand" || true)"
  [ -n "$ver" ] || return 1
  local maj
  maj="$(major_of "$ver")"
  if [ "$maj" = "21" ]; then
    RESOLVED_JDK="$cand"
    RESOLVED_VER="$ver"
    return 0
  fi
  REJECTED="${REJECTED:+$REJECTED; }$ver ($cand)"
  return 1
}

resolve_jdk21() {
  if [ -n "$JDK_HOME" ]; then
    local norm_home
    norm_home="$(normalize_jdk_home "$JDK_HOME")"
    local ver
    ver="$(read_jdk_version "$norm_home" || true)"
    if [ -z "$ver" ]; then
      echo "Error: explicit --jdk-home is missing bin/jlink or release: $JDK_HOME" >&2
      return 1
    fi
    local maj
    maj="$(major_of "$ver")"
    if [ "$maj" -ge 24 ] 2>/dev/null; then
      echo "Error: JDK $ver at $norm_home is Java 24+, which removed SecurityManager (JEP 486) and breaks libbluray BD-J. Install OpenJDK 21 LTS (Azul Zulu / Eclipse Temurin)." >&2
      return 1
    fi
    if [ "$maj" != "21" ]; then
      echo "Error: BD-J jlink build requires Java 21 LTS (found Java $ver at $norm_home)." >&2
      return 1
    fi
    RESOLVED_JDK="$norm_home"
    RESOLVED_VER="$ver"
    return 0
  fi

  for env_cand in "${JAVA_HOME_21_X64:-}" "${JAVA_HOME_21_ARM64:-}" "${JAVA_HOME_21_arm64:-}" "${JAVA_HOME:-}"; do
    if try_candidate "$env_cand"; then return 0; fi
  done

  if command -v jlink >/dev/null 2>&1; then
    local jlink_path bin_dir
    jlink_path="$(command -v jlink)"
    if command -v readlink >/dev/null 2>&1; then
      jlink_path="$(readlink -f "$jlink_path" 2>/dev/null || printf '%s' "$jlink_path")"
    fi
    bin_dir="$(dirname "$jlink_path")"
    if [ "$(basename "$bin_dir")" = "bin" ]; then
      if try_candidate "$(dirname "$bin_dir")"; then return 0; fi
    fi
  fi

  if [ "$OS_NAME" = "Darwin" ]; then
    if [ -x /usr/libexec/java_home ]; then
      local mac_j21
      mac_j21="$(/usr/libexec/java_home -v 21 2>/dev/null || true)"
      if try_candidate "$mac_j21"; then return 0; fi
    fi
    for d in /Library/Java/JavaVirtualMachines/*/Contents/Home \
             /opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
             /usr/local/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home; do
      if try_candidate "$d"; then return 0; fi
    done
  else
    for d in /usr/lib/jvm/*zulu*21* /usr/lib/jvm/*temurin*21* /usr/lib/jvm/*21*; do
      if try_candidate "$d"; then return 0; fi
    done
  fi

  echo "Error: OpenJDK 21 LTS (Azul Zulu / Eclipse Temurin) is required for BD-J jlink (Java 24+ removed SecurityManager under JEP 486).${REJECTED:+ Found non-21 JDK(s): $REJECTED.}" >&2
  return 1
}

if [ "$DRY_RUN" = "1" ]; then
  echo "[DryRun] Target JRE output: $OUTPUT_DIR"
  echo "[DryRun] Required modules:  $MODULES"
  if resolve_jdk21; then
    echo "[DryRun] Resolved JDK 21:   $RESOLVED_VER ($RESOLVED_JDK)"
    echo "[DryRun] Command:           \"$RESOLVED_JDK/bin/jlink\" --add-modules $MODULES --strip-debug --no-man-pages --no-header-files --compress=zip-6 --output \"$OUTPUT_DIR\""
  else
    echo "[DryRun] Command template:  jlink --add-modules $MODULES --strip-debug --no-man-pages --no-header-files --compress=zip-6 --output \"$OUTPUT_DIR\""
  fi
  exit 0
fi

if [ "$FORCE" != "1" ] && [ -f "$OUTPUT_DIR/$JVM_REL" ] && [ -f "$OUTPUT_DIR/release" ] && [ -d "$OUTPUT_DIR/legal" ]; then
  if grep -Eq '^JAVA_VERSION="21(\.|")' "$OUTPUT_DIR/release"; then
    echo "Existing minimal BD-J JRE 21 already present at $OUTPUT_DIR ($(du -sh "$OUTPUT_DIR" | awk '{print $1}')); skipping jlink."
    exit 0
  fi
fi

resolve_jdk21
echo "Building minimal BD-J JRE $RESOLVED_VER using $RESOLVED_JDK/bin/jlink ..."

mkdir -p "$(dirname "$OUTPUT_DIR")"
STAGE_DIR="${OUTPUT_DIR}.tmp"
rm -rf "$STAGE_DIR"

"$RESOLVED_JDK/bin/jlink" \
  --add-modules "$MODULES" \
  --strip-debug \
  --no-man-pages \
  --no-header-files \
  --compress=zip-6 \
  --output "$STAGE_DIR"

if [ ! -f "$STAGE_DIR/$JVM_REL" ]; then
  rm -rf "$STAGE_DIR"
  echo "Error: jlink output is missing $JVM_REL" >&2
  exit 1
fi

if ! grep -Eq '^JAVA_VERSION="21(\.|")' "$STAGE_DIR/release"; then
  echo "Error: jlink output is not Java 21 LTS" >&2
  cat "$STAGE_DIR/release" >&2
  rm -rf "$STAGE_DIR"
  exit 1
fi

if [ ! -d "$STAGE_DIR/legal" ]; then
  rm -rf "$STAGE_DIR"
  echo "Error: OpenJDK legal/ directory missing in $STAGE_DIR (required for GPLv2+CE compliance)" >&2
  exit 1
fi

rm -rf "$OUTPUT_DIR"
mv "$STAGE_DIR" "$OUTPUT_DIR"

SIZE="$(du -sh "$OUTPUT_DIR" | awk '{print $1}')"
echo "PASS: Built minimal BD-J JRE $RESOLVED_VER -> $OUTPUT_DIR ($SIZE, separate GPLv2+CE runtime)"
