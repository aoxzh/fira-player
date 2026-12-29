#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Builds and verifies an LGPLv2.1+/LGPLv3 Android arm64-v8a libmpv.so with full
# Blu-ray Disc Menu (HDMV & BD-J) support:
#   - Base recipe: Predidit/libmpv-android-video-build (LGPL `default` flavor)
#   - Added static LGPL deps: libudfread (1.2.0) + patched libbluray (1.5.1)
#   - Applied Android libbluray patches (fandangos 005..008):
#       005: aarch64 java_arch='aarch64' (supports BOTH JDK 8 & JDK 17/21 JREs)
#       006: HDMV VM INSN_BC bitwise-AND fix per BD-ROM spec (PSR25/26)
#       007: navigation.c _fill_mark() clip->angle OOB fix (verified on 1.5.1+)
#       008: BD-J synchronous image decode wait (rebuilt into BD-J JARs!)
#   - FFmpeg LGPL Blu-ray decoders/parsers: pgssub, vc1, truehd, mlp
#   - mpv: -Dgpl=false -Dlibbluray=enabled
#   - MediaKit helper: libmediakitandroidhelper.so (arm64-v8a)
#   - Strict verification: zero GPL markers, libbluray/LIBBLURAY_CP present,
#     and BOTH `lib/aarch64/server` & `lib/server` JVM paths present.

set -euo pipefail

UPSTREAM_REPO="https://github.com/Predidit/libmpv-android-video-build.git"
UPSTREAM_REF="v1.3.2"
LIBUDFREAD_REPO="https://code.videolan.org/videolan/libudfread.git"
LIBUDFREAD_VERSION="1.2.0"
LIBUDFREAD_PINNED_SHA="c3cd5cbb097924557ea4d9da1ff76a74620c51a8"
LIBBLURAY_REPO="https://code.videolan.org/videolan/libbluray.git"
LIBBLURAY_VERSION="1.5.1"
LIBBLURAY_PINNED_SHA="a24f4fad4d62893de647abc8671397747b2359dd"

WORK_DIR="$PWD/build-android-lgpl-mpv"
OUTPUT_DIR="$PWD/dist/android-lgpl-mpv"
JAVA8_HOME_OVERRIDE="${JAVA8_HOME:-}"
SKIP_BDJ_JARS=0
VERIFY_ONLY=""
REQUIRE_DOVI_RPU=0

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
                              the markers required for a verified DOVI RPU path
  --verify-only <libmpv.so>   Run strict LGPL + libbluray + JVM-path verification on an existing libmpv.so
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
    --verify-only)
      VERIFY_ONLY="${2:?missing value for --verify-only}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

verify_android_libmpv() {
  local libmpv="$1"
  if [ ! -f "$libmpv" ]; then
    echo "ERROR: libmpv.so not found at $libmpv" >&2
    return 1
  fi

  echo "== Verifying Android LGPL Blu-ray libmpv: $libmpv"
  if command -v file >/dev/null 2>&1; then
    local fdesc
    fdesc="$(file "$libmpv")"
    echo "   file: $fdesc"
    if ! grep -qi 'aarch64\|ARM aarch64' <<<"$fdesc"; then
      echo "ERROR: Expected ARM64 (aarch64) ELF binary, got: $fdesc" >&2
      return 1
    fi
  fi

  # 1. Zero GPL markers (aligned with tools/check-lgpl-mpv.ps1)
  python3 - "$libmpv" <<'PY'
import sys

path = sys.argv[1]
data = open(path, "rb").read()
forbidden = [
    b"--enable-gpl",
    b"libx264",
    b"libx265",
    b"libxvid",
    b"libdvdnav",
    b"libsmbclient",
    b"gpl=true",
    b"gpl = true",
]
hits = [tok.decode("ascii") for tok in forbidden if tok in data]
import re
for label, pat in (
    ("CONFIG_GPL=1", rb"(?m)\bCONFIG_GPL\s*[= ]\s*1\b"),
    ("gpl=true", rb"(?i)(?<![a-z_-])gpl\s*=\s*true\b"),
):
    if re.search(pat, data) and label not in hits:
        hits.append(label)
if hits:
    sys.stderr.write(
        f"ERROR: LGPL COMPLIANCE FAILURE in {path}: found GPL markers: {', '.join(hits)}\n"
    )
    sys.exit(2)

required_bluray = [b"libbluray", b"LIBBLURAY_CP"]
missing_bluray = [tok.decode("ascii") for tok in required_bluray if tok not in data]
if missing_bluray:
    sys.stderr.write(
        f"ERROR: BLU-RAY CHECK FAILURE in {path}: missing markers: {', '.join(missing_bluray)}\n"
    )
    sys.exit(3)

required_jvm_paths = [b"lib/aarch64/server", b"lib/server"]
missing_jvm = [tok.decode("ascii") for tok in required_jvm_paths if tok not in data]
if missing_jvm:
    sys.stderr.write(
        f"ERROR: JVM PATH CHECK FAILURE in {path}: missing paths: {', '.join(missing_jvm)}\n"
    )
    sys.exit(4)

if b"lib/arm/server" in data:
    sys.stderr.write(
        f"ERROR: JVM PATH CHECK FAILURE in {path}: found unpatched lib/arm/server marker (patch 005 missing!)\n"
    )
    sys.exit(5)

print(
    f"PASS: {path} verified (0 GPL markers, libbluray + LIBBLURAY_CP present, "
    "both lib/aarch64/server & lib/server JVM paths present)."
)
PY
  local py_rc=$?
  if [ "$py_rc" -ne 0 ]; then
    return "$py_rc"
  fi

  # Print all embedded lib/.../(server|client) JVM search paths for CI audit log
  echo "   Embedded JVM search paths:"
  {
    grep -aEo 'lib/[a-z0-9_]+/(server|client)' "$libmpv" || true
    grep -aEo '(jre/)?lib/(server|client)' "$libmpv" || true
  } | sort -u | sed 's/^/     - /'
}

inspect_dovi_binary_markers() {
  local libmpv="$1"
  local rpu_hit="false"
  local reshape_hit="false"

  if ! command -v strings >/dev/null 2>&1; then
    echo "WARN: 'strings' not found in PATH; cannot inspect rodata DoVi markers in $libmpv" >&2
  else
    # Drain strings into a temp file (never pipe into grep -q under set -euo pipefail -> SIGPIPE 141).
    local strings_tmp
    strings_tmp="$(mktemp)"
    if strings "$libmpv" > "$strings_tmp"; then
      if grep -E 'pl_hdr_metadata_from_dovi_rpu|pl_shader_dovi_reshape|dovi_reshape|dolby_vision_reshape|ipt_pq|IPT-PQ' "$strings_tmp" >/dev/null; then
        reshape_hit="true"
      fi
      if grep -E 'ff_dovi_rpu_parse|Invalid Dolby Vision RPU|dovi_rpudec|dovi_rpu_parse' "$strings_tmp" >/dev/null; then
        rpu_hit="true"
      fi
    fi
    rm -f "$strings_tmp"
  fi

  local readelf_bin=""
  if command -v readelf >/dev/null 2>&1; then
    readelf_bin="readelf"
  elif command -v llvm-readelf >/dev/null 2>&1; then
    readelf_bin="llvm-readelf"
  fi

  local nm_bin=""
  if command -v nm >/dev/null 2>&1; then
    nm_bin="nm"
  elif command -v llvm-nm >/dev/null 2>&1; then
    nm_bin="llvm-nm"
  fi

  local sym_tmp=""
  if [ -n "$readelf_bin" ]; then
    sym_tmp="$(mktemp)"
    "$readelf_bin" -sW "$libmpv" > "$sym_tmp" 2>/dev/null || true
  elif [ -n "$nm_bin" ]; then
    sym_tmp="$(mktemp)"
    "$nm_bin" -D "$libmpv" > "$sym_tmp" 2>/dev/null || true
    "$nm_bin" "$libmpv" >> "$sym_tmp" 2>/dev/null || true
  fi
  if [ -n "$sym_tmp" ]; then
    if grep -E '(^|[^A-Za-z0-9_])ff_dovi_rpu_parse([^A-Za-z0-9_]|$)' "$sym_tmp" >/dev/null; then
      rpu_hit="true"
    fi
    if grep -E '(^|[^A-Za-z0-9_])(pl_hdr_metadata_from_dovi_rpu|pl_shader_dovi_reshape)([^A-Za-z0-9_]|$)' "$sym_tmp" >/dev/null; then
      reshape_hit="true"
      rpu_hit="true"
    fi
    rm -f "$sym_tmp"
  fi

  printf '%s %s\n' "$rpu_hit" "$reshape_hit"
}

verify_dovi_companion_manifest() {
  local libmpv="$1"
  local lib_dir manifest=""
  lib_dir="$(cd "$(dirname "$libmpv")" && pwd)"
  if [ -s "$lib_dir/fira-dovi-capability-manifest.txt" ]; then
    manifest="$lib_dir/fira-dovi-capability-manifest.txt"
  elif [ -s "$lib_dir/../fira-dovi-capability-manifest.txt" ]; then
    manifest="$lib_dir/../fira-dovi-capability-manifest.txt"
  else
    echo "ERROR: --require-dovi-rpu passed with --verify-only, but companion fira-dovi-capability-manifest.txt was not found beside $libmpv or its parent directory." >&2
    return 1
  fi

  python3 - "$manifest" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
kv = {}
for line in path.read_text(encoding="utf-8").splitlines():
    line = line.strip()
    if not line or "=" not in line:
        continue
    k, v = line.split("=", 1)
    kv[k.strip()] = v.strip()

if kv.get("schema") != "fira.dovi-capability.v1":
    sys.stderr.write(f"ERROR: Unexpected DoVi capability manifest schema in {path}: {kv.get('schema')!r}\n")
    sys.exit(1)

required = (
    "ffmpeg_config_dovi_rpudec",
    "ffmpeg_dovi_rpu_object",
    "libplacebo_dovi_enabled",
    "binary_dovi_rpu_markers",
    "binary_libplacebo_reshape_markers",
)
missing = [k for k in required if kv.get(k) != "true"]
if missing:
    sys.stderr.write(
        f"ERROR: Companion DoVi capability manifest {path} is unverified for: {', '.join(missing)}\n"
    )
    sys.exit(1)
print(f"PASS: Companion DoVi capability manifest verified: {path}")
PY
  local manifest_rc=$?
  if [ "$manifest_rc" -ne 0 ]; then
    return "$manifest_rc"
  fi

  local rpu_hit reshape_hit
  read -r rpu_hit reshape_hit < <(inspect_dovi_binary_markers "$libmpv")
  if [ "$rpu_hit" != "true" ] || [ "$reshape_hit" != "true" ]; then
    echo "ERROR: --require-dovi-rpu failed binary verification for $libmpv (binary_dovi_rpu_markers=$rpu_hit, binary_libplacebo_reshape_markers=$reshape_hit)" >&2
    return 1
  fi
  echo "PASS: Binary DoVi RPU + libplacebo reshape markers verified in $libmpv"
}

if [ -n "$VERIFY_ONLY" ]; then
  verify_android_libmpv "$VERIFY_ONLY"
  if [ "$REQUIRE_DOVI_RPU" = "1" ]; then
    verify_dovi_companion_manifest "$VERIFY_ONLY"
  fi
  exit 0
fi

# Strictly refuse any GPL build override
unset ENCODERS_GPL || true

# Resolve Android SDK & NDK on host
HOST_ANDROID_SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$HOST_ANDROID_SDK" ] || [ ! -d "$HOST_ANDROID_SDK" ]; then
  echo "ERROR: ANDROID_HOME / ANDROID_SDK_ROOT must point to a valid Android SDK directory." >&2
  exit 1
fi

HOST_ANDROID_NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
if [ -z "$HOST_ANDROID_NDK" ] || [ ! -d "$HOST_ANDROID_NDK" ]; then
  if [ -d "$HOST_ANDROID_SDK/ndk" ]; then
    HOST_ANDROID_NDK="$(ls -d "$HOST_ANDROID_SDK"/ndk/* 2>/dev/null | sort -V | tail -n1 || true)"
  fi
fi
if [ -z "$HOST_ANDROID_NDK" ] || [ ! -d "$HOST_ANDROID_NDK" ]; then
  echo "ERROR: Android NDK not found. Set ANDROID_NDK_HOME or install NDK under \$ANDROID_HOME/ndk/." >&2
  exit 1
fi

NDK_VERSION_NAME="$(basename "$HOST_ANDROID_NDK")"
echo "== Android SDK: $HOST_ANDROID_SDK"
echo "== Android NDK: $HOST_ANDROID_NDK (v_ndk=$NDK_VERSION_NAME)"

# Fail fast if host Meson is older than 1.7.0: Meson 1.3.x uses compiler.run() in
# VulkanDependencySystem and reports "unknown version" when cross-compiling, which
# breaks mpv's dependency('vulkan', version: '>= 1.4.309') check. Upstream v1.3.2
# CI uses Meson 1.7.0 (compile-time compute_int() on VK_HEADER_VERSION_COMPLETE).
if ! command -v meson >/dev/null 2>&1; then
  echo "ERROR: meson >= 1.7.0 is required but 'meson' was not found in PATH." >&2
  exit 1
fi
MESON_VERSION="$(meson --version)"
echo "== Meson: $MESON_VERSION ($(command -v meson))"
python3 - "$MESON_VERSION" <<'PY'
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

mkdir -p "$WORK_DIR" "$OUTPUT_DIR"
WORK_DIR="$(cd "$WORK_DIR" && pwd)"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"

git_clone_retry() {
  local ref="$1" repo="$2" dest="$3"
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
      echo "ERROR: git clone $repo ($ref) failed after 3 attempts" >&2
      return 1
    fi
    echo "WARN: git clone $repo ($ref) attempt $attempt failed; retrying in $((attempt * 5))s..." >&2
    sleep $((attempt * 5))
  done
}

verify_pinned_git_sha() {
  local dir="$1" expected="$2" label="$3"
  local actual
  actual="$(git -C "$dir" rev-parse HEAD)"
  if [ "$actual" != "$expected" ]; then
    echo "ERROR: $label commit SHA mismatch (expected $expected, got $actual)" >&2
    exit 1
  fi
  echo "  [OK] $label commit SHA verified ($actual)"
}

write_dovi_capability_manifest() {
  local source_root="$1" libmpv="$2" output="$3"
  local ffmpeg_config_dovi_rpudec="false"
  local ffmpeg_dovi_rpu_object="false"
  local libplacebo_dovi_enabled="false"
  local binary_dovi_rpu_markers="false"
  local binary_libplacebo_reshape_markers="false"

  # 1. Check generated FFmpeg config headers strictly for CONFIG_DOVI_RPUDEC=1 (never 0 or comments).
  if [ -d "$source_root/deps/ffmpeg" ]; then
    local ff_cfg
    while IFS= read -r ff_cfg; do
      if grep -E '^#define[[:space:]]+CONFIG_DOVI_RPUDEC[[:space:]]+1$' "$ff_cfg" >/dev/null; then
        ffmpeg_config_dovi_rpudec="true"
        break
      fi
    done < <(find "$source_root/deps/ffmpeg" -maxdepth 4 -type f \( -name 'config_components.h' -o -name 'config.h' \) 2>/dev/null || true)

    # 2. Check compiled FFmpeg RPU object files (avoid encoder-only dovi_rpuenc.o).
    if [ -n "$(find "$source_root/deps/ffmpeg" -maxdepth 5 -type f \( -name 'dovi_rpu.o' -o -name 'dovi_rpudec.o' -o -name 'dovi_rpu_dec.o' \) 2>/dev/null | head -n1)" ]; then
      ffmpeg_dovi_rpu_object="true"
    fi
  fi

  # Also check unstripped libavcodec.a symbol table if available.
  if [ "$ffmpeg_dovi_rpu_object" != "true" ] && [ -f "$source_root/prefix/arm64-v8a/lib/libavcodec.a" ]; then
    local ar_nm=""
    if command -v nm >/dev/null 2>&1; then
      ar_nm="nm"
    elif command -v llvm-nm >/dev/null 2>&1; then
      ar_nm="llvm-nm"
    fi
    if [ -n "$ar_nm" ]; then
      local nm_out
      nm_out="$(mktemp)"
      "$ar_nm" --defined-only "$source_root/prefix/arm64-v8a/lib/libavcodec.a" > "$nm_out" 2>/dev/null || true
      if grep -E '(^|[^A-Za-z0-9_])ff_dovi_rpu_parse([^A-Za-z0-9_]|$)' "$nm_out" >/dev/null; then
        ffmpeg_dovi_rpu_object="true"
      fi
      rm -f "$nm_out"
    fi
  fi

  # 3. Check generated libplacebo config.h / meson logs / build options (not raw source comments).
  local pl_cfg
  while IFS= read -r pl_cfg; do
    if grep -E '^#define[[:space:]]+PL_HAVE_(LIB)?DOVI[[:space:]]+1$' "$pl_cfg" >/dev/null; then
      libplacebo_dovi_enabled="true"
      break
    fi
  done < <(
    {
      if [ -d "$source_root/deps/libplacebo" ]; then
        find "$source_root/deps/libplacebo" -maxdepth 5 -type f -name 'config.h' 2>/dev/null || true
      fi
      if [ -d "$source_root/prefix" ]; then
        find "$source_root/prefix" -maxdepth 5 -type f -path '*/libplacebo/config.h' 2>/dev/null || true
      fi
    } | sort -u
  )
  if [ "$libplacebo_dovi_enabled" != "true" ] && [ -d "$source_root/deps/libplacebo" ]; then
    local pl_log
    while IFS= read -r pl_log; do
      if grep -E '^[[:space:]]*(lib)?dovi[[:space:]]*:[[:space:]]*(YES|true)[[:space:]]*$' "$pl_log" >/dev/null; then
        libplacebo_dovi_enabled="true"
        break
      fi
    done < <(find "$source_root/deps/libplacebo" -maxdepth 4 -type f -name 'meson-log.txt' 2>/dev/null || true)
    if [ "$libplacebo_dovi_enabled" != "true" ]; then
      local pl_opts
      while IFS= read -r pl_opts; do
        if python3 - "$pl_opts" <<'PY'
import json, sys
try:
    opts = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    sys.exit(1)
for opt in opts if isinstance(opts, list) else []:
    if opt.get("name") in ("dovi", "libdovi") and str(opt.get("value", "")).lower() in ("enabled", "true"):
        sys.exit(0)
sys.exit(1)
PY
        then
          libplacebo_dovi_enabled="true"
          break
        fi
      done < <(find "$source_root/deps/libplacebo" -maxdepth 4 -type f -name 'intro-buildoptions.json' 2>/dev/null || true)
    fi
  fi

  # 4. Check ELF dynamic/symbol/rodata markers without SIGPIPE.
  read -r binary_dovi_rpu_markers binary_libplacebo_reshape_markers < <(inspect_dovi_binary_markers "$libmpv")

  cat > "$output" <<EOF
schema=fira.dovi-capability.v1
source_root=$(basename "$source_root")
libmpv=$(basename "$libmpv")
ffmpeg_config_dovi_rpudec=$ffmpeg_config_dovi_rpudec
ffmpeg_dovi_rpu_object=$ffmpeg_dovi_rpu_object
libplacebo_dovi_enabled=$libplacebo_dovi_enabled
binary_dovi_rpu_markers=$binary_dovi_rpu_markers
binary_libplacebo_reshape_markers=$binary_libplacebo_reshape_markers
rpu_runtime_verified=false
pixel_output_verified=false
EOF

  if [ "$REQUIRE_DOVI_RPU" = "1" ] && {
    [ "$ffmpeg_config_dovi_rpudec" != "true" ] ||
    [ "$ffmpeg_dovi_rpu_object" != "true" ] ||
    [ "$libplacebo_dovi_enabled" != "true" ] ||
    [ "$binary_dovi_rpu_markers" != "true" ] ||
    [ "$binary_libplacebo_reshape_markers" != "true" ];
  }; then
    echo "ERROR: requested verified DOVI RPU build, but one or more capability markers are missing" >&2
    cat "$output" >&2
    return 1
  fi
  echo "== DOVI capability manifest"
  cat "$output"
}

git_sync_ref() {
  local ref="$1" repo="$2" dest="$3"
  if [ ! -d "$dest/.git" ]; then
    git_clone_retry "$ref" "$repo" "$dest"
    return 0
  fi
  for attempt in 1 2 3; do
    if git -C "$dest" fetch --depth 1 origin "$ref" && git -C "$dest" checkout -f FETCH_HEAD; then
      git -C "$dest" reset --hard FETCH_HEAD
      return 0
    fi
    if [ "$attempt" -eq 3 ]; then
      echo "WARN: git fetch $repo ($ref) failed after 3 attempts; re-cloning cleanly..." >&2
      git_clone_retry "$ref" "$repo" "$dest"
      return 0
    fi
    echo "WARN: git fetch $repo ($ref) attempt $attempt failed; retrying in $((attempt * 5))s..." >&2
    sleep $((attempt * 5))
  done
}

UPSTREAM_DIR="$WORK_DIR/libmpv-android-video-build"
git_sync_ref "$UPSTREAM_REF" "$UPSTREAM_REPO" "$UPSTREAM_DIR"

BS_DIR="$UPSTREAM_DIR/buildscripts"
cd "$BS_DIR"

# Link host Android SDK/NDK into buildscripts/sdk/android-sdk-linux without re-downloading SDK
mkdir -p sdk
rm -rf sdk/android-sdk-linux
ln -s "$HOST_ANDROID_SDK" sdk/android-sdk-linux
if [ ! -d "sdk/android-sdk-linux/ndk/$NDK_VERSION_NAME" ]; then
  mkdir -p sdk/android-sdk-linux/ndk
  ln -s "$HOST_ANDROID_NDK" "sdk/android-sdk-linux/ndk/$NDK_VERSION_NAME"
fi

# Strip sudo invocations so script works cleanly in containers and non-sudo environments
sed -i -e 's/\bsudo[[:space:]]\+//g' build.sh bundle_default.sh 2>/dev/null || true

# Point upstream depinfo.sh at our host NDK version
sed -i -E "s|^v_ndk=.*|v_ndk=${NDK_VERSION_NAME}|" include/depinfo.sh

echo "== Downloading upstream LGPL dependencies..."
chmod +x include/download-deps.sh patch.sh build.sh
./include/download-deps.sh
./patch.sh

# Fail fast if the selected Android NDK ships Vulkan headers older than mpv requires.
python3 - "$HOST_ANDROID_NDK" "$BS_DIR/deps/mpv/meson.build" <<'PY'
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

# ---------------------------------------------------------------------------
# Fetch & patch libudfread (LGPLv2.1+) and libbluray (LGPLv2.1+)
# ---------------------------------------------------------------------------
echo "== Fetching libudfread ${LIBUDFREAD_VERSION} (LGPLv2.1+)..."
git_sync_ref "$LIBUDFREAD_VERSION" "$LIBUDFREAD_REPO" deps/libudfread
if [ "$LIBUDFREAD_VERSION" = "1.2.0" ]; then
  verify_pinned_git_sha deps/libudfread "$LIBUDFREAD_PINNED_SHA" "libudfread 1.2.0"
fi

echo "== Fetching libbluray ${LIBBLURAY_VERSION} (LGPLv2.1+)..."
git_sync_ref "$LIBBLURAY_VERSION" "$LIBBLURAY_REPO" deps/libbluray
git -C deps/libbluray clean -fdx
if [ "$LIBBLURAY_VERSION" = "1.5.1" ]; then
  verify_pinned_git_sha deps/libbluray "$LIBBLURAY_PINNED_SHA" "libbluray 1.5.1"
fi

echo "== Applying fandangos Android Blu-ray patches (005..008) to libbluray..."
python3 - "$BS_DIR/deps/libbluray" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])

# --- Patch 005: 005-aarch64-java-arch ---
# Upstream libbluray meson.build maps aarch64 -> java_arch='arm', breaking
# OpenJDK 8 lib/aarch64/server/libjvm.so lookup on arm64-v8a.
meson_file = root / "meson.build"
meson_src = meson_file.read_text(encoding="utf-8")
old_005 = "elif host_machine.cpu_family() == 'aarch64'\n    java_arch = 'arm'"
new_005 = "elif host_machine.cpu_family() == 'aarch64'\n    java_arch = 'aarch64'"
if old_005 in meson_src:
    meson_file.write_text(meson_src.replace(old_005, new_005, 1), encoding="utf-8")
elif new_005 not in meson_src:
    raise RuntimeError("Patch 005 failed: unexpected aarch64 java_arch block in meson.build")
print("  [OK] 005-aarch64-java-arch applied")

# --- Patch 006: 006-all-hdmv-bc-compare ---
# Fix HDMV VM INSN_BC bit-compare to BD-ROM spec bitwise AND !(dst & src).
# Handles both 1.5.0 (`!!(dst & ~src)`) and 1.5.1 (`!!(src & ~dst)`).
vm_file = root / "src/libbluray/hdmv/hdmv_vm.c"
vm_src = vm_file.read_text(encoding="utf-8")
new_006 = "case INSN_BC: p->pc += !(dst & src); break;"
patched_006 = False
for old_006 in (
    "case INSN_BC: p->pc += !!(dst & ~src); break;",
    "case INSN_BC: p->pc += !!(src & ~dst); break;",
):
    if old_006 in vm_src:
        vm_file.write_text(vm_src.replace(old_006, new_006, 1), encoding="utf-8")
        patched_006 = True
        break
if not patched_006 and new_006 not in vm_src:
    raise RuntimeError("Patch 006 failed: INSN_BC line not found in hdmv_vm.c")
print("  [OK] 006-all-hdmv-bc-compare applied")

# --- Patch 007: 007-all-navigation-angle-oob ---
# Fix out-of-bounds read in _fill_mark(): clip[title->angle] -> clip[clip->angle].
# Already merged upstream in 1.5.1; patch if 1.5.0 and verify either way.
nav_file = root / "src/libbluray/bdnav/navigation.c"
nav_src = nav_file.read_text(encoding="utf-8")
old_007 = "title->pl->play_item[mark->clip_ref].clip[title->angle].stc_id"
new_007 = "title->pl->play_item[mark->clip_ref].clip[clip->angle].stc_id"
if old_007 in nav_src:
    nav_file.write_text(nav_src.replace(old_007, new_007, 1), encoding="utf-8")
    print("  [OK] 007-all-navigation-angle-oob applied")
elif new_007 in nav_src:
    print("  [OK] 007-all-navigation-angle-oob already present in upstream source")
else:
    raise RuntimeError("Patch 007 failed: _fill_mark stc_id lookup not found in navigation.c")

# --- Patch 008: 008-all-bdj-await-image-decode ---
# Wait up to 2000ms for BD-J AWT image decode completion outside BDRootWindow lock
# so Xlets drawing immediately after getImage() with null ImageObserver don't drop menus.
gb_file = root / "src/libbluray/bdj/java/java/awt/BDGraphicsBase.java"
gb_src = gb_file.read_text(encoding="utf-8")
if "protected static void awaitImage(Image img)" not in gb_src:
    anchor1 = """        return drawImageN(img, dx1, dy1, dx2 - dx1, dy2 - dy1,
                          sx1, sy1, sx2 - sx1, sy2 - sy1,
                          flipX, flipY, bg, observer);
    }"""
    repl1 = anchor1 + """

    /* How long a draw may wait for an image to finish decoding. BD-J assets
       are local files of a few MB, so this only ever covers the decode. */
    private static final long IMAGE_WAIT_MS = 2000;

    protected static void awaitImage(Image img) {
        if (img instanceof BDImageConsumer)
            ((BDImageConsumer)img).waitForCompletion(IMAGE_WAIT_MS);
    }"""
    if anchor1 not in gb_src:
        raise RuntimeError("Patch 008 failed: anchor1 missing in BDGraphicsBase.java")
    gb_src = gb_src.replace(anchor1, repl1, 1)

    anchor2 = """        if (bdImage instanceof BDImageConsumer) {
            BDImageConsumer consumer = (BDImageConsumer)bdImage;
            if (!consumer.isComplete(observer)) {"""
    repl2 = """        if (bdImage instanceof BDImageConsumer) {
            BDImageConsumer consumer = (BDImageConsumer)bdImage;
            if (!consumer.isComplete(null))
                consumer.waitForCompletion(IMAGE_WAIT_MS);
            if (!consumer.isComplete(observer)) {"""
    if anchor2 not in gb_src:
        raise RuntimeError("Patch 008 failed: anchor2 missing in BDGraphicsBase.java")
    gb_src = gb_src.replace(anchor2, repl2, 1)
    gb_file.write_text(gb_src, encoding="utf-8")

ic_file = root / "src/libbluray/bdj/java/java/awt/BDImageConsumer.java"
ic_src = ic_file.read_text(encoding="utf-8")
if "public synchronized boolean waitForCompletion(long timeoutMs)" not in ic_src:
    anchor_ic = "    public void imageComplete(int stat) {"
    repl_ic = """    public synchronized boolean waitForCompletion(long timeoutMs) {
        startProduction();
        final int done = ImageObserver.ALLBITS | ImageObserver.ERROR | ImageObserver.ABORT;
        long deadline = System.currentTimeMillis() + timeoutMs;
        while ((status & done) == 0) {
            long left = deadline - System.currentTimeMillis();
            if (left <= 0)
                break;
            try {
                wait(left);
            } catch (InterruptedException ie) {
                Thread.currentThread().interrupt();
                break;
            }
        }
        return (status & ImageObserver.ALLBITS) != 0;
    }

    public synchronized void imageComplete(int stat) {
        imageCompleteImpl(stat);
        notifyAll();
    }

    private void imageCompleteImpl(int stat) {"""
    if anchor_ic not in ic_src:
        raise RuntimeError("Patch 008 failed: imageComplete anchor missing in BDImageConsumer.java")
    ic_file.write_text(ic_src.replace(anchor_ic, repl_ic, 1), encoding="utf-8")

wg_file = root / "src/libbluray/bdj/java/java/awt/BDWindowGraphics.java"
wg_src = wg_file.read_text(encoding="utf-8")
if "awaitImage(img);" not in wg_src:
    anchor_wg = """        if (window == null) return true;

        synchronized (window) {"""
    repl_wg = """        if (window == null) return true;

        /* Wait for image decode outside the BDRootWindow monitor to avoid deadlock. */
        awaitImage(img);

        synchronized (window) {"""
    if anchor_wg not in wg_src:
        raise RuntimeError("Patch 008 failed: synchronized(window) anchor missing in BDWindowGraphics.java")
    wg_file.write_text(wg_src.replace(anchor_wg, repl_wg, 1), encoding="utf-8")

print("  [OK] 008-all-bdj-await-image-decode applied")
PY

# ---------------------------------------------------------------------------
# Inject libudfread & libbluray buildscripts, wire depinfo/ffmpeg/mpv
# ---------------------------------------------------------------------------
cat > scripts/libudfread.sh <<'EOF'
#!/bin/bash -e

. ../../include/depinfo.sh
. ../../include/path.sh

build=_build$ndk_suffix

if [ "$1" == "build" ]; then
	true
elif [ "$1" == "clean" ]; then
	rm -rf "$build"
	exit 0
else
	exit 255
fi

unset CC CXX # meson reads compilers from crossfile.txt

rm -rf "$build"
meson setup "$build" --cross-file "$prefix_dir"/crossfile.txt \
	--buildtype=release \
	--default-library=static \
	-Dembed_udfread=false \
	-Denable_examples=false

ninja -C "$build" -j"$cores"
DESTDIR="$prefix_dir" ninja -C "$build" install

if ! pkg-config --exists libudfread; then
	echo "ERROR: libudfread install missing pkg-config package: libudfread (PKG_CONFIG_LIBDIR=${PKG_CONFIG_LIBDIR:-})" >&2
	exit 1
fi
EOF
chmod +x scripts/libudfread.sh

cat > scripts/libbluray.sh <<'EOF'
#!/bin/bash -e

. ../../include/depinfo.sh
. ../../include/path.sh

build=_build$ndk_suffix

if [ "$1" == "build" ]; then
	true
elif [ "$1" == "clean" ]; then
	rm -rf "$build"
	exit 0
else
	exit 255
fi

unset CC CXX # meson reads compilers from crossfile.txt

# Verify transitive static deps (built by ffmpeg/libass/libudfread) are visible to pkg-config.
for pc in freetype2 libxml-2.0 libudfread; do
	if ! pkg-config --exists "$pc"; then
		echo "ERROR: libbluray build missing required pkg-config package: $pc" >&2
		exit 1
	fi
done

rm -rf "$build"
meson setup "$build" --cross-file "$prefix_dir"/crossfile.txt \
	--buildtype=release \
	--default-library=static \
	-Denable_docs=false \
	-Denable_tools=false \
	-Denable_examples=false \
	-Dbdj_jar=disabled \
	-Dembed_udfread=false \
	-Dfontconfig=disabled \
	-Dfreetype=enabled \
	-Dlibxml2=enabled

ninja -C "$build" -j"$cores"
DESTDIR="$prefix_dir" ninja -C "$build" install
EOF
chmod +x scripts/libbluray.sh

echo "== Wiring libudfread, libbluray, LGPL Blu-ray FFmpeg codecs, and mpv -Dlibbluray=enabled..."
python3 - "$BS_DIR" <<'PY'
from pathlib import Path
import sys

bs = Path(sys.argv[1])

# 1. depinfo.sh: add dep_libudfread, dep_libbluray, and add libbluray to LGPL dep_mpv.
# Note: dep_mpv builds ffmpeg (which builds libxml2) and libass (which builds freetype)
# before libbluray; omitting freetype/libxml2 from dep_libbluray prevents build.sh from
# re-invoking upstream scripts/freetype.sh (which lacks `rm -rf $build` and crashes Meson).
depinfo = bs / "include/depinfo.sh"
text = depinfo.read_text(encoding="utf-8")
if "dep_libudfread=" not in text:
    text += "\ndep_libudfread=()\ndep_libbluray=(libudfread)\n"
target_mpv = "dep_mpv=(ffmpeg libass libplacebo)"
if target_mpv in text:
    text = text.replace(target_mpv, "dep_mpv=(ffmpeg libass libplacebo libbluray)", 1)
elif "dep_mpv=(ffmpeg libass libplacebo libbluray)" not in text:
    raise RuntimeError("Could not locate non-GPL dep_mpv in include/depinfo.sh")
depinfo.write_text(text, encoding="utf-8")

# 2. scripts/ffmpeg.sh from LGPL flavors/default.sh + Blu-ray LGPL decoders/parsers
default_ff = (bs / "flavors/default.sh").read_text(encoding="utf-8")
for required in ("--disable-gpl", "--disable-nonfree", "--enable-version3"):
    if required not in default_ff:
        raise RuntimeError(f"Expected {required} in flavors/default.sh")
if "--enable-gpl" in default_ff:
    raise RuntimeError("Unexpected --enable-gpl in flavors/default.sh")

bluray_ff_flags = """\t--enable-decoder=pgssub \\
\t--enable-decoder=vc1 \\
\t--enable-parser=vc1 \\
\t--enable-decoder=truehd \\
\t--enable-decoder=mlp \\
\t--enable-parser=mlp \\
\t\\
\t--enable-network"""
if "--enable-decoder=pgssub" not in default_ff:
    if "\t--enable-network" not in default_ff:
        raise RuntimeError("Could not find --enable-network anchor in flavors/default.sh")
    default_ff = default_ff.replace("\t--enable-network", bluray_ff_flags, 1)
ffmpeg_sh = bs / "scripts/ffmpeg.sh"
ffmpeg_sh.write_text(default_ff, encoding="utf-8")

# 3. scripts/mpv.sh: enforce -Dgpl=false and enable -Dlibbluray=enabled
mpv_sh = bs / "scripts/mpv.sh"
mpv_text = mpv_sh.read_text(encoding="utf-8")
if "-Dgpl=false" not in mpv_text:
    raise RuntimeError("Expected -Dgpl=false in scripts/mpv.sh")
if "-Dlibbluray=enabled" not in mpv_text:
    anchor = "-Dmanpage-build=disabled"
    if anchor not in mpv_text:
        raise RuntimeError("Could not find meson anchor in scripts/mpv.sh")
    mpv_text = mpv_text.replace(anchor, anchor + " \\\n\t-Dlibbluray=enabled", 1)
mpv_sh.write_text(mpv_text, encoding="utf-8")
print("  [OK] depinfo.sh, scripts/ffmpeg.sh, and scripts/mpv.sh patched")
PY
chmod +x scripts/ffmpeg.sh scripts/mpv.sh

# ---------------------------------------------------------------------------
# Cross-compile LGPL libmpv.so for arm64-v8a
# ---------------------------------------------------------------------------
echo "== Building arm64-v8a LGPL libmpv.so with libbluray + libudfread..."
./build.sh --arch arm64 mpv

BUILT_LIBMPV="$BS_DIR/prefix/arm64-v8a/lib/libmpv.so"
if [ ! -f "$BUILT_LIBMPV" ]; then
  BUILT_LIBMPV="$BS_DIR/prefix/arm64-v8a/usr/local/lib/libmpv.so"
fi
verify_android_libmpv "$BUILT_LIBMPV"

# ---------------------------------------------------------------------------
# Build libmediakitandroidhelper.so (arm64-v8a) required by media_kit hook
# ---------------------------------------------------------------------------
echo "== Building libmediakitandroidhelper.so (arm64-v8a)..."
pushd deps/media-kit-android-helper >/dev/null
chmod +x gradlew
for attempt in 1 2 3; do
  if ANDROID_HOME="$HOST_ANDROID_SDK" ANDROID_SDK_ROOT="$HOST_ANDROID_SDK" ./gradlew --no-daemon assembleRelease; then
    break
  fi
  if [ "$attempt" -eq 3 ]; then
    echo "ERROR: media-kit-android-helper Gradle build failed after 3 attempts" >&2
    exit 1
  fi
  echo "WARN: media-kit-android-helper Gradle attempt $attempt failed; retrying in $((attempt * 15))s..." >&2
  sleep $((attempt * 15))
done
HELPER_APK="app/build/outputs/apk/release/app-release.apk"
unzip -o "$HELPER_APK" "lib/arm64-v8a/libmediakitandroidhelper.so" -d app/build/outputs/apk/release >/dev/null
BUILT_HELPER="$PWD/app/build/outputs/apk/release/lib/arm64-v8a/libmediakitandroidhelper.so"
test -s "$BUILT_HELPER"
if command -v file >/dev/null 2>&1; then
  helper_desc="$(file "$BUILT_HELPER")"
  echo "   helper file: $helper_desc"
  if ! grep -qi 'aarch64\|ARM aarch64' <<<"$helper_desc"; then
    echo "ERROR: Expected ARM64 (aarch64) libmediakitandroidhelper.so, got: $helper_desc" >&2
    exit 1
  fi
fi
popd >/dev/null

# ---------------------------------------------------------------------------
# Rebuild BD-J JARs from the SAME patched libbluray source tree (patch 008!)
# ---------------------------------------------------------------------------
mkdir -p "$OUTPUT_DIR/arm64-v8a" "$OUTPUT_DIR/bdj"
cp -f "$BUILT_LIBMPV" "$OUTPUT_DIR/arm64-v8a/libmpv.so"
cp -f "$BUILT_HELPER" "$OUTPUT_DIR/arm64-v8a/libmediakitandroidhelper.so"
write_dovi_capability_manifest \
  "$BS_DIR" \
  "$OUTPUT_DIR/arm64-v8a/libmpv.so" \
  "$OUTPUT_DIR/fira-dovi-capability-manifest.txt"

if [ "$SKIP_BDJ_JARS" != "1" ]; then
  if ! command -v ant >/dev/null 2>&1; then
    echo "ERROR: 'ant' is required to rebuild patched BD-J JARs (or pass --skip-bdj-jars)." >&2
    exit 1
  fi
  BDJ_JDK="${JAVA8_HOME_OVERRIDE:-${JAVA_HOME:-}}"
  if [ -z "$BDJ_JDK" ] || [ ! -x "$BDJ_JDK/bin/javac" ]; then
    echo "ERROR: Set --java8-home or JAVA8_HOME to a JDK 8 installation to build BD-J JARs." >&2
    exit 1
  fi

  echo "== Rebuilding patched BD-J JARs from deps/libbluray using $BDJ_JDK..."
  BDJ_BUILD_TMP="$WORK_DIR/bdj-ant-build"
  rm -rf "$BDJ_BUILD_TMP"
  mkdir -p "$BDJ_BUILD_TMP"

  JAVAC_VER="$("$BDJ_JDK/bin/javac" -version 2>&1 | head -n1)"
  echo "   javac: $JAVAC_VER"
  JAVA_VER_BDJ="1.4"
  JAVA_VER_ASM="1.5"
  JAVAC_ARG="-Xlint:-deprecation"
  if grep -Eq 'javac (1[89]|[2-9][0-9])\.' <<<"$JAVAC_VER"; then
    JAVA_VER_BDJ="1.8"
    JAVA_VER_ASM="1.8"
    JAVAC_ARG="-Xlint:-removal"
  elif grep -Eq 'javac 1[2-7]\.' <<<"$JAVAC_VER"; then
    JAVA_VER_BDJ="1.7"
    JAVA_VER_ASM="1.7"
  elif grep -Eq 'javac (9|10|11)\.' <<<"$JAVAC_VER"; then
    JAVA_VER_BDJ="1.6"
    JAVA_VER_ASM="1.6"
  fi

  JAVA_HOME="$BDJ_JDK" PATH="$BDJ_JDK/bin:$PATH" ant -f "$BS_DIR/deps/libbluray/src/libbluray/bdj/build.xml" \
    -Dbuild="$BDJ_BUILD_TMP" \
    -Ddist="$OUTPUT_DIR/bdj" \
    -Dbootclasspath="" \
    -Dsrc_awt=":java-j2se:java-build-support" \
    -Djavac_path="$BDJ_JDK/bin/javac" \
    -Djavac_arg="$JAVAC_ARG" \
    -Dversion="j2se-${LIBBLURAY_VERSION}" \
    -Djava_version_asm="$JAVA_VER_ASM" \
    -Djava_version_bdj="$JAVA_VER_BDJ"

  J2SE_JAR="$OUTPUT_DIR/bdj/libbluray-j2se-${LIBBLURAY_VERSION}.jar"
  AWT_JAR="$OUTPUT_DIR/bdj/libbluray-awt-j2se-${LIBBLURAY_VERSION}.jar"
  test -s "$J2SE_JAR"
  test -s "$AWT_JAR"

  # Verify patch 008 actually landed in compiled bytecode of libbluray-awt-j2se-*.jar
  # Avoid grep -q under set -euo pipefail (SIGPIPE 141 when javap output exceeds pipe buffer).
  if [ -x "$BDJ_JDK/bin/javap" ]; then
    "$BDJ_JDK/bin/javap" -cp "$AWT_JAR" java.awt.BDImageConsumer | grep 'waitForCompletion' >/dev/null || {
      echo "ERROR: Patched BDImageConsumer.waitForCompletion not found in $AWT_JAR!" >&2
      exit 1
    }
    echo "PASS: Verified patch 008 (BDImageConsumer.waitForCompletion) in $AWT_JAR"
  fi

  tar -C "$OUTPUT_DIR/bdj" -czf \
    "$OUTPUT_DIR/fira-bdj-jars-android-${LIBBLURAY_VERSION}.tar.gz" \
    "libbluray-j2se-${LIBBLURAY_VERSION}.jar" \
    "libbluray-awt-j2se-${LIBBLURAY_VERSION}.jar"
fi

# Package media_kit-ready arm64-v8a native bundle (strictly .so files only;
# companion manifest stays at $OUTPUT_DIR/fira-dovi-capability-manifest.txt).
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

echo "== Build & verification complete! Artifacts in $OUTPUT_DIR:"
cat "$OUTPUT_DIR/SHA256SUMS.txt"
