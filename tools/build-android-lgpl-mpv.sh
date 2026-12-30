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
UPSTREAM_PINNED_SHA="6e68b9fcd1724572d792bb73b93a4bb1a6c15f95"
LIBUDFREAD_REPO="https://code.videolan.org/videolan/libudfread.git"
LIBUDFREAD_VERSION="1.2.0"
LIBUDFREAD_PINNED_SHA="c3cd5cbb097924557ea4d9da1ff76a74620c51a8"
LIBBLURAY_REPO="https://code.videolan.org/videolan/libbluray.git"
LIBBLURAY_VERSION="1.5.1"
LIBBLURAY_PINNED_SHA="a24f4fad4d62893de647abc8671397747b2359dd"
LIBDOVI_VERSION="3.5.0"
LIBDOVI_COMMIT="c0de503453dc05ad6de34052c227e9dd5d6391a0"
LIBDOVI_URL="https://github.com/quietvoid/dovi_tool/archive/refs/tags/libdovi-3.5.0.tar.gz"
LIBDOVI_SHA256="5bf61b3da2fe1a185d87bc35e4e75e6f87236bf52ab282503376df911cb19207"

WORK_DIR="$PWD/build-android-lgpl-mpv"
OUTPUT_DIR="$PWD/dist/android-lgpl-mpv"
JAVA8_HOME_OVERRIDE="${JAVA8_HOME:-}"
SKIP_BDJ_JARS=0
VERIFY_ONLY=""
VERIFY_ONLY_MODE=0
REQUIRE_DOVI_RPU=0
MANIFEST_PATH=""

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
import re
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
]
hits = [tok.decode("ascii") for tok in forbidden if tok in data]
for label, pat in (
    ("CONFIG_GPL=1", rb"(?m)\bCONFIG_GPL\s*[= ]\s*1\b"),
    ("gpl=true", rb"(?i)(?<![a-z0-9_-])gpl\s*=\s*true\b"),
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
  python3 - "$libmpv" <<'PY'
from pathlib import Path
import re, shutil, subprocess, sys

path = Path(sys.argv[1])
data = path.read_bytes()

def has_token(text: str, raw: bytes, tok: str) -> bool:
    pat_s = rf"(?<![A-Za-z0-9_]){re.escape(tok)}(?![A-Za-z0-9_])"
    if text and re.search(pat_s, text):
        return True
    tok_b = tok.encode("ascii")
    if tok_b in raw:
        pat_b = rb"(?<![A-Za-z0-9_])" + re.escape(tok_b) + rb"(?![A-Za-z0-9_])"
        return re.search(pat_b, raw) is not None
    return False

sym_chunks = []
for tool in ("readelf", "llvm-readelf"):
    exe = shutil.which(tool)
    if exe:
        proc = subprocess.run([exe, "-sW", str(path)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=False)
        if proc.stdout:
            sym_chunks.append(proc.stdout.decode("utf-8", errors="replace"))
        break
if not sym_chunks:
    for tool in ("nm", "llvm-nm"):
        exe = shutil.which(tool)
        if exe:
            for args in (["-D", str(path)], [str(path)]):
                proc = subprocess.run([exe] + args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=False)
                if proc.stdout:
                    sym_chunks.append(proc.stdout.decode("utf-8", errors="replace"))
            break
sym_text = "\n".join(sym_chunks)

rpu_tokens = (
    "ff_dovi_rpu_parse",
    "Invalid Dolby Vision RPU",
    "dovi_rpudec",
    "dovi_rpu_parse",
    "dovi_parse_unspec62_nalu",
    "dovi_rpu_get_header",
    "dovi_rpu_get_vdr_dm_data",
    "pl_hdr_metadata_from_dovi_rpu",
)
reshape_tokens = (
    "pl_hdr_metadata_from_dovi_rpu",
    "pl_shader_dovi_reshape",
    "sh_dovi_compose_nlq",
    "pl_map_avdovi_metadata",
    "dovi_reshape",
    "dolby_vision_reshape",
)
libdovi_required = (
    "dovi_parse_unspec62_nalu",
    "dovi_rpu_get_header",
    "dovi_rpu_get_vdr_dm_data",
    "pl_hdr_metadata_from_dovi_rpu",
)

rpu_hit = any(has_token(sym_text, data, t) for t in rpu_tokens)
reshape_hit = any(has_token(sym_text, data, t) for t in reshape_tokens)
found_libdovi = [t for t in libdovi_required if has_token(sym_text, data, t)]
print(
    f"{'true' if rpu_hit else 'false'} "
    f"{'true' if reshape_hit else 'false'} "
    f"{','.join(found_libdovi) if found_libdovi else 'NONE'}"
)
PY
}

verify_dovi_companion_manifest() {
  local libmpv="$1"
  local lib_dir manifest=""
  lib_dir="$(cd "$(dirname "$libmpv")" && pwd)"
  if [ -n "$MANIFEST_PATH" ]; then
    if [ ! -s "$MANIFEST_PATH" ]; then
      echo "ERROR: --manifest path does not exist or is empty: $MANIFEST_PATH" >&2
      return 1
    fi
    manifest="$MANIFEST_PATH"
  elif [ -s "$lib_dir/fira-dovi-capability-manifest.json" ]; then
    manifest="$lib_dir/fira-dovi-capability-manifest.json"
  elif [ -s "$lib_dir/../fira-dovi-capability-manifest.json" ]; then
    manifest="$lib_dir/../fira-dovi-capability-manifest.json"
  elif [ -s "$lib_dir/fira-dovi-capability-manifest.txt" ]; then
    manifest="$lib_dir/fira-dovi-capability-manifest.txt"
  elif [ -s "$lib_dir/../fira-dovi-capability-manifest.txt" ]; then
    manifest="$lib_dir/../fira-dovi-capability-manifest.txt"
  else
    echo "ERROR: --require-dovi-rpu passed with --verify-only, but companion fira-dovi-capability-manifest.{json,txt} was not found beside $libmpv or its parent directory (pass --manifest <path>)." >&2
    return 1
  fi

  python3 - "$manifest" "$libmpv" <<'PY'
import hashlib
import json
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
libmpv_path = Path(sys.argv[2])
text = path.read_text(encoding="utf-8")

required_libdovi_rpu_syms = (
    "dovi_parse_unspec62_nalu",
    "dovi_rpu_get_header",
    "dovi_rpu_get_vdr_dm_data",
    "pl_hdr_metadata_from_dovi_rpu",
)
required_archive_syms = (
    "dovi_parse_rpu",
    "dovi_parse_unspec62_nalu",
)

if path.suffix.lower() == ".json" or text.lstrip().startswith("{"):
    data = json.loads(text)
    if data.get("schema") != "fira.dovi-capability.v2":
        sys.stderr.write(
            f"ERROR: Unexpected DoVi capability manifest schema in {path}: {data.get('schema')!r} (expected 'fira.dovi-capability.v2')\n"
        )
        sys.exit(1)

    required_bools = (
        "ffmpeg_config_dovi_rpudec",
        "ffmpeg_dovi_rpu_object",
        "libplacebo_dovi_enabled",
        "libplacebo_libdovi_enabled",
        "binary_dovi_rpu_markers",
        "binary_libplacebo_reshape_markers",
    )
    missing_bools = [k for k in required_bools if data.get(k) is not True]
    if missing_bools:
        sys.stderr.write(
            f"ERROR: Companion DoVi capability manifest v2 {path} is unverified for: {', '.join(missing_bools)}\n"
        )
        sys.exit(1)

    archive_syms = set(data.get("libdovi_archive_symbols") or [])
    missing_archive = [s for s in required_archive_syms if s not in archive_syms]
    if missing_archive:
        sys.stderr.write(
            f"ERROR: Manifest v2 {path} missing required libdovi.a symbols: {', '.join(missing_archive)}\n"
        )
        sys.exit(1)

    rpu_syms = set(data.get("libdovi_rpu_symbols") or [])
    missing_rpu = [s for s in required_libdovi_rpu_syms if s not in rpu_syms]
    if missing_rpu:
        sys.stderr.write(
            f"ERROR: Manifest v2 {path} missing required libmpv.so libdovi RPU symbols: {', '.join(missing_rpu)}\n"
        )
        sys.exit(1)

    raw_sha = data.get("libmpv_sha256")
    expected_sha = raw_sha.strip().lower() if isinstance(raw_sha, str) else ""
    if not re.fullmatch(r"[0-9a-f]{64}", expected_sha):
        sys.stderr.write(
            f"ERROR: Manifest v2 {path} has missing or invalid libmpv_sha256: {raw_sha!r}\n"
        )
        sys.exit(1)
    actual_sha = hashlib.sha256(libmpv_path.read_bytes()).hexdigest().lower()
    if actual_sha != expected_sha:
        sys.stderr.write(
            f"ERROR: libmpv_sha256 mismatch between {path} ({expected_sha}) and {libmpv_path} ({actual_sha})\n"
        )
        sys.exit(1)

    if not data.get("libdovi_version"):
        sys.stderr.write(f"ERROR: Manifest v2 {path} is missing libdovi_version\n")
        sys.exit(1)

    print(f"PASS: Companion DoVi capability manifest v2 verified: {path}")
else:
    kv = {}
    for line in text.splitlines():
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
        "libplacebo_libdovi_enabled",
        "binary_dovi_rpu_markers",
        "binary_libplacebo_reshape_markers",
    )
    missing = [k for k in required if kv.get(k) != "true"]
    if missing:
        sys.stderr.write(
            f"ERROR: Companion DoVi capability manifest v1 {path} is unverified for: {', '.join(missing)}\n"
        )
        sys.exit(1)
    if "libmpv_sha256" in kv:
        expected_sha = kv["libmpv_sha256"].strip().lower()
        if not re.fullmatch(r"[0-9a-f]{64}", expected_sha):
            sys.stderr.write(
                f"ERROR: Manifest v1 {path} has invalid libmpv_sha256: {kv['libmpv_sha256']!r}\n"
            )
            sys.exit(1)
        actual_sha = hashlib.sha256(libmpv_path.read_bytes()).hexdigest().lower()
        if actual_sha != expected_sha:
            sys.stderr.write(
                f"ERROR: libmpv_sha256 mismatch between {path} ({expected_sha}) and {libmpv_path} ({actual_sha})\n"
            )
            sys.exit(1)
    print(f"PASS: Companion DoVi capability manifest v1 verified: {path}")
PY
  local manifest_rc=$?
  if [ "$manifest_rc" -ne 0 ]; then
    return "$manifest_rc"
  fi

  local rpu_hit reshape_hit libdovi_found
  read -r rpu_hit reshape_hit libdovi_found < <(inspect_dovi_binary_markers "$libmpv")
  rpu_hit="${rpu_hit%$'\r'}"
  reshape_hit="${reshape_hit%$'\r'}"
  libdovi_found="${libdovi_found%$'\r'}"
  if [ "$rpu_hit" != "true" ] || [ "$reshape_hit" != "true" ]; then
    echo "ERROR: --require-dovi-rpu failed binary verification for $libmpv (binary_dovi_rpu_markers=$rpu_hit, binary_libplacebo_reshape_markers=$reshape_hit)" >&2
    return 1
  fi
  local missing_syms=()
  local sym
  for sym in dovi_parse_unspec62_nalu dovi_rpu_get_header dovi_rpu_get_vdr_dm_data pl_hdr_metadata_from_dovi_rpu; do
    if [[ ",${libdovi_found}," != *",${sym},"* ]]; then
      missing_syms+=("$sym")
    fi
  done
  if [ "${#missing_syms[@]}" -gt 0 ]; then
    echo "ERROR: --require-dovi-rpu failed libdovi RPU symbol check in $libmpv (missing: ${missing_syms[*]}, found: $libdovi_found)" >&2
    return 1
  fi
  echo "PASS: Binary DoVi RPU + libplacebo reshape + 4 libdovi RPU symbols verified in $libmpv"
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

# Preflight-check Rust toolchain + cargo-cinstall required to cross-compile MIT libdovi.
if ! command -v cargo >/dev/null 2>&1; then
  echo "ERROR: 'cargo' is required to build MIT libdovi ${LIBDOVI_VERSION} (install Rust with target aarch64-linux-android)." >&2
  exit 1
fi
if ! cargo cinstall --version >/dev/null 2>&1; then
  echo "ERROR: 'cargo-cinstall' (cargo-c) is required to build MIT libdovi ${LIBDOVI_VERSION} (e.g. install lu-zero/cargo-c v0.10.28)." >&2
  exit 1
fi
if ! command -v rustc >/dev/null 2>&1 || ! rustc --print target-libdir --target aarch64-linux-android >/dev/null 2>&1; then
  echo "ERROR: Rust target 'aarch64-linux-android' is not installed (run: rustup target add aarch64-linux-android)." >&2
  exit 1
fi
echo "== Cargo: $(cargo --version)"
echo "== cargo-cinstall: $(cargo cinstall --version)"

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
  local source_root="$1" libmpv="$2" json_output="$3" txt_output="$4"
  local upstream_sha="unknown"
  if [ -d "$source_root/../.git" ]; then
    upstream_sha="$(git -C "$source_root/.." rev-parse HEAD 2>/dev/null || echo unknown)"
  fi

  local rpu_hit reshape_hit libdovi_found_csv
  read -r rpu_hit reshape_hit libdovi_found_csv < <(inspect_dovi_binary_markers "$libmpv")
  rpu_hit="${rpu_hit%$'\r'}"
  reshape_hit="${reshape_hit%$'\r'}"
  libdovi_found_csv="${libdovi_found_csv%$'\r'}"

  python3 - \
    "$source_root" \
    "$libmpv" \
    "$json_output" \
    "$txt_output" \
    "$UPSTREAM_REF" \
    "$upstream_sha" \
    "$LIBDOVI_VERSION" \
    "$LIBDOVI_COMMIT" \
    "$LIBDOVI_SHA256" \
    "$rpu_hit" \
    "$reshape_hit" \
    "$libdovi_found_csv" \
    "$REQUIRE_DOVI_RPU" <<'PY'
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

(
    source_root_s,
    libmpv_s,
    json_out_s,
    txt_out_s,
    upstream_ref,
    upstream_sha,
    libdovi_version,
    libdovi_commit,
    libdovi_archive_sha256,
    rpu_hit_s,
    reshape_hit_s,
    libdovi_found_csv,
    require_dovi_rpu_s,
) = sys.argv[1:]

source_root = Path(source_root_s)
libmpv = Path(libmpv_s)
json_out = Path(json_out_s)
txt_out = Path(txt_out_s)
require_dovi = require_dovi_rpu_s == "1"

# 1. Generated FFmpeg config headers: strict CONFIG_DOVI_RPUDEC=1.
ffmpeg_config_dovi_rpudec = False
ffmpeg_dovi_rpu_object = False
ffmpeg_dir = source_root / "deps" / "ffmpeg"
if ffmpeg_dir.is_dir():
    cfg_re = re.compile(r"^#define[ \t]+CONFIG_DOVI_RPUDEC[ \t]+1$", re.M)
    for name in ("config_components.h", "config.h"):
        for cfg in ffmpeg_dir.rglob(name):
            try:
                if len(cfg.relative_to(ffmpeg_dir).parts) <= 4 and cfg_re.search(
                    cfg.read_text(encoding="utf-8", errors="replace")
                ):
                    ffmpeg_config_dovi_rpudec = True
                    break
            except OSError:
                continue
        if ffmpeg_config_dovi_rpudec:
            break

    obj_names = {"dovi_rpu.o", "dovi_rpudec.o", "dovi_rpu_dec.o"}
    for obj in ffmpeg_dir.rglob("*.o"):
        if obj.name in obj_names and len(obj.relative_to(ffmpeg_dir).parts) <= 5:
            ffmpeg_dovi_rpu_object = True
            break

if not ffmpeg_dovi_rpu_object:
    avcodec_a = source_root / "prefix" / "arm64-v8a" / "lib" / "libavcodec.a"
    if avcodec_a.is_file():
        for tool in ("nm", "llvm-nm"):
            exe = shutil.which(tool)
            if exe:
                proc = subprocess.run(
                    [exe, "--defined-only", str(avcodec_a)],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    check=False,
                )
                out = proc.stdout.decode("utf-8", errors="replace")
                if re.search(r"(?<![A-Za-z0-9_])ff_dovi_rpu_parse(?![A-Za-z0-9_])", out):
                    ffmpeg_dovi_rpu_object = True
                break

# 2. Strict libplacebo split:
#    - libplacebo_dovi_enabled checks PL_HAVE_DOVI == 1
#    - libplacebo_libdovi_enabled strictly checks PL_HAVE_LIBDOVI == 1 (and libdovi : YES in meson-log.txt)
pl_cfg_files = set()
pl_dir = source_root / "deps" / "libplacebo"
if pl_dir.is_dir():
    for p in pl_dir.rglob("config.h"):
        if len(p.relative_to(pl_dir).parts) <= 5:
            pl_cfg_files.add(p)
prefix_dir = source_root / "prefix"
if prefix_dir.is_dir():
    for p in prefix_dir.rglob("libplacebo/config.h"):
        if len(p.relative_to(prefix_dir).parts) <= 6:
            pl_cfg_files.add(p)

pl_dovi_re = re.compile(r"^#define[ \t]+PL_HAVE_DOVI[ \t]+1$", re.M)
pl_libdovi_re = re.compile(r"^#define[ \t]+PL_HAVE_LIBDOVI[ \t]+1$", re.M)
pl_have_dovi = False
pl_have_libdovi = False
for cfg in sorted(pl_cfg_files):
    try:
        content = cfg.read_text(encoding="utf-8", errors="replace")
    except OSError:
        continue
    if pl_dovi_re.search(content):
        pl_have_dovi = True
    if pl_libdovi_re.search(content):
        pl_have_libdovi = True

meson_logs = []
if pl_dir.is_dir():
    for p in pl_dir.rglob("meson-log.txt"):
        if len(p.relative_to(pl_dir).parts) <= 4:
            meson_logs.append(p)
meson_libdovi_yes = False
if meson_logs:
    log_libdovi_re = re.compile(r"^[ \t]*libdovi[ \t]*:[ \t]*(YES|true)[ \t]*$", re.M)
    for log_file in sorted(meson_logs):
        try:
            if log_libdovi_re.search(log_file.read_text(encoding="utf-8", errors="replace")):
                meson_libdovi_yes = True
                break
        except OSError:
            continue
    libplacebo_libdovi_enabled = pl_have_libdovi and meson_libdovi_yes
else:
    libplacebo_libdovi_enabled = pl_have_libdovi

libplacebo_dovi_enabled = pl_have_dovi

# 3. Inspect libdovi.a archive symbols (dovi_parse_rpu & dovi_parse_unspec62_nalu).
required_archive_syms = ("dovi_parse_rpu", "dovi_parse_unspec62_nalu")
libdovi_archive_symbols = []
libdovi_a = source_root / "prefix" / "arm64-v8a" / "lib" / "libdovi.a"
if libdovi_a.is_file():
    ar_sym_text = ""
    for tool in ("nm", "llvm-nm"):
        exe = shutil.which(tool)
        if exe:
            proc = subprocess.run(
                [exe, "--defined-only", str(libdovi_a)],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            if proc.stdout:
                ar_sym_text = proc.stdout.decode("utf-8", errors="replace")
            break
    ar_raw = libdovi_a.read_bytes()
    for sym in required_archive_syms:
        if (ar_sym_text and re.search(rf"(?<![A-Za-z0-9_]){re.escape(sym)}(?![A-Za-z0-9_])", ar_sym_text)) or (
            sym.encode("ascii") in ar_raw
            and re.search(rb"(?<![A-Za-z0-9_])" + re.escape(sym.encode("ascii")) + rb"(?![A-Za-z0-9_])", ar_raw)
        ):
            libdovi_archive_symbols.append(sym)

# 4. Binary markers & libdovi RPU symbols in libmpv.so.
required_rpu_syms = (
    "dovi_parse_unspec62_nalu",
    "dovi_rpu_get_header",
    "dovi_rpu_get_vdr_dm_data",
    "pl_hdr_metadata_from_dovi_rpu",
)
libdovi_rpu_symbols = (
    [] if libdovi_found_csv == "NONE" else [s for s in libdovi_found_csv.split(",") if s]
)
binary_dovi_rpu_markers = rpu_hit_s == "true"
binary_libplacebo_reshape_markers = reshape_hit_s == "true"
libmpv_sha256 = hashlib.sha256(libmpv.read_bytes()).hexdigest()

manifest_v2 = {
    "schema": "fira.dovi-capability.v2",
    "upstream_ref": upstream_ref,
    "upstream_sha": upstream_sha,
    "libmpv": libmpv.name,
    "libmpv_sha256": libmpv_sha256,
    "libdovi_version": libdovi_version,
    "libdovi_commit": libdovi_commit,
    "libdovi_archive_sha256": libdovi_archive_sha256,
    "ffmpeg_config_dovi_rpudec": ffmpeg_config_dovi_rpudec,
    "ffmpeg_dovi_rpu_object": ffmpeg_dovi_rpu_object,
    "libplacebo_dovi_enabled": libplacebo_dovi_enabled,
    "libplacebo_libdovi_enabled": libplacebo_libdovi_enabled,
    "libdovi_archive_symbols": libdovi_archive_symbols,
    "libdovi_rpu_symbols": libdovi_rpu_symbols,
    "binary_dovi_rpu_markers": binary_dovi_rpu_markers,
    "binary_libplacebo_reshape_markers": binary_libplacebo_reshape_markers,
    "rpu_runtime_verified": False,
    "pixel_output_verified": False,
}
json_out.write_text(json.dumps(manifest_v2, indent=2) + "\n", encoding="utf-8")

txt_lines = [
    "schema=fira.dovi-capability.v1",
    f"source_root={source_root.name}",
    f"libmpv={libmpv.name}",
    f"libmpv_sha256={libmpv_sha256}",
    f"libdovi_version={libdovi_version}",
    f"libdovi_commit={libdovi_commit}",
    f"ffmpeg_config_dovi_rpudec={'true' if ffmpeg_config_dovi_rpudec else 'false'}",
    f"ffmpeg_dovi_rpu_object={'true' if ffmpeg_dovi_rpu_object else 'false'}",
    f"libplacebo_dovi_enabled={'true' if libplacebo_dovi_enabled else 'false'}",
    f"libplacebo_libdovi_enabled={'true' if libplacebo_libdovi_enabled else 'false'}",
    f"binary_dovi_rpu_markers={'true' if binary_dovi_rpu_markers else 'false'}",
    f"binary_libplacebo_reshape_markers={'true' if binary_libplacebo_reshape_markers else 'false'}",
    "rpu_runtime_verified=false",
    "pixel_output_verified=false",
]
txt_out.write_text("\n".join(txt_lines) + "\n", encoding="utf-8")

print("== DOVI capability manifest v2 (JSON)")
print(json.dumps(manifest_v2, indent=2))

if require_dovi:
    failures = []
    for k in (
        "ffmpeg_config_dovi_rpudec",
        "ffmpeg_dovi_rpu_object",
        "libplacebo_dovi_enabled",
        "libplacebo_libdovi_enabled",
        "binary_dovi_rpu_markers",
        "binary_libplacebo_reshape_markers",
    ):
        if manifest_v2[k] is not True:
            failures.append(f"{k}={manifest_v2[k]}")
    missing_ar = [s for s in required_archive_syms if s not in libdovi_archive_symbols]
    if missing_ar:
        failures.append(f"libdovi_archive_symbols missing {missing_ar}")
    missing_rpu = [s for s in required_rpu_syms if s not in libdovi_rpu_symbols]
    if missing_rpu:
        failures.append(f"libdovi_rpu_symbols missing {missing_rpu}")
    if failures:
        sys.stderr.write(
            "ERROR: requested verified libdovi RPU build, but checks failed: "
            + "; ".join(failures)
            + "\n"
        )
        sys.exit(1)
PY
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
if [ "$UPSTREAM_REF" = "v1.3.2" ]; then
  verify_pinned_git_sha "$UPSTREAM_DIR" "$UPSTREAM_PINNED_SHA" "libmpv-android-video-build v1.3.2"
fi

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
# Fetch & SHA256-verify pinned MIT libdovi (quietvoid/dovi_tool dolby_vision)
# ---------------------------------------------------------------------------
echo "== Fetching MIT libdovi ${LIBDOVI_VERSION} (commit ${LIBDOVI_COMMIT})..."
LIBDOVI_TARBALL="$WORK_DIR/libdovi-${LIBDOVI_VERSION}.tar.gz"
verify_file_sha256() {
  local file_path="$1" expected_sha="$2"
  python3 - "$file_path" "$expected_sha" <<'PY'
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
if [ ! -s "$LIBDOVI_TARBALL" ] || ! verify_file_sha256 "$LIBDOVI_TARBALL" "$LIBDOVI_SHA256" 2>/dev/null; then
  rm -f "$LIBDOVI_TARBALL"
  curl -fsSL --retry 3 --connect-timeout 20 -o "$LIBDOVI_TARBALL" "$LIBDOVI_URL"
fi
verify_file_sha256 "$LIBDOVI_TARBALL" "$LIBDOVI_SHA256"
echo "  [OK] libdovi-${LIBDOVI_VERSION}.tar.gz SHA256 verified ($LIBDOVI_SHA256)"

if [ ! -f "deps/libdovi/.fira-libdovi-sha256" ] || [ "$(cat deps/libdovi/.fira-libdovi-sha256)" != "$LIBDOVI_SHA256" ]; then
  rm -rf deps/libdovi
  mkdir -p deps/libdovi
  tar -xzf "$LIBDOVI_TARBALL" --strip-components=1 -C deps/libdovi
  printf '%s' "$LIBDOVI_SHA256" > deps/libdovi/.fira-libdovi-sha256
fi
test -s deps/libdovi/dolby_vision/Cargo.toml || {
  echo "ERROR: deps/libdovi/dolby_vision/Cargo.toml missing after extraction" >&2
  exit 1
}
test -s deps/libdovi/dolby_vision/Cargo.lock || {
  echo "ERROR: deps/libdovi/dolby_vision/Cargo.lock missing after extraction" >&2
  exit 1
}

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
# Inject libdovi, libudfread & libbluray buildscripts, wire depinfo/libplacebo/ffmpeg/mpv
# ---------------------------------------------------------------------------
cat > scripts/libdovi.sh <<'EOF'
#!/bin/bash -e

. ../../include/depinfo.sh
. ../../include/path.sh

if [ "$1" == "build" ]; then
	true
elif [ "$1" == "clean" ]; then
	rm -rf target dolby_vision/target
	exit 0
else
	exit 255
fi

# Unset host-poisoning compiler/linker env vars so Rust build.rs and proc-macro
# crates compile for the build host while target crates use Android clang.
unset CC CXX AR RANLIB CFLAGS CXXFLAGS LDFLAGS

export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="${ndk_triple}26-clang"
export CC_aarch64_linux_android="${ndk_triple}26-clang"
export AR_aarch64_linux_android="llvm-ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-Cpanic=abort -C link-arg=-Wl,-z,max-page-size=16384"

# Root Cargo.toml in dovi_tool is the CLI binary, NOT a workspace.
# Build inside dolby_vision/ which holds libdovi's own Cargo.lock.
mkdir -p "$prefix_dir"
prefix_dir="$(cd "$prefix_dir" && pwd)"
cd dolby_vision

cargo cinstall --release --locked \
	--target aarch64-linux-android \
	--library-type staticlib \
	--prefix="$prefix_dir" \
	--libdir=lib \
	--includedir=include

pc_file="$prefix_dir/lib/pkgconfig/dovi.pc"
test -s "$prefix_dir/lib/libdovi.a" || {
	echo "ERROR: libdovi.a missing at $prefix_dir/lib/libdovi.a" >&2
	exit 1
}
test -s "$prefix_dir/include/libdovi/rpu_parser.h" || {
	echo "ERROR: rpu_parser.h missing at $prefix_dir/include/libdovi/rpu_parser.h" >&2
	exit 1
}
test -s "$pc_file" || {
	echo "ERROR: dovi.pc missing at $pc_file" >&2
	exit 1
}

# 1. Under PKG_CONFIG_SYSROOT_DIR="$prefix_dir", cargo cinstall's absolute prefix
#    causes pkg-config to double the sysroot path. Rewrite to sysroot-relative
#    prefix=/ (matching Meson DESTDIR="$prefix_dir" .pc files).
# 2. NDK r30 uses libunwind (not libgcc_s) and Bionic merges rt/util into libc.
#    Strip any incompatible Linux glibc link flags if emitted by cargo-c.
# 3. Validate pkg-config resolved -I and -L directories exist and hold expected artifacts.
python3 - "$pc_file" "$prefix_dir" <<'PY'
from pathlib import Path
import os, re, shlex, subprocess, sys

pc = Path(sys.argv[1])
prefix_dir = Path(sys.argv[2]).resolve()
sysroot_raw = os.environ.get("PKG_CONFIG_SYSROOT_DIR", "").strip()
sysroot_matches = bool(sysroot_raw) and Path(sysroot_raw).resolve() == prefix_dir

lines = []
for line in pc.read_text(encoding="utf-8").splitlines():
    if sysroot_matches:
        if line.startswith("prefix="):
            line = "prefix=/"
        elif line.startswith("exec_prefix="):
            line = "exec_prefix=${prefix}"
        elif line.startswith("libdir="):
            line = "libdir=${prefix}/lib"
        elif line.startswith("includedir="):
            line = "includedir=${prefix}/include"
    if line.startswith("Libs.private:") or line.startswith("Libs:"):
        line = re.sub(r"\s+-l(?:gcc_s|rt|util)\b", "", line)
    lines.append(line)
pc.write_text("\n".join(lines) + "\n", encoding="utf-8")

cflags_i = subprocess.check_output(["pkg-config", "--cflags-only-I", "dovi"], text=True)
inc_dirs = [tok[2:] for tok in shlex.split(cflags_i) if tok.startswith("-I") and len(tok) > 2]
if not any((Path(d) / "libdovi" / "rpu_parser.h").is_file() for d in inc_dirs):
    raise SystemExit(
        f"ERROR: pkg-config --cflags-only-I dovi ({cflags_i.strip()!r}) does not resolve libdovi/rpu_parser.h "
        f"(PKG_CONFIG_SYSROOT_DIR={sysroot_raw!r}, prefix_dir={str(prefix_dir)!r})"
    )

libs_l = subprocess.check_output(["pkg-config", "--static", "--libs-only-L", "dovi"], text=True)
lib_dirs = [tok[2:] for tok in shlex.split(libs_l) if tok.startswith("-L") and len(tok) > 2]
candidate_lib_dirs = lib_dirs if lib_dirs else [str(prefix_dir / "lib")]
if not any((Path(d) / "libdovi.a").is_file() for d in candidate_lib_dirs):
    raise SystemExit(
        f"ERROR: pkg-config --static --libs-only-L dovi ({libs_l.strip()!r}) does not resolve libdovi.a "
        f"(PKG_CONFIG_SYSROOT_DIR={sysroot_raw!r}, prefix_dir={str(prefix_dir)!r})"
    )
PY

dovi_static_libs="$(pkg-config --static --libs dovi)"
echo "  [OK] dovi.pc static libs: $dovi_static_libs"
EOF
chmod +x scripts/libdovi.sh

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

echo "== Wiring libdovi, libudfread, libbluray, libplacebo, LGPL Blu-ray FFmpeg codecs, and mpv -Dlibbluray=enabled..."
python3 - "$BS_DIR" <<'PY'
from pathlib import Path
import re, sys

bs = Path(sys.argv[1])

# 1. depinfo.sh: add dep_libdovi (before libplacebo), dep_libudfread, dep_libbluray,
#    and add libbluray to LGPL dep_mpv.
# Note: dep_mpv builds ffmpeg (which builds libxml2) and libass (which builds freetype)
# before libbluray; omitting freetype/libxml2 from dep_libbluray prevents build.sh from
# re-invoking upstream scripts/freetype.sh (which lacks `rm -rf $build` and crashes Meson).
depinfo = bs / "include/depinfo.sh"
text = depinfo.read_text(encoding="utf-8")
if "dep_libdovi=" not in text:
    text += "\ndep_libdovi=()\n"
if "dep_libplacebo=(shaderc lcms2)" in text:
    text = text.replace("dep_libplacebo=(shaderc lcms2)", "dep_libplacebo=(shaderc lcms2 libdovi)", 1)
elif "dep_libplacebo=(shaderc lcms2 libdovi)" not in text:
    raise RuntimeError("Could not locate dep_libplacebo=(shaderc lcms2) in include/depinfo.sh")
if "dep_libudfread=" not in text:
    text += "\ndep_libudfread=()\ndep_libbluray=(libudfread)\n"
target_mpv = "dep_mpv=(ffmpeg libass libplacebo)"
if target_mpv in text:
    text = text.replace(target_mpv, "dep_mpv=(ffmpeg libass libplacebo libbluray)", 1)
elif "dep_mpv=(ffmpeg libass libplacebo libbluray)" not in text:
    raise RuntimeError("Could not locate non-GPL dep_mpv in include/depinfo.sh")
depinfo.write_text(text, encoding="utf-8")

# 2. scripts/libplacebo.sh: add `rm -rf "$build"`, enable `-Ddovi=enabled -Dlibdovi=enabled`,
#    and preserve vulkan/demos/shaderc/lcms flags + `-lc++` pkg-config patch.
pl_sh = bs / "scripts/libplacebo.sh"
pl_text = pl_sh.read_text(encoding="utf-8")
for required_pl in (
    "-Dvulkan=enabled",
    "-Ddemos=false",
    "-Dshaderc=enabled",
    "-Dlcms=enabled",
    "${SED:-sed} '/^Libs:/ s|$| -lc++|'",
):
    if required_pl not in pl_text:
        raise RuntimeError(f"Expected {required_pl!r} in scripts/libplacebo.sh")
if 'rm -rf "$build"' not in pl_text:
    if "meson setup" not in pl_text:
        raise RuntimeError("Could not find 'meson setup' anchor in scripts/libplacebo.sh")
    pl_text = pl_text.replace("meson setup", 'rm -rf "$build"\nmeson setup', 1)
for flag in ("-Ddovi=enabled", "-Dlibdovi=enabled"):
    opt_name = flag.split("=", 1)[0]
    if re.search(rf"{re.escape(opt_name)}=[^\s\\]+", pl_text):
        pl_text = re.sub(rf"{re.escape(opt_name)}=[^\s\\]+", flag, pl_text)
    else:
        pl_text = pl_text.replace("-Dlcms=enabled", f"-Dlcms=enabled \\\n\t{flag}", 1)
pl_sh.write_text(pl_text, encoding="utf-8")

# 3. scripts/ffmpeg.sh from LGPL flavors/default.sh + Blu-ray LGPL decoders/parsers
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

# 4. scripts/mpv.sh: enforce -Dgpl=false and enable -Dlibbluray=enabled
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
print("  [OK] depinfo.sh, scripts/libplacebo.sh, scripts/ffmpeg.sh, and scripts/mpv.sh patched")
PY
chmod +x scripts/libplacebo.sh scripts/ffmpeg.sh scripts/mpv.sh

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
  "$OUTPUT_DIR/fira-dovi-capability-manifest.json" \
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

echo "== Build & verification complete! Artifacts in $OUTPUT_DIR:"
cat "$OUTPUT_DIR/SHA256SUMS.txt"
