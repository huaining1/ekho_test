# Ekho 9.0 依赖交叉编译模板（源码核对版，尚未实际交叉编译）

已经在 MI30 上跑通的命令写在 [../docs/README.md](../docs/README.md)。本文保留当时的源码核对记录。

已逐项核对以下源码；此处选用**共享依赖库**，统一安装前缀 `/opt/ekho`，通过 `DESTDIR` 暂存到宿主机目录。不会直接安装到宿主机的 `/opt/ekho`。

| 依赖 | 固定版本 | 源码提交 |
|---|---|---|
| eSpeak NG | `1.52.0` | `4870adfa25b1a32b4361592f1be8a40337c58d6c` |
| libsndfile | `1.2.2` | `72f6af15e8f85157bd622ed45b979025828b7001` |
| Sonic | `release-0.2.0` | `60eeb064f62a106069d2ce148fabd724f9df9780` |

Ekho **9.0 必须使用 Sonic**：`configure.ac` 明确检查 `-lsonic`，`Makefile.am` 也直接链接它。不要把 master 11.0 的可选依赖规则套用到 9.0。libsndfile 关闭外部编码库后仍保留内置 WAV / GSM 6.10 解码；这里没有裁剪内置 GSM 源码。

## 1. 约定变量和交叉工具链

以下假定 Ubuntu/Debian 构建主机已具备 gcc/g++、make、cmake、pkg-config、git。必须先把 `TARGET_CC`、`TARGET_CXX`、`TARGET_AR`、`SDK_SYSROOT` 替换为**目标设备 SDK** 的实际路径。

```bash
WORK="$PWD/ekho-v3s-build"
SRC="$WORK/src"
BUILD="$WORK/build"
STAGE="$WORK/stage"
PREFIX=/opt/ekho

mkdir -p "$SRC" "$BUILD" "$STAGE"

# 示例占位符：必须替换为你的 SDK 路径，不要直接执行占位路径。
TARGET_CC=/absolute/path/to/sdk/bin/arm-your-sdk-gcc
TARGET_CXX=/absolute/path/to/sdk/bin/arm-your-sdk-g++
TARGET_AR=/absolute/path/to/sdk/bin/arm-your-sdk-ar
SDK_SYSROOT=/absolute/path/to/sdk/sysroot

# 本教程各组件统一沿用 SDK 默认 CPU/FPU/浮点 ABI。
# 此变量仅调整优化级别，不加入 -mcpu/-mfpu/-mfloat-abi 等参数。
TARGET_CFLAGS="-Os"

cat > "$WORK/v3s-toolchain.cmake" <<EOF
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR arm)
set(CMAKE_C_COMPILER "$TARGET_CC")
set(CMAKE_CXX_COMPILER "$TARGET_CXX")
set(CMAKE_AR "$TARGET_AR")
set(CMAKE_SYSROOT "$SDK_SYSROOT")
set(CMAKE_FIND_ROOT_PATH "$STAGE" "$SDK_SYSROOT")
set(CMAKE_PREFIX_PATH "/opt/ekho;/usr")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(CMAKE_C_FLAGS_INIT "$TARGET_CFLAGS")
set(CMAKE_CXX_FLAGS_INIT "$TARGET_CFLAGS")
EOF

git clone --depth 1 --branch release-0.2.0 \
  https://github.com/waywardgeek/sonic.git "$SRC/sonic"
git clone --depth 1 --branch 1.2.2 \
  https://github.com/libsndfile/libsndfile.git "$SRC/libsndfile"
git clone --depth 1 --branch 1.52.0 \
  https://github.com/espeak-ng/espeak-ng.git "$SRC/espeak-ng"
```

不要把宿主机 `/usr/include`、`/usr/lib/x86_64-linux-gnu` 加入目标的 include / library 搜索路径。`CMAKE_SYSROOT` 指向完整 SDK sysroot；`STAGE` 只是新增应用库的暂存根目录，不能拿它代替完整 SDK sysroot。

## 2. 在宿主机生成同版本的 eSpeak 数据

eSpeak NG 合成所需的音素、字典数据需要执行构建出的程序来生成。因此先构建**宿主机版本**的数据生成工具。

```bash
cmake -S "$SRC/espeak-ng" -B "$BUILD/espeak-host" \
  -DCMAKE_C_COMPILER=/usr/bin/gcc \
  -DCMAKE_CXX_COMPILER=/usr/bin/g++ \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DBUILD_TESTING=OFF \
  -DUSE_LIBPCAUDIO=OFF \
  -DUSE_LIBSONIC=OFF \
  -DUSE_MBROLA=OFF \
  -DUSE_ASYNC=OFF \
  -DUSE_SPEECHPLAYER=OFF \
  -DESPEAK_COMPAT=OFF \
  -DESPEAK_BUILD_MANPAGES=OFF \
  "-DFETCHCONTENT_SOURCE_DIR_SONIC-GIT=$SRC/sonic"

cmake --build "$BUILD/espeak-host" --target data --parallel 1
```

这里有两个特定于 **1.52.0** 的细节：

- 此版本没有 `ESPEAK_NATIVE_BUILD_DIR` 选项；那是后续 master 中的接口，不能直接使用。
- `cmake/deps.cmake` 即使在 `USE_LIBSONIC=OFF` 时，也可能尝试抓取 Sonic 源码。`FETCHCONTENT_SOURCE_DIR_SONIC-GIT` 明确让它使用已经下载的本地源码，避免构建中隐藏的网络请求。

如果当前 shell 已导出用于 ARM 的 `CC/CXX/CFLAGS/CXXFLAGS/LDFLAGS`，请在干净 shell 完成本节，或先取消这些导出；上述 `TARGET_*` 任务变量本身不会污染宿主机编译器环境。

## 3. 构建目标 Sonic 共享库

```bash
make -C "$SRC/sonic" \
  CC="$TARGET_CC" AR="$TARGET_AR" \
  CFLAGS="$TARGET_CFLAGS --sysroot=$SDK_SYSROOT -fPIC -pthread" \
  libsonic.so.0.2.0

mkdir -p "$STAGE$PREFIX/lib" "$STAGE$PREFIX/include"
cp -a "$SRC/sonic"/libsonic.so* "$STAGE$PREFIX/lib/"
install -m 644 "$SRC/sonic/sonic.h" "$STAGE$PREFIX/include/sonic.h"
```

选定共享库目标后手动暂存，避免 Sonic 老版 `make install` 顺带要求命令行程序及静态库。`cp -a` 保留 `.so` 的符号链接。

## 4. 隔离目标 pkg-config，并构建 libsndfile

```bash
unset PKG_CONFIG_PATH
export PKG_CONFIG_SYSROOT_DIR="$STAGE"
export PKG_CONFIG_LIBDIR="$STAGE$PREFIX/lib/pkgconfig"

cmake -S "$SRC/libsndfile" -B "$BUILD/sndfile-arm" \
  -DCMAKE_TOOLCHAIN_FILE="$WORK/v3s-toolchain.cmake" \
  -DCMAKE_BUILD_TYPE=MinSizeRel \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DBUILD_SHARED_LIBS=ON \
  -DBUILD_PROGRAMS=OFF \
  -DBUILD_EXAMPLES=OFF \
  -DBUILD_TESTING=OFF \
  -DENABLE_EXTERNAL_LIBS=OFF \
  -DENABLE_MPEG=OFF \
  -DENABLE_CPACK=OFF \
  -DINSTALL_PKGCONFIG_MODULE=ON

cmake --build "$BUILD/sndfile-arm" --parallel 4
DESTDIR="$STAGE" cmake --install "$BUILD/sndfile-arm"
```

这一 pkg-config 配置只读取本次应用暂存目录的 `.pc` 文件。C/C++ 标准库仍由编译器从 SDK sysroot 寻找。不要随意追加宿主机 `.pc` 目录，也不要把两个不同 sysroot 的 `.pc` 混在一起却只设置一个 `PKG_CONFIG_SYSROOT_DIR`。

`ENABLE_EXTERNAL_LIBS=OFF` 禁用的是额外的 FLAC/Vorbis/Opus 依赖；`ENABLE_MPEG=OFF` 禁用额外 MPEG 编码库。WAV GSM 6.10 所需的 libsndfile 内置 GSM 支持仍会编入。

## 5. 构建 ARM eSpeak 库和命令行程序，复用宿主机生成的数据

```bash
cmake -S "$SRC/espeak-ng" -B "$BUILD/espeak-arm" \
  -DCMAKE_TOOLCHAIN_FILE="$WORK/v3s-toolchain.cmake" \
  -DCMAKE_BUILD_TYPE=MinSizeRel \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DBUILD_SHARED_LIBS=ON \
  -DBUILD_TESTING=OFF \
  -DUSE_LIBPCAUDIO=OFF \
  -DUSE_LIBSONIC=ON \
  -DSONIC_LIB="$STAGE$PREFIX/lib/libsonic.so" \
  -DSONIC_INC="$STAGE$PREFIX/include" \
  -DUSE_MBROLA=OFF \
  -DUSE_ASYNC=OFF \
  -DUSE_SPEECHPLAYER=OFF \
  -DESPEAK_COMPAT=OFF \
  -DESPEAK_BUILD_MANPAGES=OFF

# 只构建程序及其链接依赖；不要在 x86 主机执行 ARM 的 data/all 构建目标。
cmake --build "$BUILD/espeak-arm" --target espeak-ng-bin --parallel 4

cmake -E copy_directory \
  "$BUILD/espeak-host/espeak-ng-data" \
  "$BUILD/espeak-arm/espeak-ng-data"

DESTDIR="$STAGE" cmake --install "$BUILD/espeak-arm"
```

原版 Ekho 9.0 的 `english.cpp` 使用 `espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, ...)`，因此此模板关闭 eSpeak 异步输出及 pcaudiolib，保留同步合成；音频由 Ekho 输出 WAV 后交给设备的 ALSA 播放。

这里刻意调用 `cmake --install`，不调用会重新触发所有构建目标的 `cmake --build ... --target install`。安装时字典文件已存在，因此不会尝试执行 ARM 二进制。

## 6. 供 Ekho 配置使用的目标参数

```bash
CPPFLAGS="-I$STAGE$PREFIX/include"
CFLAGS="$TARGET_CFLAGS --sysroot=$SDK_SYSROOT"
CXXFLAGS="$TARGET_CFLAGS --sysroot=$SDK_SYSROOT"
LDFLAGS="--sysroot=$SDK_SYSROOT -L$STAGE$PREFIX/lib -Wl,-rpath-link,$STAGE$PREFIX/lib -Wl,-rpath,$PREFIX/lib"
```

将这些值通过环境前缀传给 Ekho 的 `configure`，并设置 SDK 的 `CC/CXX/AR/RANLIB`。`--host` 使用该 SDK 的目标 triplet；不要把 `--target` 当作应用交叉编译的必要选项。

Ekho 9.0 可使用 `--without-pulseaudio --without-soxr --without-mp3lame`。要禁用 Flite/Festival/speech-dispatcher，应**不传对应开关**：该版本部分 `AC_ARG_ENABLE` 在收到 `--disable-...` 时仍会进入“给了选项”的启用分支。

## 7. 板端运行路径和 ABI

将 `STAGE/opt/ekho` 的运行时内容部署到设备 `/opt/ekho`。在设备上设置：

```bash
export LD_LIBRARY_PATH=/opt/ekho/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
export ESPEAK_DATA_PATH=/opt/ekho/share
```

eSpeak NG 1.52.0 的 `speech.c` 先尝试 `ESPEAK_DATA_PATH/espeak-ng-data`，再尝试变量本身。因此 `/opt/ekho/share` 和 `/opt/ekho/share/espeak-ng-data` 都能用于此固定版本；推荐前者，与完整安装树一致。

上述库必须全部由同一套目标 SDK 构建。若设备为 musl/uClibc，而宿主机 apt 安装的 `arm-linux-gnueabihf-gcc` 使用 glibc，即使都是 ARM32，也不能直接混用。浮点 hard/softfp ABI 也必须一致。不要默认追加 `-mfloat-abi=hard`，除非 SDK/现有固件已确认使用它。

检查 ELF 时使用宿主机 `file` 或交叉 `readelf -h/-A/-l/-d`，不要在宿主机对 ARM 二进制运行 `ldd`。复制应用库不能补救 libc/动态加载器不匹配；`libstdc++.so.6`、`libgcc_s.so.1` 等缺失时，应从同一 SDK 的运行库中补齐，而不是从宿主机复制。

## 已核对的上游文件

- https://github.com/espeak-ng/espeak-ng/blob/1.52.0/cmake/config.cmake
- https://github.com/espeak-ng/espeak-ng/blob/1.52.0/cmake/deps.cmake
- https://github.com/espeak-ng/espeak-ng/blob/1.52.0/cmake/data.cmake
- https://github.com/espeak-ng/espeak-ng/blob/1.52.0/src/CMakeLists.txt
- https://github.com/espeak-ng/espeak-ng/blob/1.52.0/src/libespeak-ng/CMakeLists.txt
- https://github.com/espeak-ng/espeak-ng/blob/1.52.0/src/libespeak-ng/speech.c
- https://github.com/libsndfile/libsndfile/blob/1.2.2/CMakeLists.txt
- https://github.com/waywardgeek/sonic/blob/release-0.2.0/Makefile

这些选项和目标名称已通过 git 固定版本源码核对。本环境未安装 cmake/pkg-config，也没有设备 SDK，因此没有声称完成宿主机编译、ARM 交叉链接或板上验证。
