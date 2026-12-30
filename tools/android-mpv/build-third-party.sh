#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Stage: third-party
# Generates custom Android cross-build recipes (libdovi, libudfread, libbluray)
# and compiles all third-party native dependencies (dav1d, mbedtls, libxml2,
# ffmpeg, freetype, fribidi, harfbuzz, libass, shaderc, lcms2, libdovi,
# libudfread, libbluray) prior to libplacebo + libmpv compilation.

_FIRA_THIRD_PARTY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/android-mpv/common.sh
source "$_FIRA_THIRD_PARTY_DIR/common.sh"

write_libdovi_buildscript() {
  cat > "$BS_DIR/scripts/libdovi.sh" <<'EOF'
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
  chmod +x "$BS_DIR/scripts/libdovi.sh"
}

write_libudfread_buildscript() {
  cat > "$BS_DIR/scripts/libudfread.sh" <<'EOF'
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
  chmod +x "$BS_DIR/scripts/libudfread.sh"
}

write_libbluray_buildscript() {
  cat > "$BS_DIR/scripts/libbluray.sh" <<'EOF'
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
  chmod +x "$BS_DIR/scripts/libbluray.sh"
}

write_third_party_buildscripts() {
  [ -d "$BS_DIR/scripts" ] || die "Upstream buildscripts directory missing at $BS_DIR/scripts (run --stage apply-patches first)."
  write_libdovi_buildscript
  write_libudfread_buildscript
  write_libbluray_buildscript
  log_ok "Injected scripts/libdovi.sh, scripts/libudfread.sh, and scripts/libbluray.sh"
}

upstream_build_sh_supports_nodeps() {
  local build_sh="$BS_DIR/build.sh"
  [ -f "$build_sh" ] || return 1
  grep -Eq 'nodeps=1' "$build_sh" && grep -Eq -- '(-n\)|-n\|)' "$build_sh"
}

stage_build_third_party() {
  unset ENCODERS_GPL || true
  write_third_party_buildscripts

  cd "$BS_DIR"
  local stamp="$BS_DIR/prefix/arm64-v8a/.fira-third-party-built"
  rm -f "$stamp"

  if upstream_build_sh_supports_nodeps; then
    log_step "Building arm64-v8a third-party native dependencies (ffmpeg, libass, shaderc, lcms2, libdovi, libudfread, libbluray)..."
    local dep
    for dep in ffmpeg libass shaderc lcms2 libdovi libbluray; do
      log_step "Building third-party dependency: $dep"
      ./build.sh --arch arm64 "$dep"
    done
    test -s "$BS_DIR/prefix/arm64-v8a/lib/libdovi.a" || die "libdovi.a missing after third-party build"
    test -s "$BS_DIR/prefix/arm64-v8a/include/libdovi/rpu_parser.h" || die "libdovi/rpu_parser.h missing after third-party build"
    mkdir -p "$BS_DIR/prefix/arm64-v8a"
    date -u '+%Y-%m-%dT%H:%M:%SZ' > "$stamp"
    log_ok "Third-party native dependencies built cleanly"
  else
    log_warn "Upstream build.sh does not expose -n (nodeps); deferring recursive third-party compilation to build-libmpv stage."
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  preflight_build_environment
  init_workspace_paths
  stage_build_third_party
fi
