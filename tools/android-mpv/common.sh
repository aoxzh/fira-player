#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Shared configuration, logging, path helpers, git/hash utilities, and
# toolchain preflight checks for Android LGPL arm64-v8a libmpv builds.

if [ -n "${_FIRA_ANDROID_MPV_COMMON_SH:-}" ]; then
  return 0
fi
_FIRA_ANDROID_MPV_COMMON_SH=1

# ---------------------------------------------------------------------------
# Pinned upstream versions & checksums (overrideable via env or CLI flags)
# ---------------------------------------------------------------------------
UPSTREAM_REPO="${UPSTREAM_REPO:-https://github.com/Predidit/libmpv-android-video-build.git}"
UPSTREAM_REF="${UPSTREAM_REF:-v1.3.2}"
UPSTREAM_PINNED_SHA="${UPSTREAM_PINNED_SHA:-6e68b9fcd1724572d792bb73b93a4bb1a6c15f95}"

LIBUDFREAD_REPO="${LIBUDFREAD_REPO:-https://code.videolan.org/videolan/libudfread.git}"
LIBUDFREAD_VERSION="${LIBUDFREAD_VERSION:-1.2.0}"
LIBUDFREAD_PINNED_SHA="${LIBUDFREAD_PINNED_SHA:-c3cd5cbb097924557ea4d9da1ff76a74620c51a8}"

LIBBLURAY_REPO="${LIBBLURAY_REPO:-https://code.videolan.org/videolan/libbluray.git}"
LIBBLURAY_VERSION="${LIBBLURAY_VERSION:-1.5.1}"
LIBBLURAY_PINNED_SHA="${LIBBLURAY_PINNED_SHA:-a24f4fad4d62893de647abc8671397747b2359dd}"

LIBDOVI_VERSION="${LIBDOVI_VERSION:-3.5.0}"
LIBDOVI_COMMIT="${LIBDOVI_COMMIT:-c0de503453dc05ad6de34052c227e9dd5d6391a0}"
LIBDOVI_URL="${LIBDOVI_URL:-https://github.com/quietvoid/dovi_tool/archive/refs/tags/libdovi-3.5.0.tar.gz}"
LIBDOVI_SHA256="${LIBDOVI_SHA256:-5bf61b3da2fe1a185d87bc35e4e75e6f87236bf52ab282503376df911cb19207}"

# Runtime option defaults
WORK_DIR="${WORK_DIR:-$PWD/build-android-lgpl-mpv}"
OUTPUT_DIR="${OUTPUT_DIR:-$PWD/dist/android-lgpl-mpv}"
JAVA8_HOME_OVERRIDE="${JAVA8_HOME_OVERRIDE:-${JAVA8_HOME:-}}"
SKIP_BDJ_JARS="${SKIP_BDJ_JARS:-0}"
VERIFY_ONLY="${VERIFY_ONLY:-}"
VERIFY_ONLY_MODE="${VERIFY_ONLY_MODE:-0}"
REQUIRE_DOVI_RPU="${REQUIRE_DOVI_RPU:-0}"
MANIFEST_PATH="${MANIFEST_PATH:-}"
TARGET_STAGE="${TARGET_STAGE:-all}"

HOST_ANDROID_SDK="${HOST_ANDROID_SDK:-}"
HOST_ANDROID_NDK="${HOST_ANDROID_NDK:-}"
NDK_VERSION_NAME="${NDK_VERSION_NAME:-}"
UPSTREAM_DIR="${UPSTREAM_DIR:-}"
BS_DIR="${BS_DIR:-}"
PYTHON_BIN="${PYTHON_BIN:-}"

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------
log_step() {
  echo "== $*"
}

log_ok() {
  echo "  [OK] $*"
}

log_warn() {
  echo "WARN: $*" >&2
}

log_err() {
  echo "ERROR: $*" >&2
}

die() {
  log_err "$@"
  exit 1
}

# ---------------------------------------------------------------------------
# Python & path helpers
# ---------------------------------------------------------------------------
resolve_python() {
  if [ -n "${PYTHON_BIN:-}" ] && "$PYTHON_BIN" -c 'import sys; assert sys.version_info >= (3, 8)' >/dev/null 2>&1; then
    return 0
  fi
  local candidate
  for candidate in python3 python; do
    if command -v "$candidate" >/dev/null 2>&1; then
      if "$candidate" -c 'import sys; assert sys.version_info >= (3, 8)' >/dev/null 2>&1; then
        PYTHON_BIN="$candidate"
        export PYTHON_BIN
        return 0
      fi
    fi
  done
  die "Python >= 3.8 is required but neither 'python3' nor 'python' is available."
}

init_workspace_paths() {
  mkdir -p "$WORK_DIR" "$OUTPUT_DIR"
  WORK_DIR="$(cd "$WORK_DIR" && pwd)"
  OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
  UPSTREAM_DIR="$WORK_DIR/libmpv-android-video-build"
  BS_DIR="$UPSTREAM_DIR/buildscripts"
}

resolve_built_libmpv() {
  local primary="$BS_DIR/prefix/arm64-v8a/lib/libmpv.so"
  local fallback="$BS_DIR/prefix/arm64-v8a/usr/local/lib/libmpv.so"
  if [ -f "$primary" ]; then
    printf '%s\n' "$primary"
  elif [ -f "$fallback" ]; then
    printf '%s\n' "$fallback"
  else
    printf '%s\n' "$primary"
  fi
}

resolve_built_helper() {
  printf '%s\n' "$BS_DIR/deps/media-kit-android-helper/app/build/outputs/apk/release/lib/arm64-v8a/libmediakitandroidhelper.so"
}

is_valid_stage() {
  case "$1" in
    all|apply-patches|third-party|libmpv|verify-dovi|manifest|package)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

# ---------------------------------------------------------------------------
# Git & checksum utilities
# ---------------------------------------------------------------------------
git_clone_retry() {
  local ref="$1" repo="$2" dest="$3"
  local attempt
  for attempt in 1 2 3; do
    rm -rf "$dest"
    if [[ "$ref" =~ ^[0-9a-fA-F]{40}$ ]]; then
      mkdir -p "$dest"
      if git -C "$dest" init -q &&
         git -C "$dest" remote add origin "$repo" &&
         git -C "$dest" fetch --depth 1 origin "$ref" &&
         git -C "$dest" checkout -q --detach FETCH_HEAD; then
        return 0
      fi
    elif git clone --depth 1 --branch "$ref" "$repo" "$dest"; then
      return 0
    fi
    if [ "$attempt" -eq 3 ]; then
      log_err "git clone $repo ($ref) failed after 3 attempts"
      return 1
    fi
    log_warn "git clone $repo ($ref) attempt $attempt failed; retrying in $((attempt * 5))s..."
    sleep $((attempt * 5))
  done
}

git_sync_ref() {
  local ref="$1" repo="$2" dest="$3"
  if [ ! -d "$dest/.git" ]; then
    git_clone_retry "$ref" "$repo" "$dest"
    return 0
  fi
  local attempt
  for attempt in 1 2 3; do
    if git -C "$dest" fetch --depth 1 origin "$ref" && git -C "$dest" checkout -f FETCH_HEAD; then
      git -C "$dest" reset --hard FETCH_HEAD
      return 0
    fi
    if [ "$attempt" -eq 3 ]; then
      log_warn "git fetch $repo ($ref) failed after 3 attempts; re-cloning cleanly..."
      git_clone_retry "$ref" "$repo" "$dest"
      return 0
    fi
    log_warn "git fetch $repo ($ref) attempt $attempt failed; retrying in $((attempt * 5))s..."
    sleep $((attempt * 5))
  done
}

verify_pinned_git_sha() {
  local dir="$1" expected="$2" label="$3"
  local actual
  actual="$(git -C "$dir" rev-parse HEAD)"
  if [ "$actual" != "$expected" ]; then
    die "$label commit SHA mismatch (expected $expected, got $actual)"
  fi
  log_ok "$label commit SHA verified ($actual)"
}

verify_file_sha256() {
  local file_path="$1" expected_sha="$2"
  resolve_python
  "$PYTHON_BIN" - "$file_path" "$expected_sha" <<'PY'
import hashlib
from pathlib import Path
import sys

actual = hashlib.sha256(Path(sys.argv[1]).read_bytes()).hexdigest().lower()
expected = sys.argv[2].lower()
if actual != expected:
    sys.stderr.write(f"ERROR: SHA256 mismatch for {sys.argv[1]} (expected {expected}, got {actual})\n")
    sys.exit(1)
PY
}

# ---------------------------------------------------------------------------
# Toolchain & SDK/NDK preflight checks
# ---------------------------------------------------------------------------
resolve_android_sdk_ndk() {
  HOST_ANDROID_SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
  if [ -z "$HOST_ANDROID_SDK" ] || [ ! -d "$HOST_ANDROID_SDK" ]; then
    die "ANDROID_HOME / ANDROID_SDK_ROOT must point to a valid Android SDK directory."
  fi

  HOST_ANDROID_NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
  if [ -z "$HOST_ANDROID_NDK" ] || [ ! -d "$HOST_ANDROID_NDK" ]; then
    if [ -d "$HOST_ANDROID_SDK/ndk" ]; then
      HOST_ANDROID_NDK="$(ls -d "$HOST_ANDROID_SDK"/ndk/* 2>/dev/null | sort -V | tail -n1 || true)"
    fi
  fi
  if [ -z "$HOST_ANDROID_NDK" ] || [ ! -d "$HOST_ANDROID_NDK" ]; then
    die "Android NDK not found. Set ANDROID_NDK_HOME or install NDK under \$ANDROID_HOME/ndk/."
  fi

  NDK_VERSION_NAME="$(basename "$HOST_ANDROID_NDK")"
  log_step "Android SDK: $HOST_ANDROID_SDK"
  log_step "Android NDK: $HOST_ANDROID_NDK (v_ndk=$NDK_VERSION_NAME)"
}

preflight_build_environment() {
  # Strictly refuse any GPL build override
  unset ENCODERS_GPL || true

  resolve_python

  # Preflight-check Rust toolchain + cargo-cinstall required to cross-compile MIT libdovi.
  if ! command -v cargo >/dev/null 2>&1; then
    die "'cargo' is required to build MIT libdovi ${LIBDOVI_VERSION} (install Rust with target aarch64-linux-android)."
  fi
  if ! cargo cinstall --version >/dev/null 2>&1; then
    die "'cargo-cinstall' (cargo-c) is required to build MIT libdovi ${LIBDOVI_VERSION} (e.g. install lu-zero/cargo-c v0.10.28)."
  fi
  if ! command -v rustc >/dev/null 2>&1 || ! rustc --print target-libdir --target aarch64-linux-android >/dev/null 2>&1; then
    die "Rust target 'aarch64-linux-android' is not installed (run: rustup target add aarch64-linux-android)."
  fi
  log_step "Cargo: $(cargo --version)"
  log_step "cargo-cinstall: $(cargo cinstall --version)"

  resolve_android_sdk_ndk

  # Fail fast if host Meson is older than 1.7.0: Meson 1.3.x uses compiler.run() in
  # VulkanDependencySystem and reports "unknown version" when cross-compiling, which
  # breaks mpv's dependency('vulkan', version: '>= 1.4.309') check. Upstream v1.3.2
  # CI uses Meson 1.7.0 (compile-time compute_int() on VK_HEADER_VERSION_COMPLETE).
  if ! command -v meson >/dev/null 2>&1; then
    die "meson >= 1.7.0 is required but 'meson' was not found in PATH."
  fi
  local meson_version
  meson_version="$(meson --version)"
  log_step "Meson: $meson_version ($(command -v meson))"
  "$PYTHON_BIN" - "$meson_version" <<'PY'
import re, sys

ver_str = sys.argv[1].strip()
m = re.match(r"^(\d+)\.(\d+)(?:\.(\d+))?", ver_str)
if not m:
    sys.stderr.write(f"ERROR: Could not parse meson version: {ver_str!r}\n")
    sys.exit(1)
ver = (int(m.group(1)), int(m.group(2)), int(m.group(3) or 0))
if ver < (1, 7, 0):
    sys.stderr.write(
        f"ERROR: meson >= 1.7.0 is required for cross-compile Vulkan version detection "
        f"(found {ver_str}). Install meson==1.7.0 (e.g. via pip in a venv).\n"
    )
    sys.exit(1)
PY
}

verify_ndk_vulkan_headers() {
  local ndk_dir="$1" mpv_meson="$2"
  resolve_python
  "$PYTHON_BIN" - "$ndk_dir" "$mpv_meson" <<'PY'
from pathlib import Path
import re, sys

ndk = Path(sys.argv[1])
mpv_meson = Path(sys.argv[2])
if not mpv_meson.is_file():
    sys.exit(0)

meson_src = mpv_meson.read_text(encoding="utf-8")
req_m = re.search(
    r"dependency\s*\(\s*'vulkan'\s*,\s*version\s*:\s*'>=\s*(\d+)\.(\d+)\.(\d+)'",
    meson_src,
)
if not req_m:
    sys.exit(0)
required = tuple(int(g) for g in req_m.groups())

candidates = sorted(ndk.glob("toolchains/llvm/prebuilt/*/sysroot/usr/include/vulkan/vulkan_core.h"))
if not candidates:
    sys.stderr.write(
        f"ERROR: Could not locate sysroot/usr/include/vulkan/vulkan_core.h under NDK {ndk}\n"
    )
    sys.exit(1)
hdr = candidates[0].read_text(encoding="utf-8", errors="replace")
patch_m = re.search(r"^\s*#define\s+VK_HEADER_VERSION\s+(\d+)\b", hdr, re.M)
comp_m = re.search(
    r"^\s*#define\s+VK_HEADER_VERSION_COMPLETE\s+VK_MAKE_(?:API_)?VERSION\s*\(\s*(?:\d+\s*,\s*)?(\d+)\s*,\s*(\d+)\s*,\s*(\w+)\s*\)",
    hdr,
    re.M,
)
if not comp_m:
    print(f"WARN: Could not parse VK_HEADER_VERSION_COMPLETE in {candidates[0]}; continuing")
    sys.exit(0)
major, minor = int(comp_m.group(1)), int(comp_m.group(2))
raw_patch = comp_m.group(3)
if raw_patch == "VK_HEADER_VERSION" and patch_m:
    patch = int(patch_m.group(1))
elif raw_patch.isdigit():
    patch = int(raw_patch)
else:
    print(f"WARN: Could not parse VK_HEADER_VERSION patch ({raw_patch!r}) in {candidates[0]}; continuing")
    sys.exit(0)

actual = (major, minor, patch)
actual_s = ".".join(map(str, actual))
req_s = ".".join(map(str, required))
if actual < required:
    sys.stderr.write(
        f"ERROR: Android NDK {ndk.name} ships Vulkan headers {actual_s}, "
        f"but mpv requires >= {req_s} (use NDK 30.0.16248370 or newer).\n"
    )
    sys.exit(1)
print(f"  [OK] NDK Vulkan headers {actual_s} satisfy mpv requirement >= {req_s}")
PY
}
