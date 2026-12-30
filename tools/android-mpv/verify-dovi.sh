#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Stage: verify-dovi (and --verify-only entrypoint helpers)
# Verifies LGPL compliance (zero GPL markers), libbluray + JVM search paths,
# ELF DoVi / libdovi RPU symbols, and companion capability manifest integrity.

_FIRA_VERIFY_DOVI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/android-mpv/common.sh
source "$_FIRA_VERIFY_DOVI_DIR/common.sh"

verify_android_libmpv() {
  local libmpv="$1"
  if [ ! -f "$libmpv" ]; then
    log_err "libmpv.so not found at $libmpv"
    return 1
  fi

  resolve_python
  log_step "Verifying Android LGPL Blu-ray libmpv: $libmpv"
  if command -v file >/dev/null 2>&1; then
    local fdesc
    fdesc="$(file "$libmpv")"
    echo "   file: $fdesc"
    if ! grep -qi 'aarch64\|ARM aarch64' <<<"$fdesc"; then
      log_err "Expected ARM64 (aarch64) ELF binary, got: $fdesc"
      return 1
    fi
  fi

  # 1. Zero GPL markers (aligned with tools/check-lgpl-mpv.ps1)
  "$PYTHON_BIN" - "$libmpv" <<'PY'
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
  resolve_python
  "$PYTHON_BIN" - "$libmpv" <<'PY'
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

verify_dovi_elf_symbols() {
  local libmpv="$1"
  local rpu_hit reshape_hit libdovi_found
  read -r rpu_hit reshape_hit libdovi_found < <(inspect_dovi_binary_markers "$libmpv")
  rpu_hit="${rpu_hit%$'\r'}"
  reshape_hit="${reshape_hit%$'\r'}"
  libdovi_found="${libdovi_found%$'\r'}"
  if [ "$rpu_hit" != "true" ] || [ "$reshape_hit" != "true" ]; then
    log_err "--require-dovi-rpu failed binary verification for $libmpv (binary_dovi_rpu_markers=$rpu_hit, binary_libplacebo_reshape_markers=$reshape_hit)"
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
    log_err "--require-dovi-rpu failed libdovi RPU symbol check in $libmpv (missing: ${missing_syms[*]}, found: $libdovi_found)"
    return 1
  fi
  echo "PASS: Binary DoVi RPU + libplacebo reshape + 4 libdovi RPU symbols verified in $libmpv"
}

verify_dovi_companion_manifest() {
  local libmpv="$1"
  local manifest_override="${2:-$MANIFEST_PATH}"
  local lib_dir manifest=""
  lib_dir="$(cd "$(dirname "$libmpv")" && pwd)"
  if [ -n "$manifest_override" ]; then
    if [ ! -s "$manifest_override" ]; then
      log_err "--manifest path does not exist or is empty: $manifest_override"
      return 1
    fi
    manifest="$manifest_override"
  elif [ -s "$lib_dir/fira-dovi-capability-manifest.json" ]; then
    manifest="$lib_dir/fira-dovi-capability-manifest.json"
  elif [ -s "$lib_dir/../fira-dovi-capability-manifest.json" ]; then
    manifest="$lib_dir/../fira-dovi-capability-manifest.json"
  elif [ -s "$lib_dir/fira-dovi-capability-manifest.txt" ]; then
    manifest="$lib_dir/fira-dovi-capability-manifest.txt"
  elif [ -s "$lib_dir/../fira-dovi-capability-manifest.txt" ]; then
    manifest="$lib_dir/../fira-dovi-capability-manifest.txt"
  else
    log_err "--require-dovi-rpu passed with --verify-only, but companion fira-dovi-capability-manifest.{json,txt} was not found beside $libmpv or its parent directory (pass --manifest <path>)."
    return 1
  fi

  resolve_python
  "$PYTHON_BIN" - "$manifest" "$libmpv" <<'PY'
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
granular_build_keys = (
    "build_supports_dovi",
    "build_has_libdovi_symbols",
    "rpu_parser_available",
)
runtime_verification_keys = (
    "rpu_runtime_parsed",
    "rpu_applied",
    "reshaping_verified",
    "pixel_output_verified",
    "hdr_output_verified",
    "rpu_runtime_verified",
)

if path.suffix.lower() == ".json" or text.lstrip().startswith("{"):
    data = json.loads(text)
    schema = data.get("schema")
    if schema not in ("fira.dovi-capability.v2", "fira.dovi-capability.v3"):
        sys.stderr.write(
            f"ERROR: Unexpected DoVi capability manifest schema in {path}: {schema!r} "
            f"(expected 'fira.dovi-capability.v2' or 'fira.dovi-capability.v3')\n"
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
            f"ERROR: Companion DoVi capability manifest {path} is unverified for: {', '.join(missing_bools)}\n"
        )
        sys.exit(1)

    # When the granular build-time schema keys are present, require all three to be True.
    if any(k in data for k in granular_build_keys):
        failed_granular = [k for k in granular_build_keys if data.get(k) is not True]
        if failed_granular:
            sys.stderr.write(
                f"ERROR: Companion DoVi capability manifest {path} failed granular build-time checks: "
                f"{', '.join(failed_granular)}\n"
            )
            sys.exit(1)

    # Build-time manifests must never overclaim runtime or pixel/HDR output verification.
    if data.get("verification_scope") == "build_time_only":
        overclaimed = [k for k in runtime_verification_keys if data.get(k) is not False]
        if overclaimed:
            sys.stderr.write(
                f"ERROR: Build-time manifest {path} must keep runtime/output flags false; "
                f"invalid values for: {', '.join(overclaimed)}\n"
            )
            sys.exit(1)

    archive_syms = set(data.get("libdovi_archive_symbols") or [])
    missing_archive = [s for s in required_archive_syms if s not in archive_syms]
    if missing_archive:
        sys.stderr.write(
            f"ERROR: Manifest {path} missing required libdovi.a symbols: {', '.join(missing_archive)}\n"
        )
        sys.exit(1)

    rpu_syms = set(data.get("libdovi_rpu_symbols") or [])
    missing_rpu = [s for s in required_libdovi_rpu_syms if s not in rpu_syms]
    if missing_rpu:
        sys.stderr.write(
            f"ERROR: Manifest {path} missing required libmpv.so libdovi RPU symbols: {', '.join(missing_rpu)}\n"
        )
        sys.exit(1)

    raw_sha = data.get("libmpv_sha256")
    expected_sha = raw_sha.strip().lower() if isinstance(raw_sha, str) else ""
    if not re.fullmatch(r"[0-9a-f]{64}", expected_sha):
        sys.stderr.write(
            f"ERROR: Manifest {path} has missing or invalid libmpv_sha256: {raw_sha!r}\n"
        )
        sys.exit(1)
    actual_sha = hashlib.sha256(libmpv_path.read_bytes()).hexdigest().lower()
    if actual_sha != expected_sha:
        sys.stderr.write(
            f"ERROR: libmpv_sha256 mismatch between {path} ({expected_sha}) and {libmpv_path} ({actual_sha})\n"
        )
        sys.exit(1)

    if not data.get("libdovi_version"):
        sys.stderr.write(f"ERROR: Manifest {path} is missing libdovi_version\n")
        sys.exit(1)

    print(f"PASS: Companion DoVi capability manifest ({schema}) verified: {path}")
else:
    kv = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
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

    if any(k in kv for k in granular_build_keys):
        failed_granular = [k for k in granular_build_keys if kv.get(k) != "true"]
        if failed_granular:
            sys.stderr.write(
                f"ERROR: Companion DoVi capability manifest v1 {path} failed granular build-time checks: "
                f"{', '.join(failed_granular)}\n"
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

  verify_dovi_elf_symbols "$libmpv"
}

stage_verify_dovi() {
  local target_libmpv="${1:-}"
  if [ -z "$target_libmpv" ]; then
    if [ -f "$OUTPUT_DIR/arm64-v8a/libmpv.so" ]; then
      target_libmpv="$OUTPUT_DIR/arm64-v8a/libmpv.so"
    else
      target_libmpv="$(resolve_built_libmpv)"
    fi
  fi

  verify_android_libmpv "$target_libmpv"
  if [ "$REQUIRE_DOVI_RPU" = "1" ]; then
    verify_dovi_elf_symbols "$target_libmpv"
    if [ -n "$MANIFEST_PATH" ] || [ -s "$OUTPUT_DIR/fira-dovi-capability-manifest.json" ]; then
      verify_dovi_companion_manifest "$target_libmpv" "${MANIFEST_PATH:-$OUTPUT_DIR/fira-dovi-capability-manifest.json}"
    fi
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  if [ $# -lt 1 ]; then
    die "Usage: verify-dovi.sh <libmpv.so> [--require-dovi-rpu] [--manifest <path>]"
  fi
  _libmpv=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --require-dovi-rpu) REQUIRE_DOVI_RPU=1; shift ;;
      --manifest) MANIFEST_PATH="${2:?missing value for --manifest}"; shift 2 ;;
      *)
        if [ -z "$_libmpv" ]; then
          _libmpv="$1"; shift
        else
          die "Unexpected argument: $1"
        fi
        ;;
    esac
  done
  verify_android_libmpv "$_libmpv"
  if [ "$REQUIRE_DOVI_RPU" = "1" ]; then
    verify_dovi_companion_manifest "$_libmpv" "$MANIFEST_PATH"
  fi
fi
