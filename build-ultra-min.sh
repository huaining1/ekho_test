#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Ekho 9.0 MI30x (Allwinner V3s) 量产极限瘦身构建脚本（含 MP3 输出支持）
# 生成产物：ekho-board-zh-en-ultra.tar.gz（普通话 + 英语 + MP3，板上 du 约 4.8~5.0 MB）
# 特点：不修改 src/ekho-9.0 和 stage/，所有临时构建隔离在 build/ 下完成。
# ==============================================================================

WORK="$(cd "$(dirname "$0")" && pwd)"
SRC="$WORK/src"
BUILD="$WORK/build"
STAGE="$WORK/stage"
PREFIX="/opt/ekho"

TC="${TC:-/usr/local/comtom_toolchain/mi30x/mi30_toolchain}"
TARGET_CC="$TC/bin/arm-linux-gnueabihf-gcc"
TARGET_CXX="$TC/bin/arm-linux-gnueabihf-g++"
TARGET_AR="$TC/bin/arm-linux-gnueabihf-ar"
TARGET_RANLIB="$TC/bin/arm-linux-gnueabihf-ranlib"
TARGET_STRIP="$TC/bin/arm-linux-gnueabihf-strip"
SDK_SYSROOT="$TC/arm-linux-gnueabihf/libc"

for req in \
  "$TARGET_CC" "$TARGET_CXX" "$TARGET_STRIP" \
  "$SRC/ekho-9.0/configure" \
  "$SRC/utfcpp/source/utf8.h" \
  "$STAGE$PREFIX/lib/libespeak-ng.so.1.52.0" \
  "$STAGE$PREFIX/lib/libsndfile.so.1.0.37" \
  "$STAGE$PREFIX/lib/libsonic.so.0.2.0" \
  "$STAGE$PREFIX/share/ekho-data/pinyin.voice" \
  "$STAGE$PREFIX/share/espeak-ng-data/en_dict" \
  "$SDK_SYSROOT/usr/include/comtom/lame/lame.h" \
  "$SDK_SYSROOT/usr/lib/libmp3lame.so.0"; do
  if [ ! -e "$req" ]; then
    echo "ERROR: missing required file: $req" >&2
    exit 1
  fi
done

# ------------------------------------------------------------------------------
# 1. 在独立目录重编极小版 ekho（去粤语 538KB 查表 + -Os + --gc-sections）
# ------------------------------------------------------------------------------
echo "[1/5] Building ultra-slim ekho (-Os, --gc-sections, no Cantonese gperf table)..."
ULTRA_SRC="$BUILD/ekho-ultra-src"
rm -rf "$ULTRA_SRC"
cp -a "$SRC/ekho-9.0" "$ULTRA_SRC"

# 用 5 行空桩替换 637KB 粤语 gperf 映射表（普通话/英语路径完全不调用）
cat > "$ULTRA_SRC/src/zhy_symbol_map.cpp" <<'EOF'
#include "zhy_symbol_map.h"
ekho::SymbolCode* ZHY_PHash::in_word_set(const char *str, unsigned int len) {
  (void)str;
  (void)len;
  return 0;
}
EOF

# 保护 getZhyPhon 防止误传 -v Cantonese 时空指针解引用
sed -i 's|return &mSymbolArray\[ZHY_PHash::in_word_set(sym, strlen(sym))->code\];|ekho::SymbolCode *sc = ZHY_PHash::in_word_set(sym, strlen(sym)); return sc ? \&mSymbolArray[sc->code] : 0;|' \
  "$ULTRA_SRC/src/ekho_dict.h"

# 修复 saveMp3() 临时 WAV 文件泄漏/并发冲突，优化 LAME 参数（纯 CBR、单声道、短句自动补足 >=1.25s 静音以适配 ctmediasrv 1s 起播缓存）
python3 - "$ULTRA_SRC/src/audio.cpp" <<'PYEOF'
import sys
from pathlib import Path

p = Path(sys.argv[1])
src = p.read_text(encoding="utf-8")

# 1. 引入 unistd.h 供 getpid() 使用
old_inc = '#include <sys/stat.h>\n'
new_inc = '#include <sys/stat.h>\n#include <unistd.h>\n'
assert old_inc in src, "missing sys/stat.h include"
src = src.replace(old_inc, new_inc, 1)

# 2. 临时文件名加入 PID，避免并发调用冲突
old_tmp = '  tempFilePath.append(to_string(count));\n'
new_tmp = '  tempFilePath.append(to_string(getpid()) + "_" + to_string(count));\n'
assert old_tmp in src, "missing genTempFilename append"
src = src.replace(old_tmp, new_tmp, 1)

# 3. sf_open 成功后立刻 unlink 临时 WAV，确保无论正常结束还是异常退出都不在 /tmp 残留文件
old_open = '  musicin = (FILE *)gs_pSndFileIn;\n'
new_open = '  remove(tmp_wav.c_str());\n  musicin = (FILE *)gs_pSndFileIn;\n'
assert old_open in src, "missing musicin assignment"
src = src.replace(old_open, new_open, 1)

# 4. 配置 LAME：禁用 Xing/VBR tag（纯 CBR MP3 帧），单声道明确设 MONO
old_lame = '  (void)lame_set_in_samplerate(gf, gs_wfInfo.samplerate);\n'
new_lame = (
    '  (void)lame_set_in_samplerate(gf, gs_wfInfo.samplerate);\n'
    '  if (gs_wfInfo.channels == 1) {\n'
    '    (void)lame_set_mode(gf, MONO);\n'
    '  }\n'
    '  (void)lame_set_bWriteVbrTag(gf, 0);\n'
)
assert old_lame in src, "missing lame_set_in_samplerate"
src = src.replace(old_lame, new_lame, 1)

# 5. 短句末尾静音补足至至少 1.25 秒，保证超短提示音也能越过 ctmediasrv 的 1s cache_start_play_us 起播门槛
old_pad = '''  /* Add some blank to the end of mp3 file.
   * This can avoid some wave missing
   */
  memset(Buffer, 0, sizeof(Buffer));
  /* 500 is a experience number, try a better one */
  imp3 = lame_encode_buffer_int(gf, Buffer[0], Buffer[1], BUFFER_SIZE,
                                mp3buffer, sizeof(mp3buffer));
  fwrite(mp3buffer, 1, imp3, outf);'''

new_pad = '''  /* Add trailing silence to avoid tail clipping and ensure total duration >= 1.25s
   * for players with a 1s start-play cache threshold (e.g. ctmediasrv).
   */
  memset(Buffer, 0, sizeof(Buffer));
  sf_count_t min_frames = (sf_count_t)((long long)gs_wfInfo.samplerate * 5 / 4);
  sf_count_t pad_samples = BUFFER_SIZE;
  if (gs_wfInfo.frames + pad_samples < min_frames) {
    pad_samples = min_frames - gs_wfInfo.frames;
  }
  while (pad_samples > 0) {
    int chunk = pad_samples > BUFFER_SIZE ? BUFFER_SIZE : (int)pad_samples;
    imp3 = lame_encode_buffer_int(gf, Buffer[0], Buffer[1], chunk,
                                  mp3buffer, sizeof(mp3buffer));
    if (imp3 > 0) {
      fwrite(mp3buffer, 1, imp3, outf);
    }
    pad_samples -= chunk;
  }'''

assert old_pad in src, "missing trailing silence block"
src = src.replace(old_pad, new_pad, 1)

# 6. 取消原有注释（双重保险）
src = src.replace('  // remove(tmp_wav.c_str());\n', '  remove(tmp_wav.c_str());\n', 1)

p.write_text(src, encoding="utf-8")
print("Patched audio.cpp for clean MP3 output successfully.")
PYEOF

TARGET_TRIPLE="$("$TARGET_CC" -dumpmachine)"
BUILD_TRIPLE="$(/usr/bin/gcc -dumpmachine)"

(
  cd "$ULTRA_SRC"
  make distclean >/dev/null 2>&1 || true
  rm -f src/*.o libekho.a ekho test_ekho config.cache

  unset PKG_CONFIG_PATH
  export PKG_CONFIG_SYSROOT_DIR="$STAGE"
  export PKG_CONFIG_LIBDIR="$STAGE$PREFIX/lib/pkgconfig"

  CC="$TARGET_CC" \
  CXX="$TARGET_CXX" \
  AR="$TARGET_AR" \
  RANLIB="$TARGET_RANLIB" \
  CPPFLAGS="-I$STAGE$PREFIX/include -I$SRC/utfcpp/source -I$SDK_SYSROOT/usr/include/comtom" \
  CFLAGS="-Os -ffunction-sections -fdata-sections --sysroot=$SDK_SYSROOT" \
  CXXFLAGS="-Os -ffunction-sections -fdata-sections --sysroot=$SDK_SYSROOT" \
  LDFLAGS="--sysroot=$SDK_SYSROOT -L$STAGE$PREFIX/lib -Wl,-rpath-link,$STAGE$PREFIX/lib -Wl,-z,origin -Wl,-rpath,'\$\$ORIGIN/../lib:/app/comtom/lib' -Wl,--gc-sections" \
  ./configure \
    --build="$BUILD_TRIPLE" \
    --host="$TARGET_TRIPLE" \
    --prefix="$PREFIX" \
    --without-pulseaudio \
    --without-soxr \
    --with-mp3lame

  grep -n 'HAVE_PULSEAUDIO\|ENABLE_FLITE\|ENABLE_FESTIVAL\|HAVE_MP3LAME' config.h
  grep -q '#define HAVE_MP3LAME 1' config.h
  make -j"$(nproc)" ekho
  "$TC/bin/arm-linux-gnueabihf-readelf" -d ekho | grep -E 'NEEDED|RPATH|RUNPATH'
)

# ------------------------------------------------------------------------------
# 2. 编译 pe20_amp（若尚未生成）并剥离 bin
# ------------------------------------------------------------------------------
echo "[2/5] Preparing stripped binaries..."
if [ ! -x "$WORK/pe20_amp" ] && [ -f "$WORK/pe20_amp.c" ]; then
  "$TARGET_CC" --sysroot="$SDK_SYSROOT" -Os -o "$WORK/pe20_amp" "$WORK/pe20_amp.c"
fi

BOARD="$WORK/board-ultra-root"
rm -rf "$BOARD"
mkdir -p "$BOARD/ekho/bin" "$BOARD/ekho/lib" \
  "$BOARD/ekho/share/ekho-data/alphabet" \
  "$BOARD/ekho/share/espeak-ng-data/lang/gmw"

install -m755 "$ULTRA_SRC/ekho" "$BOARD/ekho/bin/ekho"
install -m755 "$WORK/pe20_amp" "$BOARD/ekho/bin/pe20_amp"
"$TARGET_STRIP" --strip-all --remove-section=.comment --remove-section=.note \
  "$BOARD/ekho/bin/ekho" "$BOARD/ekho/bin/pe20_amp"

# ------------------------------------------------------------------------------
# 3. 拷贝并剥离三大共享库（保留 6 个符号链接，仅对实体 .so 使用 --strip-unneeded）
# ------------------------------------------------------------------------------
echo "[3/5] Copying and stripping shared libraries..."
cp -a "$STAGE$PREFIX/lib"/lib*.so* "$BOARD/ekho/lib/"
"$TARGET_STRIP" --strip-unneeded --remove-section=.comment --remove-section=.note \
  "$BOARD/ekho/lib/libespeak-ng.so.1.52.0" \
  "$BOARD/ekho/lib/libsndfile.so.1.0.37" \
  "$BOARD/ekho/lib/libsonic.so.0.2.0"

# ------------------------------------------------------------------------------
# 4. 拷贝最小普通话与英语数据，并将 alphabet/[a-z].wav 转为 GSM 6.10 WAV（353KB -> ~36KB）
# ------------------------------------------------------------------------------
echo "[4/5] Copying minimal Mandarin/English data & GSM-compressing alphabet/*.wav..."
DATA="$STAGE$PREFIX/share/ekho-data"
install -m644 "$DATA/pinyin.voice" "$DATA/pinyin.index" "$DATA/zh.dict" \
  "$BOARD/ekho/share/ekho-data/"

EDATA="$STAGE$PREFIX/share/espeak-ng-data"
install -m644 \
  "$EDATA/phondata" "$EDATA/phontab" "$EDATA/phonindex" \
  "$EDATA/intonations" "$EDATA/en_dict" \
  "$BOARD/ekho/share/espeak-ng-data/"
install -m644 "$EDATA/lang/gmw/en" "$EDATA/lang/gmw/en-US" \
  "$BOARD/ekho/share/espeak-ng-data/lang/gmw/"

# 用本机编译的静态 libsndfile 将 26 个单字母 PCM16 WAV 转为与 pinyin.voice 相同的 WAV/GSM610
convert_alphabet_gsm() {
  local host_sf="$BUILD/sndfile-host"
  local tool="$host_sf/wav2gsm"
  if [ ! -x "$tool" ]; then
    unset CC CXX CFLAGS CXXFLAGS LDFLAGS
    cmake -S "$SRC/libsndfile" -B "$host_sf" \
      -DCMAKE_C_COMPILER=/usr/bin/gcc \
      -DCMAKE_BUILD_TYPE=Release \
      -DBUILD_SHARED_LIBS=OFF \
      -DBUILD_PROGRAMS=OFF \
      -DBUILD_EXAMPLES=OFF \
      -DBUILD_TESTING=OFF \
      -DENABLE_EXTERNAL_LIBS=OFF \
      -DENABLE_MPEG=OFF \
      -DENABLE_CPACK=OFF >/dev/null
    cmake --build "$host_sf" --target sndfile --parallel "$(nproc)" >/dev/null

    cat > "$host_sf/wav2gsm.c" <<'CEOF'
#include <sndfile.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  SF_INFO in_info;
  memset(&in_info, 0, sizeof(in_info));
  SNDFILE *in = sf_open(argv[1], SFM_READ, &in_info);
  if (!in || in_info.frames <= 0 || in_info.channels != 1) {
    fprintf(stderr, "open input failed: %s\n", argv[1]);
    return 1;
  }
  short *buf = (short *)malloc((size_t)in_info.frames * sizeof(short));
  if (!buf) return 1;
  sf_count_t n = sf_readf_short(in, buf, in_info.frames);
  sf_close(in);
  if (n <= 0) { free(buf); return 1; }

  SF_INFO out_info;
  memset(&out_info, 0, sizeof(out_info));
  out_info.samplerate = in_info.samplerate;
  out_info.channels = 1;
  out_info.format = SF_FORMAT_WAV | SF_FORMAT_GSM610;
  SNDFILE *out = sf_open(argv[2], SFM_WRITE, &out_info);
  if (!out) {
    fprintf(stderr, "open output failed: %s (%s)\n", argv[2], sf_strerror(NULL));
    free(buf);
    return 1;
  }
  sf_writef_short(out, buf, n);
  sf_close(out);
  free(buf);

  /* 回读校验 */
  SF_INFO chk;
  memset(&chk, 0, sizeof(chk));
  SNDFILE *v = sf_open(argv[2], SFM_READ, &chk);
  if (!v || chk.frames <= 0 || chk.samplerate != in_info.samplerate ||
      (chk.format & SF_FORMAT_SUBMASK) != SF_FORMAT_GSM610) {
    if (v) sf_close(v);
    fprintf(stderr, "verify failed: %s\n", argv[2]);
    return 1;
  }
  sf_close(v);
  return 0;
}
CEOF
    /usr/bin/gcc -O2 -I"$SRC/libsndfile/include" "$host_sf/wav2gsm.c" \
      "$host_sf/libsndfile.a" -lm -o "$tool"
  fi

  for f in "$DATA"/alphabet/[a-z].wav; do
    local bn
    bn="$(basename "$f")"
    "$tool" "$f" "$BOARD/ekho/share/ekho-data/alphabet/$bn"
  done
}

if convert_alphabet_gsm; then
  echo "  -> alphabet/[a-z].wav compressed to WAV/GSM610 successfully."
else
  echo "  -> WARNING: GSM conversion failed, falling back to original PCM16 alphabet WAVs."
  install -m644 "$DATA"/alphabet/[a-z].wav "$BOARD/ekho/share/ekho-data/alphabet/"
fi

# ------------------------------------------------------------------------------
# 5. 最高压缩率打包并验收
# ------------------------------------------------------------------------------
echo "[5/5] Packing ekho-board-zh-en-ultra.tar.gz..."
OUT_TAR="$WORK/ekho-board-zh-en-ultra.tar.gz"
GZIP=-9 tar -C "$BOARD" -czf "$OUT_TAR" ekho

echo ""
echo "================= ULTRA-MIN PACKAGE SUMMARY ================="
file "$BOARD/ekho/bin/ekho" "$BOARD/ekho/bin/pe20_amp"
du -sh "$BOARD/ekho" "$BOARD/ekho/bin" "$BOARD/ekho/lib" \
  "$BOARD/ekho/share/ekho-data" "$BOARD/ekho/share/espeak-ng-data"
ls -lh "$BOARD/ekho/bin/"* "$BOARD/ekho/lib/"lib*.so*
ls -lh "$OUT_TAR"
echo "============================================================="
