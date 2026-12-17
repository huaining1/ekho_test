#!/usr/bin/env bash
# Build Ekho 9.0 for MI30x (Allwinner V3s): Mandarin only, MP3 output.
#
# Usage:
#   ./build.sh            build everything and write release/ekho-board-zh-only.tar.gz
#   ./build.sh clean      remove build/ (downloaded sources in third_party/ are kept)
#   ./build.sh distclean  remove build/ and the extracted sources (tarballs are kept)
#
# Environment overrides:
#   TC           cross toolchain root  (default: /usr/local/comtom_toolchain/mi30x/mi30_toolchain)
#   INSTALL_DIR  install path on board (default: /app/comtom/bin/ekho); used as the
#                built-in voice data path, so EKHO_DATA_PATH is not needed on the board
#   JOBS         parallel make jobs    (default: nproc)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
THIRD="$ROOT/third_party"
BUILD="$ROOT/build"
STAGE="$BUILD/stage"          # cross-built Sonic + libsndfile
DEPS="$STAGE/opt/ekho"
RELEASE="$ROOT/release"
PKG_NAME="ekho-board-zh-only"

TC="${TC:-/usr/local/comtom_toolchain/mi30x/mi30_toolchain}"
INSTALL_DIR="${INSTALL_DIR:-/app/comtom/bin/ekho}"
JOBS="${JOBS:-$(nproc)}"

CROSS="$TC/bin/arm-linux-gnueabihf-"
TARGET_CC="${CROSS}gcc"
TARGET_CXX="${CROSS}g++"
TARGET_AR="${CROSS}ar"
TARGET_RANLIB="${CROSS}ranlib"
TARGET_STRIP="${CROSS}strip"
TARGET_READELF="${CROSS}readelf"
SYSROOT="$TC/arm-linux-gnueabihf/libc"
LAME_INC="$SYSROOT/usr/include/comtom"   # the MI30x SDK keeps lame/lame.h here
LAME_SO="$SYSROOT/usr/lib/libmp3lame.so.0"
RPATH_FLAG="-Wl,-rpath,\$ORIGIN/../lib:/app/comtom/lib"

# name | tarball | url | sha256 | top-level directory inside the tarball
SOURCES=(
  "ekho-9.0|ekho-9.0.tar.xz|https://sourceforge.net/projects/e-guidedog/files/Ekho/9.0/ekho-9.0.tar.xz/download|fd8ef0c31c48142442a8d02c20cc5cf20ad4fc148ff7ea411ff82e865efa8c13|ekho-9.0"
  "sonic|sonic.tar.gz|https://codeload.github.com/waywardgeek/sonic/tar.gz/refs/tags/release-0.2.0|c7827ce576838467590ffa1f935fbe1049e896dfed6c515cf569ad3779c24085|sonic-release-0.2.0"
  "libsndfile|libsndfile.tar.gz|https://codeload.github.com/libsndfile/libsndfile/tar.gz/refs/tags/1.2.2|ffe12ef8add3eaca876f04087734e6e8e029350082f3251f565fa9da55b52121|libsndfile-1.2.2"
  "utfcpp|utfcpp.tar.gz|https://codeload.github.com/nemtrif/utfcpp/tar.gz/refs/tags/v3.2.5|14fd1b3c466814cb4c40771b7f207b61d2c7a0aa6a5e620ca05c00df27f25afd|utfcpp-3.2.5"
)

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

check_env() {
  local t
  for t in gcc make cmake curl tar xz gzip patch sha256sum; do
    command -v "$t" >/dev/null || die "host tool not found: $t"
  done
  for t in "$TARGET_CC" "$TARGET_CXX" "$TARGET_STRIP" "$TARGET_READELF"; do
    [ -x "$t" ] || die "cross tool not found: $t (set TC=...)"
  done
  [ -f "$LAME_INC/lame/lame.h" ] || die "missing $LAME_INC/lame/lame.h in the SDK"
  [ -f "$LAME_SO" ] || die "missing $LAME_SO in the SDK"
}

fetch_sources() {
  log "Fetching sources"
  mkdir -p "$THIRD"
  local entry name tarball url sha topdir tb tmp
  for entry in "${SOURCES[@]}"; do
    IFS='|' read -r name tarball url sha topdir <<<"$entry"
    tb="$THIRD/$tarball"
    if [ ! -f "$tb" ]; then
      echo "  downloading $tarball"
      curl -fL --retry 5 --retry-delay 3 --connect-timeout 20 --max-time 1800 \
        -o "$tb.part" "$url"
      mv "$tb.part" "$tb"
    fi
    echo "$sha  $tb" | sha256sum -c --quiet - \
      || die "checksum mismatch: $tb (delete it and run again)"
    if [ ! -d "$THIRD/$name" ]; then
      tmp="$(mktemp -d "$THIRD/.extract.XXXXXX")"
      tar -xf "$tb" -C "$tmp"
      mv "$tmp/$topdir" "$THIRD/$name"
      rmdir "$tmp"
    fi
    echo "  ok  $name"
  done
}

write_toolchain_file() {
  mkdir -p "$BUILD"
  cat > "$BUILD/toolchain.cmake" <<EOF
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR arm)
set(CMAKE_C_COMPILER "$TARGET_CC")
set(CMAKE_CXX_COMPILER "$TARGET_CXX")
set(CMAKE_AR "$TARGET_AR")
set(CMAKE_SYSROOT "$SYSROOT")
set(CMAKE_FIND_ROOT_PATH "$STAGE" "$SYSROOT")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(CMAKE_C_FLAGS_INIT "-Os")
set(CMAKE_CXX_FLAGS_INIT "-Os")
EOF
}

build_sonic() {
  if [ -f "$DEPS/lib/libsonic.so.0.2.0" ]; then
    echo "  sonic already built"
    return
  fi
  log "Building Sonic (ARM)"
  rm -rf "$BUILD/sonic"
  cp -a "$THIRD/sonic" "$BUILD/sonic"
  make -C "$BUILD/sonic" CC="$TARGET_CC" AR="$TARGET_AR" \
    CFLAGS="-Os --sysroot=$SYSROOT -fPIC -pthread" libsonic.so.0.2.0
  mkdir -p "$DEPS/lib" "$DEPS/include"
  cp -a "$BUILD/sonic"/libsonic.so* "$DEPS/lib/"
  install -m644 "$BUILD/sonic/sonic.h" "$DEPS/include/sonic.h"
}

build_sndfile() {
  if [ -f "$DEPS/lib/libsndfile.so.1.0.37" ]; then
    echo "  libsndfile already built"
    return
  fi
  log "Building libsndfile (ARM, WAV + built-in GSM 6.10 only)"
  cmake -S "$THIRD/libsndfile" -B "$BUILD/sndfile-arm" \
    -DCMAKE_TOOLCHAIN_FILE="$BUILD/toolchain.cmake" \
    -DCMAKE_BUILD_TYPE=MinSizeRel \
    -DCMAKE_INSTALL_PREFIX=/opt/ekho \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=ON \
    -DBUILD_PROGRAMS=OFF \
    -DBUILD_EXAMPLES=OFF \
    -DBUILD_TESTING=OFF \
    -DENABLE_EXTERNAL_LIBS=OFF \
    -DENABLE_MPEG=OFF \
    -DENABLE_CPACK=OFF \
    -DINSTALL_PKGCONFIG_MODULE=ON >/dev/null
  cmake --build "$BUILD/sndfile-arm" --parallel "$JOBS"
  DESTDIR="$STAGE" cmake --install "$BUILD/sndfile-arm" >/dev/null
}

build_wav2gsm() {
  if [ -x "$BUILD/wav2gsm" ]; then
    return
  fi
  log "Building host tool wav2gsm"
  cmake -S "$THIRD/libsndfile" -B "$BUILD/sndfile-host" \
    -DCMAKE_C_COMPILER=gcc \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_PROGRAMS=OFF \
    -DBUILD_EXAMPLES=OFF \
    -DBUILD_TESTING=OFF \
    -DENABLE_EXTERNAL_LIBS=OFF \
    -DENABLE_MPEG=OFF \
    -DENABLE_CPACK=OFF >/dev/null
  cmake --build "$BUILD/sndfile-host" --target sndfile --parallel "$JOBS" >/dev/null
  gcc -O2 -I"$THIRD/libsndfile/include" -I"$BUILD/sndfile-host/include" \
    "$ROOT/tools/wav2gsm.c" "$BUILD/sndfile-host/libsndfile.a" -lm -o "$BUILD/wav2gsm"
}

build_ekho() {
  local E="$BUILD/ekho"
  log "Preparing Ekho source (patches/)"
  rm -rf "$E"
  cp -a "$THIRD/ekho-9.0" "$E"
  local p
  for p in "$ROOT"/patches/*.patch; do
    echo "  apply $(basename "$p")"
    patch -s -d "$E" -p1 < "$p"
  done
  cp -a "$ROOT/patches/overlay/." "$E/"

  # Link libmp3lame through a directory that has no libmp3lame.la, so libtool
  # does not add the SDK path to the binary's RPATH.
  mkdir -p "$BUILD/lamelink"
  ln -sf "$LAME_SO" "$BUILD/lamelink/libmp3lame.so"

  log "Configuring Ekho (prefix $INSTALL_DIR)"
  (
    cd "$E"
    CC="$TARGET_CC" CXX="$TARGET_CXX" AR="$TARGET_AR" RANLIB="$TARGET_RANLIB" \
    CPPFLAGS="-I$DEPS/include -I$THIRD/utfcpp/source -I$LAME_INC" \
    CFLAGS="-Os -ffunction-sections -fdata-sections --sysroot=$SYSROOT" \
    CXXFLAGS="-Os -ffunction-sections -fdata-sections --sysroot=$SYSROOT" \
    LDFLAGS="--sysroot=$SYSROOT -L$BUILD/lamelink -L$DEPS/lib -Wl,-rpath-link,$DEPS/lib -Wl,-z,origin -Wl,-rpath,'\$\$ORIGIN/../lib:/app/comtom/lib' -Wl,--gc-sections" \
    ./configure \
      --build="$(gcc -dumpmachine)" \
      --host="$("$TARGET_CC" -dumpmachine)" \
      --prefix="$INSTALL_DIR" \
      --without-pulseaudio \
      --without-soxr \
      --with-mp3lame >"$BUILD/ekho-configure.log" 2>&1 \
      || { tail -n 30 "$BUILD/ekho-configure.log"; die "Ekho configure failed (see build/ekho-configure.log)"; }
    grep -q '#define HAVE_MP3LAME 1' config.h || die "configure did not enable MP3 output"
  )

  # symbol_array.cpp is a 180 KB generated table that takes minutes to compile
  # at -Os; reuse the object while its inputs are unchanged.
  local key cache="$BUILD/cache"
  mkdir -p "$cache"
  key="$( (cat "$E/src/symbol_array.cpp" "$E/src/ekho_dict.h" "$E/config.h"; echo "$TARGET_CXX") | sha256sum | cut -c1-64)"
  local make_extra=()
  if [ -f "$cache/symbol_array.o" ] && [ "$(cat "$cache/symbol_array.key" 2>/dev/null)" = "$key" ]; then
    echo "  reusing cached symbol_array.o"
    cp -a "$cache/symbol_array.o" "$E/src/libekho_a-symbol_array.o"
    make_extra=(-o src/libekho_a-symbol_array.o)
  fi

  log "Compiling Ekho"
  make -C "$E" "${make_extra[@]}" -j"$JOBS" ekho >"$BUILD/ekho-make.log" 2>&1 \
    || { tail -n 40 "$BUILD/ekho-make.log"; die "Ekho build failed (see build/ekho-make.log)"; }
  cp -a "$E/src/libekho_a-symbol_array.o" "$cache/symbol_array.o"
  echo "$key" > "$cache/symbol_array.key"

  if "$TARGET_READELF" -d "$E/ekho" | grep -q 'libespeak-ng'; then
    die "ekho still links libespeak-ng"
  fi
}

build_demo() {
  log "Building examples/tts_demo"
  local E="$BUILD/ekho"
  "$TARGET_CXX" --sysroot="$SYSROOT" -std=c++11 -Os \
    -I"$E" -I"$E/src" -I"$DEPS/include" -I"$THIRD/utfcpp/source" -I"$LAME_INC" \
    "$ROOT/examples/tts_demo.cpp" "$E/libekho.a" \
    -L"$BUILD/lamelink" -L"$DEPS/lib" -Wl,-rpath-link,"$DEPS/lib" "$RPATH_FLAG" \
    -lmp3lame -lsonic -lsndfile -pthread -lm \
    -o "$BUILD/tts_demo"
  "$TARGET_STRIP" --strip-all "$BUILD/tts_demo"
}

package() {
  log "Packaging"
  local R="$BUILD/board-root" B="$BUILD/board-root/ekho"
  local data="$THIRD/ekho-9.0/ekho-data"
  rm -rf "$R"
  mkdir -p "$B/bin" "$B/lib" "$B/share/ekho-data/alphabet"

  install -m755 "$BUILD/ekho/ekho" "$B/bin/ekho"
  "$TARGET_STRIP" --strip-all --remove-section=.comment --remove-section=.note "$B/bin/ekho"

  cp -a "$DEPS/lib"/libsndfile.so* "$DEPS/lib"/libsonic.so* "$B/lib/"
  "$TARGET_STRIP" --strip-unneeded --remove-section=.comment --remove-section=.note \
    "$B/lib/libsndfile.so.1.0.37" "$B/lib/libsonic.so.0.2.0"

  install -m644 "$data/pinyin.voice" "$data/pinyin.index" "$data/zh.dict" "$B/share/ekho-data/"
  local f
  for f in "$data"/alphabet/[a-z].wav; do
    "$BUILD/wav2gsm" "$f" "$B/share/ekho-data/alphabet/$(basename "$f")"
  done

  mkdir -p "$RELEASE"
  local out="$RELEASE/$PKG_NAME.tar.gz"
  tar --sort=name --owner=0 --group=0 --numeric-owner -C "$R" -cf - ekho | gzip -9n > "$out"
  (cd "$RELEASE" && sha256sum "$PKG_NAME.tar.gz" > "$PKG_NAME.tar.gz.sha256")

  echo
  echo "------------------------------------------------------------------"
  "$TARGET_READELF" -d "$B/bin/ekho" | grep -E 'NEEDED|RPATH|RUNPATH' | sed 's/^ */  /'
  echo
  local item
  for item in "$B" "$B/bin/ekho" "$B/lib" "$B/share/ekho-data/pinyin.voice" \
              "$B/share/ekho-data/zh.dict" "$B/share/ekho-data/alphabet"; do
    printf '  %-6s %s\n' "$(du -sh "$item" | cut -f1)" "${item#$R/}"
  done
  echo
  ls -l "$out" | awk '{printf "  %s  %s bytes\n", $NF, $5}'
  echo "  install dir on board: $INSTALL_DIR"
  echo "------------------------------------------------------------------"
}

case "${1:-all}" in
  all)
    check_env
    fetch_sources
    write_toolchain_file
    log "Building dependencies"
    build_sonic
    build_sndfile
    build_wav2gsm
    build_ekho
    build_demo
    package
    ;;
  clean)
    rm -rf "$BUILD"
    ;;
  distclean)
    rm -rf "$BUILD"
    for entry in "${SOURCES[@]}"; do
      IFS='|' read -r name _ <<<"$entry"
      rm -rf "${THIRD:?}/$name"
    done
    ;;
  *)
    sed -n '2,15p' "$0"
    exit 2
    ;;
esac
