#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Cross-platform ELF / PE / Mach-O / AR verifier for libmpv LGPL + Dolby Vision capabilities.

Inspects native binaries via readelf/nm when available, combined with boundary-checked
raw byte scans so stripped binaries (and PE DLLs without binutils) are still probed
accurately. Uses only the Python 3 standard library.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

SCHEMA_VERSION = "fira.libmpv-dovi-probe.v1"

GPL_FORBIDDEN_LITERALS = (
    b"--enable-gpl",
    b"libx264",
    b"libx265",
    b"libxvid",
    b"libdvdnav",
    b"libsmbclient",
)

GPL_FORBIDDEN_REGEXES = (
    ("CONFIG_GPL=1", re.compile(rb"(?m)\bCONFIG_GPL\s*[= ]\s*1\b")),
    ("gpl=true", re.compile(rb"(?i)(?<![a-z0-9_-])gpl\s*=\s*true\b")),
)

BLURAY_MARKERS = ("libbluray", "LIBBLURAY_CP")

PL_DOVI_MARKERS = (
    "sh_dovi_compose_nlq",
    "pl_shader_dovi_reshape",
    "pl_map_avdovi_metadata",
)

PL_LIBDOVI_REQUIRED_SYMBOLS = (
    "dovi_parse_unspec62_nalu",
    "dovi_rpu_get_header",
    "dovi_rpu_get_vdr_dm_data",
    "pl_hdr_metadata_from_dovi_rpu",
)

LIBDOVI_ARCHIVE_REQUIRED_SYMBOLS = (
    "dovi_parse_rpu",
    "dovi_parse_unspec62_nalu",
)

FFMPEG_DOVI_MARKERS = (
    "AV_FRAME_DATA_DOVI_METADATA",
    "DOVI_RPU_BUFFER",
    "dovi_rpu",
    "ff_dovi_rpu_parse",
)

MACHO_MAGICS = {
    b"\xfe\xed\xfa\xce",  # MH_MAGIC
    b"\xce\xfa\xed\xfe",  # MH_CIGAM
    b"\xfe\xed\xfa\xcf",  # MH_MAGIC_64
    b"\xcf\xfa\xed\xfe",  # MH_CIGAM_64
}

MACHO_FAT_MAGICS = {
    b"\xca\xfe\xba\xbe",  # FAT_MAGIC (also Java class magic; disambiguated via nfat_arch)
    b"\xbe\xba\xfe\xca",  # FAT_CIGAM
}

MPV_VERSION_RE = re.compile(rb"mpv v(\d+\.\d+\.\d+(?:-[A-Za-z0-9._-]+)?)")
LIBPLACEBO_VERSION_RE = re.compile(
    rb"libplacebo v(\d+\.\d+\.\d+(?: \([^)\r\n]{1,64}\))?)"
)
LIBPLACEBO_ALT_VERSION_RE = re.compile(
    rb"(?<![A-Za-z0-9._-])v(7\.\d+\.\d+ \(v7\.\d+\.\d+-[A-Za-z0-9._-]+\))"
)
LIBDOVI_VERSION_RE = re.compile(rb"libdovi[- /v](\d+\.\d+\.\d+)")


def detect_binary_format(data: bytes) -> str:
    """Detect ELF, PE, Mach-O, or AR archive format from magic bytes."""
    if data.startswith(b"\x7fELF"):
        return "elf"
    if data.startswith(b"!<arch>\n"):
        return "ar"
    if len(data) >= 0x40 and data[:2] == b"MZ":
        e_lfanew = struct.unpack_from("<I", data, 0x3C)[0]
        if e_lfanew + 4 <= len(data) and data[e_lfanew : e_lfanew + 4] == b"PE\x00\x00":
            return "pe"
    if len(data) >= 4:
        magic = data[:4]
        if magic in MACHO_MAGICS:
            return "mach-o"
        if magic in MACHO_FAT_MAGICS and len(data) >= 8:
            fmt = ">I" if magic == b"\xca\xfe\xba\xbe" else "<I"
            nfat_arch = struct.unpack_from(fmt, data, 4)[0]
            # Java class files start with 0xCAFEBABE followed by minor/major versions (major >= 45).
            if 1 <= nfat_arch <= 20:
                return "mach-o"
    return "unknown"


def _token_in_bytes(
    data: bytes, token: str, *, allow_leading_underscore: bool = False
) -> bool:
    raw = token.encode("ascii")
    if raw not in data:
        return False
    prefix = rb"_?" if allow_leading_underscore else rb""
    pattern = re.compile(
        rb"(?<![A-Za-z0-9_])" + prefix + re.escape(raw) + rb"(?![A-Za-z0-9_])"
    )
    return pattern.search(data) is not None


def _token_in_text(
    text: str, token: str, *, allow_leading_underscore: bool = False
) -> bool:
    if token not in text:
        return False
    prefix = r"_?" if allow_leading_underscore else r""
    pattern = re.compile(
        r"(?<![A-Za-z0-9_])" + prefix + re.escape(token) + r"(?![A-Za-z0-9_])"
    )
    return pattern.search(text) is not None


def _run_tool(cmd: list[str]) -> str:
    try:
        proc = subprocess.run(
            cmd,
            check=False,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=60,
        )
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return proc.stdout.decode("utf-8", errors="replace")


def collect_symbol_text(path: Path, fmt: str) -> tuple[str, list[str]]:
    """Collect symbol table text using readelf/nm when available."""
    chunks: list[str] = []
    tools_used: list[str] = []

    if fmt == "elf":
        for tool in ("readelf", "llvm-readelf"):
            exe = shutil.which(tool)
            if exe:
                out = _run_tool([exe, "-sW", str(path)])
                if out:
                    chunks.append(out)
                    tools_used.append(tool)
                break
        if not tools_used:
            for tool in ("nm", "llvm-nm"):
                exe = shutil.which(tool)
                if exe:
                    out_d = _run_tool([exe, "-D", str(path)])
                    out_s = _run_tool([exe, str(path)])
                    if out_d or out_s:
                        chunks.append(out_d)
                        chunks.append(out_s)
                        tools_used.append(tool)
                    break
    elif fmt == "mach-o":
        for tool in ("nm", "llvm-nm"):
            exe = shutil.which(tool)
            if exe:
                out = _run_tool([exe, "-gU", str(path)])
                out_all = _run_tool([exe, str(path)])
                if out or out_all:
                    chunks.append(out)
                    chunks.append(out_all)
                    tools_used.append(tool)
                break
    elif fmt == "ar":
        for tool in ("nm", "llvm-nm"):
            exe = shutil.which(tool)
            if exe:
                out = _run_tool([exe, "--defined-only", str(path)])
                if out:
                    chunks.append(out)
                    tools_used.append(tool)
                break

    return "\n".join(chunks), tools_used


def _find_markers(
    tokens: tuple[str, ...],
    sym_text: str,
    data: bytes,
    *,
    allow_leading_underscore: bool = False,
) -> list[str]:
    found: list[str] = []
    for tok in tokens:
        if (
            sym_text
            and _token_in_text(
                sym_text, tok, allow_leading_underscore=allow_leading_underscore
            )
        ) or _token_in_bytes(
            data, tok, allow_leading_underscore=allow_leading_underscore
        ):
            found.append(tok)
    return found


def find_gpl_markers(data: bytes) -> list[str]:
    hits = [tok.decode("ascii") for tok in GPL_FORBIDDEN_LITERALS if tok in data]
    for label, regex in GPL_FORBIDDEN_REGEXES:
        if label not in hits and regex.search(data) is not None:
            hits.append(label)
    return hits


def detect_versions(data: bytes) -> dict[str, str | None]:
    def _first(regex: re.Pattern[bytes]) -> str | None:
        m = regex.search(data)
        return m.group(1).decode("ascii", errors="replace") if m else None

    return {
        "mpv": _first(MPV_VERSION_RE),
        "libplacebo": _first(LIBPLACEBO_VERSION_RE) or _first(LIBPLACEBO_ALT_VERSION_RE),
        "libdovi": _first(LIBDOVI_VERSION_RE),
    }


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def probe_archive(path: Path) -> dict[str, Any]:
    data = path.read_bytes()
    fmt = detect_binary_format(data)
    sym_text, tools_used = collect_symbol_text(path, fmt)
    allow_leading_underscore = fmt in ("mach-o", "ar")
    found = _find_markers(
        LIBDOVI_ARCHIVE_REQUIRED_SYMBOLS,
        sym_text,
        data,
        allow_leading_underscore=allow_leading_underscore,
    )
    missing = [s for s in LIBDOVI_ARCHIVE_REQUIRED_SYMBOLS if s not in found]
    return {
        "path": str(path),
        "format": fmt,
        "size": len(data),
        "sha256": sha256_bytes(data),
        "symbol_tools": tools_used,
        "symbols_found": found,
        "symbols_missing": missing,
        "ok": len(missing) == 0,
    }


def probe_binary(path: Path, archive_path: Path | None = None) -> dict[str, Any]:
    data = path.read_bytes()
    fmt = detect_binary_format(data)
    sym_text, tools_used = collect_symbol_text(path, fmt)
    allow_leading_underscore = fmt in ("mach-o", "ar")

    gpl_markers = find_gpl_markers(data)
    bluray_markers = _find_markers(BLURAY_MARKERS, sym_text, data)
    pl_dovi_markers = _find_markers(
        PL_DOVI_MARKERS,
        sym_text,
        data,
        allow_leading_underscore=allow_leading_underscore,
    )
    pl_libdovi_symbols = _find_markers(
        PL_LIBDOVI_REQUIRED_SYMBOLS,
        sym_text,
        data,
        allow_leading_underscore=allow_leading_underscore,
    )
    pl_libdovi_missing = [
        s for s in PL_LIBDOVI_REQUIRED_SYMBOLS if s not in pl_libdovi_symbols
    ]
    ffmpeg_dovi_markers = _find_markers(
        FFMPEG_DOVI_MARKERS,
        sym_text,
        data,
        allow_leading_underscore=allow_leading_underscore,
    )

    archive_info = probe_archive(archive_path) if archive_path is not None else None
    has_pl_dovi = len(pl_dovi_markers) > 0
    has_pl_libdovi = len(pl_libdovi_missing) == 0
    has_ffmpeg_dovi = len(ffmpeg_dovi_markers) > 0
    archive_ok = archive_info["ok"] if archive_info is not None else True

    return {
        "schema": SCHEMA_VERSION,
        "verification_scope": "build_time_only",
        "binary": str(path),
        "binary_format": fmt,
        "binary_size": len(data),
        "binary_sha256": sha256_bytes(data),
        "symbol_tools": tools_used,
        "lgpl_clean": len(gpl_markers) == 0,
        "gpl_markers": gpl_markers,
        "has_libbluray": all(m in bluray_markers for m in BLURAY_MARKERS),
        "bluray_markers": bluray_markers,
        "has_pl_dovi": has_pl_dovi,
        "pl_dovi_markers": pl_dovi_markers,
        "has_pl_libdovi": has_pl_libdovi,
        "pl_libdovi_symbols": pl_libdovi_symbols,
        "pl_libdovi_missing_symbols": pl_libdovi_missing,
        "has_ffmpeg_dovi": has_ffmpeg_dovi,
        "ffmpeg_dovi_markers": ffmpeg_dovi_markers,
        # Granular build-time vs runtime-verified capability fields (aligned with fira.dovi-capability.v2)
        "build_supports_dovi": has_pl_dovi,
        "build_has_libdovi_symbols": has_pl_libdovi,
        "rpu_parser_available": has_pl_libdovi and has_ffmpeg_dovi and archive_ok,
        "rpu_runtime_parsed": False,
        "rpu_applied": False,
        "reshaping_verified": False,
        "pixel_output_verified": False,
        "hdr_output_verified": False,
        "archive": archive_info,
        "detected_versions": detect_versions(data),
    }


def run_self_test() -> int:
    # 1. Magic byte detection checks.
    elf_bytes = b"\x7fELF\x02\x01\x01" + b"\x00" * 64
    pe_bytes = bytearray(0x80)
    pe_bytes[0:2] = b"MZ"
    struct.pack_into("<I", pe_bytes, 0x3C, 0x40)
    pe_bytes[0x40:0x44] = b"PE\x00\x00"
    bad_pe = b"MZ" + b"\x00" * 16
    macho64_le = b"\xcf\xfa\xed\xfe" + b"\x00" * 28
    macho64_be = b"\xfe\xed\xfa\xcf" + b"\x00" * 28
    macho_fat = b"\xca\xfe\xba\xbe" + struct.pack(">I", 2) + b"\x00" * 24
    java_class = b"\xca\xfe\xba\xbe" + struct.pack(">HH", 0, 61) + b"\x00" * 24
    ar_bytes = b"!<arch>\n" + b"dovi_parse_rpu\x00dovi_parse_unspec62_nalu\x00"

    assert detect_binary_format(elf_bytes) == "elf"
    assert detect_binary_format(bytes(pe_bytes)) == "pe"
    assert detect_binary_format(bad_pe) == "unknown"
    assert detect_binary_format(macho64_le) == "mach-o"
    assert detect_binary_format(macho64_be) == "mach-o"
    assert detect_binary_format(macho_fat) == "mach-o"
    assert detect_binary_format(java_class) == "unknown"
    assert detect_binary_format(ar_bytes) == "ar"

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)

        # 2. PL_HAVE_DOVI-only PE binary (no libdovi, clean LGPL, FFmpeg DoVi).
        pe_dovi_only = root / "dovi_only.dll"
        pe_dovi_only.write_bytes(
            bytes(pe_bytes)
            + b"\x00sh_dovi_compose_nlq\x00AV_FRAME_DATA_DOVI_METADATA\x00"
            + b"libbluray\x00LIBBLURAY_CP\x00"
            + b"mpv v0.42.0-test\x00libplacebo v7.420.0 (abc)\x00"
        )
        res1 = probe_binary(pe_dovi_only)
        assert res1["schema"] == SCHEMA_VERSION
        assert res1["verification_scope"] == "build_time_only"
        assert res1["binary_format"] == "pe"
        assert res1["lgpl_clean"] is True
        assert res1["has_libbluray"] is True
        assert res1["has_pl_dovi"] is True
        assert res1["has_pl_libdovi"] is False
        assert res1["has_ffmpeg_dovi"] is True
        assert res1["build_supports_dovi"] is True
        assert res1["build_has_libdovi_symbols"] is False
        assert res1["rpu_parser_available"] is False
        assert res1["rpu_runtime_parsed"] is False
        assert res1["rpu_applied"] is False
        assert res1["reshaping_verified"] is False
        assert res1["pixel_output_verified"] is False
        assert res1["hdr_output_verified"] is False
        assert res1["detected_versions"]["mpv"] == "0.42.0-test"

        # 3. Full ELF binary with all 4 libdovi symbols + matching AR archive.
        elf_full = root / "libmpv.so"
        elf_full.write_bytes(
            elf_bytes
            + b"\x00pl_shader_dovi_reshape\x00dovi_rpu\x00"
            + b"dovi_parse_unspec62_nalu\x00dovi_rpu_get_header\x00"
            + b"dovi_rpu_get_vdr_dm_data\x00pl_hdr_metadata_from_dovi_rpu\x00"
            + b"libdovi 3.5.0\x00"
        )
        libdovi_a = root / "libdovi.a"
        libdovi_a.write_bytes(ar_bytes)
        res2 = probe_binary(elf_full, libdovi_a)
        assert res2["binary_format"] == "elf"
        assert res2["has_pl_libdovi"] is True
        assert res2["pl_libdovi_missing_symbols"] == []
        assert res2["build_supports_dovi"] is True
        assert res2["build_has_libdovi_symbols"] is True
        assert res2["rpu_parser_available"] is True
        assert res2["rpu_runtime_parsed"] is False
        assert res2["rpu_applied"] is False
        assert res2["reshaping_verified"] is False
        assert res2["pixel_output_verified"] is False
        assert res2["hdr_output_verified"] is False
        assert res2["archive"] is not None and res2["archive"]["ok"] is True
        assert res2["detected_versions"]["libdovi"] == "3.5.0"

        # 3b. Missing libdovi.a parser symbols must mark rpu_parser_available=False.
        bad_ar = root / "libdovi_bad.a"
        bad_ar.write_bytes(b"!<arch>\n\x00dovi_parse_unspec62_nalu\x00")
        res2b = probe_binary(elf_full, bad_ar)
        assert res2b["archive"] is not None and res2b["archive"]["ok"] is False
        assert res2b["build_has_libdovi_symbols"] is True
        assert res2b["rpu_parser_available"] is False

        # 4. GPL contamination + partial libdovi must fail gates.
        elf_gpl = root / "bad.so"
        elf_gpl.write_bytes(
            elf_bytes
            + b"\x00--enable-gpl\x00libx264\x00CONFIG_GPL=1\x00"
            + b"dovi_parse_unspec62_nalu\x00dovi_parse_unspec62_nalu_extra\x00"
        )
        res3 = probe_binary(elf_gpl)
        assert res3["lgpl_clean"] is False
        assert "CONFIG_GPL=1" in res3["gpl_markers"]
        assert "libx264" in res3["gpl_markers"]
        assert res3["has_pl_libdovi"] is False

        # 5. Word boundary guard: suffix-polluted symbol must NOT match required symbol.
        elf_boundary = root / "boundary.so"
        elf_boundary.write_bytes(
            elf_bytes
            + b"\x00dovi_parse_unspec62_nalu_stub\x00dovi_rpu_get_header\x00"
            + b"dovi_rpu_get_vdr_dm_data\x00pl_hdr_metadata_from_dovi_rpu\x00"
        )
        res4 = probe_binary(elf_boundary)
        assert res4["has_pl_libdovi"] is False
        assert "dovi_parse_unspec62_nalu" in res4["pl_libdovi_missing_symbols"]

        # 6. Mach-O & AR single leading '_' symbol prefix support (Darwin C ABI).
        macho_full = root / "libmpv.dylib"
        macho_full.write_bytes(
            macho64_le
            + b"\x00_pl_shader_dovi_reshape\x00_pl_map_avdovi_metadata\x00"
            + b"_dovi_parse_unspec62_nalu\x00_dovi_rpu_get_header\x00"
            + b"_dovi_rpu_get_vdr_dm_data\x00_pl_hdr_metadata_from_dovi_rpu\x00"
            + b"_ff_dovi_rpu_parse\x00"
        )
        macho_ar = root / "libdovi_darwin.a"
        macho_ar.write_bytes(
            b"!<arch>\n\x00_dovi_parse_rpu\x00_dovi_parse_unspec62_nalu\x00"
        )
        res5 = probe_binary(macho_full, macho_ar)
        assert res5["binary_format"] == "mach-o"
        assert res5["lgpl_clean"] is True
        assert res5["has_pl_dovi"] is True
        assert res5["has_pl_libdovi"] is True
        assert res5["pl_libdovi_missing_symbols"] == []
        assert res5["has_ffmpeg_dovi"] is True
        assert res5["archive"] is not None and res5["archive"]["ok"] is True

        # Ensure double-underscore, prefix-polluted, and suffix-polluted symbols fail on Mach-O,
        # and leading '_' still fails on ELF.
        macho_bad_prefix = root / "bad_prefix.dylib"
        macho_bad_prefix.write_bytes(
            macho64_le
            + b"\x00__dovi_parse_unspec62_nalu\x00foo_dovi_rpu_get_header\x00"
            + b"_dovi_rpu_get_vdr_dm_data_stub\x00_pl_hdr_metadata_from_dovi_rpu\x00"
        )
        res5b = probe_binary(macho_bad_prefix)
        assert res5b["has_pl_libdovi"] is False
        assert res5b["pl_libdovi_symbols"] == ["pl_hdr_metadata_from_dovi_rpu"]

        elf_leading_underscore = root / "elf_underscore.so"
        elf_leading_underscore.write_bytes(
            elf_bytes + b"\x00_dovi_parse_unspec62_nalu\x00"
        )
        assert probe_binary(elf_leading_underscore)["pl_libdovi_symbols"] == []

        # 7. Boundary guard on gpl=true regex: negative cases must stay clean,
        #    and spaced/uppercase variants must report a single 'gpl=true' hit.
        elf_no_gpl = root / "no_gpl.so"
        elf_no_gpl.write_bytes(
            elf_bytes
            + b"\x00no_gpl=true\x00lgpl=true\x00non-gpl=true\x002gpl=true\x00gpl=true_flag\x00"
        )
        res6 = probe_binary(elf_no_gpl)
        assert res6["lgpl_clean"] is True
        assert res6["gpl_markers"] == []

        elf_spaced_gpl = root / "spaced_gpl.so"
        elf_spaced_gpl.write_bytes(elf_bytes + b"\x00gpl = true\x00")
        res7 = probe_binary(elf_spaced_gpl)
        assert res7["lgpl_clean"] is False
        assert res7["gpl_markers"] == ["gpl=true"]

    print("PASS: probe-libmpv-dovi.py self-test succeeded (ELF/PE/Mach-O/AR/boundary/GPL checks).")
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Probe libmpv binaries (ELF/PE/Mach-O) and libdovi.a for LGPL & Dolby Vision support."
    )
    parser.add_argument("--binary", help="Path to libmpv shared library (.so, .dll, .dylib, or Mach-O binary)")
    parser.add_argument("--archive", help="Optional path to static libdovi.a archive")
    parser.add_argument("--json", dest="json_out", help="Optional path to write JSON probe report (or '-' for stdout)")
    parser.add_argument("--require-lgpl", action="store_true", help="Exit non-zero if GPL markers are detected")
    parser.add_argument("--require-pl-dovi", action="store_true", help="Exit non-zero if libplacebo PL_HAVE_DOVI markers are missing")
    parser.add_argument("--require-libdovi", action="store_true", help="Exit non-zero if libplacebo PL_HAVE_LIBDOVI symbols (or archive symbols) are missing")
    parser.add_argument("--require-ffmpeg-dovi", action="store_true", help="Exit non-zero if FFmpeg DoVi markers are missing")
    parser.add_argument("--self-test", action="store_true", help="Run built-in unit self-test and exit")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)

    if args.self_test:
        return run_self_test()

    if not args.binary and not args.archive:
        sys.stderr.write("ERROR: Provide --binary <path> (and/or --archive <libdovi.a>), or --self-test.\n")
        return 1

    archive_path = Path(args.archive) if args.archive else None
    if archive_path is not None and not archive_path.is_file():
        sys.stderr.write(f"ERROR: Archive not found: {archive_path}\n")
        return 1

    if args.binary:
        binary_path = Path(args.binary)
        if not binary_path.is_file():
            sys.stderr.write(f"ERROR: Binary not found: {binary_path}\n")
            return 1
        report = probe_binary(binary_path, archive_path)
    else:
        assert archive_path is not None
        report = {
            "schema": SCHEMA_VERSION,
            "binary": None,
            "archive": probe_archive(archive_path),
        }

    payload = json.dumps(report, indent=2, sort_keys=False) + "\n"
    if args.json_out and args.json_out != "-":
        out_path = Path(args.json_out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(payload, encoding="utf-8")
    sys.stdout.write(payload)

    if args.binary:
        if args.require_lgpl and not report["lgpl_clean"]:
            sys.stderr.write(
                f"ERROR: LGPL gate failed for {args.binary}: GPL markers={report['gpl_markers']}\n"
            )
            return 2
        if args.require_pl_dovi and not report["has_pl_dovi"]:
            sys.stderr.write(
                f"ERROR: libplacebo PL_HAVE_DOVI gate failed for {args.binary}\n"
            )
            return 3
        if args.require_libdovi and not report["has_pl_libdovi"]:
            sys.stderr.write(
                f"ERROR: libplacebo PL_HAVE_LIBDOVI gate failed for {args.binary}: "
                f"missing={report['pl_libdovi_missing_symbols']}\n"
            )
            return 4
        if args.require_ffmpeg_dovi and not report["has_ffmpeg_dovi"]:
            sys.stderr.write(
                f"ERROR: FFmpeg DoVi gate failed for {args.binary}\n"
            )
            return 5

    if args.require_libdovi and report.get("archive") is not None and not report["archive"]["ok"]:
        sys.stderr.write(
            f"ERROR: libdovi archive gate failed for {args.archive}: "
            f"missing={report['archive']['symbols_missing']}\n"
        )
        return 4

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
