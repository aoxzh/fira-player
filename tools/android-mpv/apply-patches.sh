#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Stage: apply-patches
# Syncs Predidit/libmpv-android-video-build, links host Android SDK/NDK,
# fetches pinned MIT libdovi + LGPL libudfread/libbluray, applies Android
# Blu-ray patches 005..008, and patches upstream depinfo/libplacebo/ffmpeg/mpv
# buildscripts with anchored checks.

_FIRA_APPLY_PATCHES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/android-mpv/common.sh
source "$_FIRA_APPLY_PATCHES_DIR/common.sh"

sync_upstream_sources() {
  git_sync_ref "$UPSTREAM_REF" "$UPSTREAM_REPO" "$UPSTREAM_DIR"
  if [ "$UPSTREAM_REF" = "v1.3.2" ]; then
    verify_pinned_git_sha "$UPSTREAM_DIR" "$UPSTREAM_PINNED_SHA" "libmpv-android-video-build v1.3.2"
  fi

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

  log_step "Downloading upstream LGPL dependencies..."
  chmod +x include/download-deps.sh patch.sh build.sh
  ./include/download-deps.sh
  ./patch.sh

  # Fail fast if the selected Android NDK ships Vulkan headers older than mpv requires.
  verify_ndk_vulkan_headers "$HOST_ANDROID_NDK" "$BS_DIR/deps/mpv/meson.build"
}

fetch_extra_sources() {
  cd "$BS_DIR"

  # ---------------------------------------------------------------------------
  # Fetch & SHA256-verify pinned MIT libdovi (quietvoid/dovi_tool dolby_vision)
  # ---------------------------------------------------------------------------
  log_step "Fetching MIT libdovi ${LIBDOVI_VERSION} (commit ${LIBDOVI_COMMIT})..."
  local libdovi_tarball="$WORK_DIR/libdovi-${LIBDOVI_VERSION}.tar.gz"
  if [ ! -s "$libdovi_tarball" ] || ! verify_file_sha256 "$libdovi_tarball" "$LIBDOVI_SHA256" 2>/dev/null; then
    rm -f "$libdovi_tarball"
    curl -fsSL --retry 3 --connect-timeout 20 -o "$libdovi_tarball" "$LIBDOVI_URL"
  fi
  verify_file_sha256 "$libdovi_tarball" "$LIBDOVI_SHA256"
  log_ok "libdovi-${LIBDOVI_VERSION}.tar.gz SHA256 verified ($LIBDOVI_SHA256)"

  if [ ! -f "deps/libdovi/.fira-libdovi-sha256" ] || [ "$(cat deps/libdovi/.fira-libdovi-sha256)" != "$LIBDOVI_SHA256" ]; then
    rm -rf deps/libdovi
    mkdir -p deps/libdovi
    tar -xzf "$libdovi_tarball" --strip-components=1 -C deps/libdovi
    printf '%s' "$LIBDOVI_SHA256" > deps/libdovi/.fira-libdovi-sha256
  fi
  test -s deps/libdovi/dolby_vision/Cargo.toml || die "deps/libdovi/dolby_vision/Cargo.toml missing after extraction"
  test -s deps/libdovi/dolby_vision/Cargo.lock || die "deps/libdovi/dolby_vision/Cargo.lock missing after extraction"

  # ---------------------------------------------------------------------------
  # Fetch libudfread (LGPLv2.1+) and libbluray (LGPLv2.1+)
  # ---------------------------------------------------------------------------
  log_step "Fetching libudfread ${LIBUDFREAD_VERSION} (LGPLv2.1+)..."
  git_sync_ref "$LIBUDFREAD_VERSION" "$LIBUDFREAD_REPO" deps/libudfread
  if [ "$LIBUDFREAD_VERSION" = "1.2.0" ]; then
    verify_pinned_git_sha deps/libudfread "$LIBUDFREAD_PINNED_SHA" "libudfread 1.2.0"
  fi

  log_step "Fetching libbluray ${LIBBLURAY_VERSION} (LGPLv2.1+)..."
  git_sync_ref "$LIBBLURAY_VERSION" "$LIBBLURAY_REPO" deps/libbluray
  git -C deps/libbluray clean -fdx
  if [ "$LIBBLURAY_VERSION" = "1.5.1" ]; then
    verify_pinned_git_sha deps/libbluray "$LIBBLURAY_PINNED_SHA" "libbluray 1.5.1"
  fi
}

apply_libbluray_patches() {
  resolve_python
  log_step "Applying fandangos Android Blu-ray patches (005..008) to libbluray..."
  "$PYTHON_BIN" - "$BS_DIR/deps/libbluray" <<'PY'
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
}

patch_upstream_buildscripts() {
  resolve_python
  cd "$BS_DIR"
  log_step "Wiring libdovi, libudfread, libbluray, libplacebo, LGPL Blu-ray FFmpeg codecs, and mpv -Dlibbluray=enabled..."
  "$PYTHON_BIN" - "$BS_DIR" <<'PY'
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
}

stage_apply_patches() {
  sync_upstream_sources
  fetch_extra_sources
  apply_libbluray_patches
  patch_upstream_buildscripts
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  preflight_build_environment
  init_workspace_paths
  stage_apply_patches
fi
