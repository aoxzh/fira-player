#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Stage: manifest
# Generates fira-dovi-capability-manifest.json and fira-dovi-capability-manifest.txt
# with separated build-time vs runtime-verified Dolby Vision capability fields:
#
#   Build-time fields (computed from headers, archives, and ELF symbols):
#     - build_supports_dovi        (PL_HAVE_DOVI == 1)
#     - build_has_libdovi_symbols  (PL_HAVE_LIBDOVI == 1 + 4 required libdovi ELF symbols)
#     - rpu_parser_available       (FFmpeg DOVI_RPUDEC + RPU object + binary markers + linked libdovi parser)
#   Runtime / output fields (ALWAYS false at build time; only runtime verification sets true):
#     - rpu_runtime_parsed
#     - rpu_applied
#     - reshaping_verified
#     - pixel_output_verified
#     - hdr_output_verified
#   Legacy backward-compatible keys retained:
#     - schema ("fira.dovi-capability.v2"), libplacebo_dovi_enabled,
#       libplacebo_libdovi_enabled, rpu_runtime_verified, pixel_output_verified, etc.

_FIRA_MANIFEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/android-mpv/common.sh
source "$_FIRA_MANIFEST_DIR/common.sh"
# shellcheck source=tools/android-mpv/verify-dovi.sh
source "$_FIRA_MANIFEST_DIR/verify-dovi.sh"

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

  mkdir -p "$(dirname "$json_output")" "$(dirname "$txt_output")"
  resolve_python

  "$PYTHON_BIN" - \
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
#    - libplacebo_dovi_enabled / build_supports_dovi checks PL_HAVE_DOVI == 1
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

# 5. Separated build-time vs runtime-verified capability booleans (Review #9).
libdovi_elf_ok = all(s in libdovi_rpu_symbols for s in required_rpu_syms)
libdovi_archive_ok = all(s in libdovi_archive_symbols for s in required_archive_syms)

build_supports_dovi = bool(libplacebo_dovi_enabled)
build_has_libdovi_symbols = bool(libplacebo_libdovi_enabled and libdovi_elf_ok)
rpu_parser_available = bool(
    ffmpeg_config_dovi_rpudec
    and ffmpeg_dovi_rpu_object
    and binary_dovi_rpu_markers
    and binary_libplacebo_reshape_markers
    and libdovi_elf_ok
    and (libdovi_archive_ok if libdovi_a.is_file() else True)
)

manifest_v2 = {
    "schema": "fira.dovi-capability.v2",
    "verification_scope": "build_time_only",
    "upstream_ref": upstream_ref,
    "upstream_sha": upstream_sha,
    "libmpv": libmpv.name,
    "libmpv_sha256": libmpv_sha256,
    "libdovi_version": libdovi_version,
    "libdovi_commit": libdovi_commit,
    "libdovi_archive_sha256": libdovi_archive_sha256,
    # Granular build-time capability fields
    "build_supports_dovi": build_supports_dovi,
    "build_has_libdovi_symbols": build_has_libdovi_symbols,
    "rpu_parser_available": rpu_parser_available,
    # Runtime / output verification fields (ALWAYS false at build time)
    "rpu_runtime_parsed": False,
    "rpu_applied": False,
    "reshaping_verified": False,
    "pixel_output_verified": False,
    "hdr_output_verified": False,
    # Retained legacy v2 keys (build-time telemetry + backward compatibility)
    "ffmpeg_config_dovi_rpudec": ffmpeg_config_dovi_rpudec,
    "ffmpeg_dovi_rpu_object": ffmpeg_dovi_rpu_object,
    "libplacebo_dovi_enabled": libplacebo_dovi_enabled,
    "libplacebo_libdovi_enabled": libplacebo_libdovi_enabled,
    "libdovi_archive_symbols": libdovi_archive_symbols,
    "libdovi_rpu_symbols": libdovi_rpu_symbols,
    "binary_dovi_rpu_markers": binary_dovi_rpu_markers,
    "binary_libplacebo_reshape_markers": binary_libplacebo_reshape_markers,
    "rpu_runtime_verified": False,
}
json_out.write_text(json.dumps(manifest_v2, indent=2) + "\n", encoding="utf-8")

def _b(flag: bool) -> str:
    return "true" if flag else "false"

txt_lines = [
    "schema=fira.dovi-capability.v1",
    "verification_scope=build_time_only",
    f"source_root={source_root.name}",
    f"libmpv={libmpv.name}",
    f"libmpv_sha256={libmpv_sha256}",
    f"libdovi_version={libdovi_version}",
    f"libdovi_commit={libdovi_commit}",
    f"build_supports_dovi={_b(build_supports_dovi)}",
    f"build_has_libdovi_symbols={_b(build_has_libdovi_symbols)}",
    f"rpu_parser_available={_b(rpu_parser_available)}",
    "rpu_runtime_parsed=false",
    "rpu_applied=false",
    "reshaping_verified=false",
    "pixel_output_verified=false",
    "hdr_output_verified=false",
    f"ffmpeg_config_dovi_rpudec={_b(ffmpeg_config_dovi_rpudec)}",
    f"ffmpeg_dovi_rpu_object={_b(ffmpeg_dovi_rpu_object)}",
    f"libplacebo_dovi_enabled={_b(libplacebo_dovi_enabled)}",
    f"libplacebo_libdovi_enabled={_b(libplacebo_libdovi_enabled)}",
    f"binary_dovi_rpu_markers={_b(binary_dovi_rpu_markers)}",
    f"binary_libplacebo_reshape_markers={_b(binary_libplacebo_reshape_markers)}",
    "rpu_runtime_verified=false",
]
txt_out.write_text("\n".join(txt_lines) + "\n", encoding="utf-8")

print("== DOVI capability manifest v2 (JSON)")
print(json.dumps(manifest_v2, indent=2))

if require_dovi:
    failures = []
    for k in (
        "build_supports_dovi",
        "build_has_libdovi_symbols",
        "rpu_parser_available",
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

stage_generate_manifest() {
  mkdir -p "$OUTPUT_DIR/arm64-v8a"
  local built_libmpv
  built_libmpv="$(resolve_built_libmpv)"
  local target_libmpv="$OUTPUT_DIR/arm64-v8a/libmpv.so"
  if [ -f "$built_libmpv" ]; then
    cp -f "$built_libmpv" "$target_libmpv"
  elif [ ! -f "$target_libmpv" ]; then
    die "libmpv.so not found at $built_libmpv or $target_libmpv (run --stage libmpv first)."
  fi

  write_dovi_capability_manifest \
    "$BS_DIR" \
    "$target_libmpv" \
    "$OUTPUT_DIR/fira-dovi-capability-manifest.json" \
    "$OUTPUT_DIR/fira-dovi-capability-manifest.txt"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  _src_root="" _libmpv="" _json_out="" _txt_out=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --source-root) _src_root="${2:?missing value for --source-root}"; shift 2 ;;
      --libmpv) _libmpv="${2:?missing value for --libmpv}"; shift 2 ;;
      --json-out) _json_out="${2:?missing value for --json-out}"; shift 2 ;;
      --txt-out) _txt_out="${2:?missing value for --txt-out}"; shift 2 ;;
      --require-dovi-rpu) REQUIRE_DOVI_RPU=1; shift ;;
      *) die "Unknown option for generate-capability-manifest.sh: $1" ;;
    esac
  done
  if [ -n "$_src_root" ] || [ -n "$_libmpv" ]; then
    [ -n "$_src_root" ] && [ -n "$_libmpv" ] && [ -n "$_json_out" ] && [ -n "$_txt_out" ] || \
      die "Standalone mode requires --source-root, --libmpv, --json-out, and --txt-out"
    write_dovi_capability_manifest "$_src_root" "$_libmpv" "$_json_out" "$_txt_out"
  else
    init_workspace_paths
    stage_generate_manifest
  fi
fi
