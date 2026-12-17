# 在 MI30 上编译 Ekho，并让它说出中文和英文

这篇只讲一件已经跑通的事：在开发机上交叉编译 Ekho 9.0，打一个小包，装到 MI30 的 `/app/ekho`，让喇叭说出普通话和英语。

请从头往下做。每一步都是：先看这段在做什么，再贴命令，最后看“成功时会看到”。成功了再做下一步。第 1 步到第 10 步都在开发机的**同一个终端**里，不要关掉，关掉之后前面设置的路径会丢。

## 开始之前

你手里有两台机器。

- 开发机是普通 x86 电脑，负责编译。板子是 ARM，所以这里用的是 MI30 自带的交叉编译器，不是电脑上的 `gcc`。
- 板子是 MI30（全志 V3s）。程序装在应用分区 `/app`，因为系统分区和 `/tmp` 空间不够。

最后要拿到的文件是 `ekho-board-zh-en.tar.gz`，大约 4MB。解开装到板子上大约 8MB。包里只有普通话和英语。

这次用到的版本是固定的：

| 名字 | 版本 | 它负责什么 |
|---|---|---|
| Ekho | 9.0 | 把普通话一个字一个字拼成语音，遇到英文再交给 eSpeak |
| eSpeak NG | 1.52.0 | 说英语 |
| Sonic | release-0.2.0 | 调整语速和音高。Ekho 9.0 必须有它 |
| libsndfile | 1.2.2 | 读音库、写 WAV 文件 |
| utf8cpp | v3.2.5 | 处理 UTF-8 汉字，只有头文件 |

开发机上要先有这些软件：`build-essential`、`cmake`、`pkg-config`、`curl`、`xz-utils`、`patch`。

工具链就用这一套，它和板子固件是配套的：

```text
/usr/local/comtom_toolchain/mi30x/mi30_toolchain
```

## 1. 进入目录，指定编译器

先告诉终端：源码放哪、编译结果放哪、用哪一个 ARM 编译器。

```bash
cd /path/to/ekho-mi30x
PKG_DIR="$PWD/tutorial"
WORK="$PWD"
SRC="$WORK/src"
BUILD="$WORK/build"
STAGE="$WORK/stage"
PREFIX=/opt/ekho
mkdir -p "$SRC" "$BUILD" "$STAGE"

TC=/usr/local/comtom_toolchain/mi30x/mi30_toolchain
TARGET_CC=$TC/bin/arm-linux-gnueabihf-gcc
TARGET_CXX=$TC/bin/arm-linux-gnueabihf-g++
TARGET_AR=$TC/bin/arm-linux-gnueabihf-ar
TARGET_RANLIB=$TC/bin/arm-linux-gnueabihf-ranlib
SDK_SYSROOT=$TC/arm-linux-gnueabihf/libc

"$TARGET_CC" -dumpmachine
"$TARGET_CC" -print-sysroot
```

把第一行的 `/path/to/ekho-mi30x` 换成你电脑上的实际目录。`PREFIX=/opt/ekho` 是程序将来在板子上的逻辑路径，这一步并不会写进电脑的 `/opt`。

成功时会看到：

```text
arm-linux-gnueabihf
/usr/local/comtom_toolchain/mi30x/mi30_toolchain/arm-linux-gnueabihf/libc
```

接着写一个 CMake 用的工具链文件。后面编译 libsndfile 和 eSpeak 都读它。

```bash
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
set(CMAKE_C_FLAGS_INIT "-Os")
set(CMAKE_CXX_FLAGS_INIT "-Os")
EOF
```

这条命令没有输出。目录里多出一个 `v3s-toolchain.cmake` 就对了。

## 2. 下载五份源码

五份东西各干一件事，缺一不可。这台开发机直接打开 `github.com` 会超时，所以用发布包地址下载。

```bash
curl -fL --retry 5 --retry-delay 2 --connect-timeout 15 --max-time 600 \
  -o "$SRC/sonic.tar.gz" \
  'https://codeload.github.com/waywardgeek/sonic/tar.gz/refs/tags/release-0.2.0'
curl -fL --retry 5 --retry-delay 2 --connect-timeout 15 --max-time 600 \
  -o "$SRC/libsndfile.tar.gz" \
  'https://codeload.github.com/libsndfile/libsndfile/tar.gz/refs/tags/1.2.2'
curl -fL --retry 5 --retry-delay 2 --connect-timeout 15 --max-time 600 \
  -o "$SRC/espeak-ng.tar.gz" \
  'https://codeload.github.com/espeak-ng/espeak-ng/tar.gz/refs/tags/1.52.0'

rm -rf "$SRC/sonic" "$SRC/libsndfile" "$SRC/espeak-ng"
tar -xzf "$SRC/sonic.tar.gz" -C "$SRC"
tar -xzf "$SRC/libsndfile.tar.gz" -C "$SRC"
tar -xzf "$SRC/espeak-ng.tar.gz" -C "$SRC"
mv "$SRC/sonic-release-0.2.0" "$SRC/sonic"
mv "$SRC/libsndfile-1.2.2" "$SRC/libsndfile"
mv "$SRC/espeak-ng-1.52.0" "$SRC/espeak-ng"

test -f "$SRC/sonic/sonic.h" && echo sonic_ok
test -f "$SRC/libsndfile/CMakeLists.txt" && echo sndfile_ok
test -f "$SRC/espeak-ng/CMakeLists.txt" && echo espeak_ok
```

成功时连续打印三行：`sonic_ok`、`sndfile_ok`、`espeak_ok`。

Ekho 本体和 UTF-8 头文件放到第 7 步再下载。那里要先对压缩包做校验，确认下到的是源码而不是网页。

## 3. 在电脑上生成英语词典

eSpeak 的英语词典不是现成文件，要先运行一个小工具把它生成出来。这个工具必须在开发机上跑，所以这里故意用电脑自己的 `/usr/bin/gcc`，不用第 1 步的 ARM 编译器。

如果这个终端里曾经导出过 `CC`、`CXX`、`CFLAGS`，先执行 `unset CC CXX CFLAGS CXXFLAGS LDFLAGS`，避免生成词典时用错编译器。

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
test -f "$BUILD/espeak-host/espeak-ng-data/phondata" && echo phondata_ok
test -f "$BUILD/espeak-host/espeak-ng-data/en_dict" && echo en_dict_ok
```

最后那行 `FETCHCONTENT` 的意思是：编译 eSpeak 时如果要 Sonic 的源码，就用第 2 步已经下载的那份，不要再上网抓。

成功时打印 `phondata_ok` 和 `en_dict_ok`。`phondata` 是发音数据，`en_dict` 是英语词典。后面的 ARM 版 eSpeak 直接借用这两份文件。

## 4. 编译 Sonic

Sonic 是一个很小的库，Ekho 用它改变语速和音高。这里编出给板子用的 ARM 共享库。

```bash
make -C "$SRC/sonic" \
  CC="$TARGET_CC" AR="$TARGET_AR" \
  CFLAGS="-Os --sysroot=$SDK_SYSROOT -fPIC -pthread" \
  libsonic.so.0.2.0

mkdir -p "$STAGE$PREFIX/lib" "$STAGE$PREFIX/include"
cp -a "$SRC/sonic"/libsonic.so* "$STAGE$PREFIX/lib/"
install -m 644 "$SRC/sonic/sonic.h" "$STAGE$PREFIX/include/sonic.h"
file "$STAGE$PREFIX/lib/libsonic.so.0.2.0"
```

成功时 `file` 的输出里有这几个字：`ELF 32-bit LSB shared object, ARM`。

## 5. 编译 libsndfile

libsndfile 负责读音库、写 WAV。普通话音库里的音节是 GSM 压缩过的，这个库自带 GSM 解码，所以要留下。FLAC、Vorbis、MP3 用不到，编译时关掉，避免再去找别的库。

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
file "$STAGE$PREFIX/lib/libsndfile.so.1.0.37"
```

`DESTDIR="$STAGE"` 的意思是：安装到当前工程的 `stage` 目录里暂存，不写进电脑系统目录。

成功时 `file` 同样显示 `ELF 32-bit LSB shared object, ARM`。

## 6. 编译 eSpeak

eSpeak 是说英语的程序。库和命令行程序编成 ARM 版。词典不用再生成，把第 3 步已经生成的文件拷过来。

1.52.0 有一个小问题：编译命令行程序时找不到头文件 `ucd.h`。先补上一行头文件路径。

```bash
grep -q 'ucd-tools/src/include' "$SRC/espeak-ng/src/CMakeLists.txt" || \
sed -i '/add_executable(espeak-ng-bin espeak-ng.c)/a target_include_directories(espeak-ng-bin PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/ucd-tools/src/include)' \
  "$SRC/espeak-ng/src/CMakeLists.txt"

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

cmake --build "$BUILD/espeak-arm" --target espeak-ng-bin --parallel 4

cmake -E copy_directory \
  "$BUILD/espeak-host/espeak-ng-data" \
  "$BUILD/espeak-arm/espeak-ng-data"

DESTDIR="$STAGE" cmake --install "$BUILD/espeak-arm"
file "$STAGE$PREFIX/bin/espeak-ng" \
  "$STAGE$PREFIX/lib/libespeak-ng.so.1.52.0"
test -f "$STAGE$PREFIX/share/espeak-ng-data/phondata" && echo espeak_data_ok
```

这里只编译 `espeak-ng-bin` 这一个目标。词典已经在第 3 步做好了，不要在这一步再编 `data`，否则电脑会试着运行 ARM 程序，然后报 `Exec format error`。

成功时两个 `file` 都显示 32 位 ARM，并打印 `espeak_data_ok`。

## 7. 下载 Ekho，并打上两个补丁

先下载 Ekho 9.0，并核对压缩包。校验值不对就不要往下做，那通常是下载到了网页，而不是压缩包。

```bash
curl -fL --retry 5 --retry-delay 2 --connect-timeout 15 --max-time 600 \
  -o "$SRC/ekho-9.0.tar.xz" \
  'https://sourceforge.net/projects/e-guidedog/files/Ekho/9.0/ekho-9.0.tar.xz/download'

printf '%s  %s\n' \
  'fd8ef0c31c48142442a8d02c20cc5cf20ad4fc148ff7ea411ff82e865efa8c13' \
  "$SRC/ekho-9.0.tar.xz" | sha256sum -c -
tar -xJf "$SRC/ekho-9.0.tar.xz" -C "$SRC"
```

成功时校验那一行的末尾是 `OK`。

再下载 UTF-8 头文件，并确认普通话音库是完整的。

```bash
curl -fL --retry 5 --retry-delay 2 --connect-timeout 15 --max-time 120 \
  -o "$SRC/utfcpp.tar.gz" \
  'https://codeload.github.com/nemtrif/utfcpp/tar.gz/refs/tags/v3.2.5'
rm -rf "$SRC/utfcpp"
tar -xzf "$SRC/utfcpp.tar.gz" -C "$SRC"
mv "$SRC/utfcpp-3.2.5" "$SRC/utfcpp"

test -f "$SRC/utfcpp/source/utf8.h" && echo utf8_ok
stat -c '%n %s' \
  "$SRC/ekho-9.0/ekho-data/pinyin.voice" \
  "$SRC/ekho-9.0/ekho-data/pinyin.index" \
  "$SRC/ekho-9.0/ekho-data/zh.dict"
```

成功时打印 `utf8_ok`。三个音库文件的字节数是：

| 文件 | 字节数 | 它是什么 |
|---|---|---|
| `pinyin.voice` | 2426996 | 普通话的声音，大约 2.3MB |
| `pinyin.index` | 16285 | 每个音节在声音文件里的位置 |
| `zh.dict` | 703508 | 汉字读音词典 |

然后打两个补丁。它们只修 9.0 里的两个资源问题，不改变读音：

- 读一个音节时，声音文件的句柄用完要关掉，避免说久了把句柄用光。
- 释放一段声音缓存时，`new char[]` 对应的释放写成 `delete[]`。

```bash
patch --dry-run -d "$SRC/ekho-9.0" -p1 < "$PKG_DIR/patches/ekho9-fd-lifetime.patch"
patch --dry-run -d "$SRC/ekho-9.0" -p1 < "$PKG_DIR/patches/ekho9-pcm-array-delete.patch"
patch -d "$SRC/ekho-9.0" -p1 < "$PKG_DIR/patches/ekho9-fd-lifetime.patch"
patch -d "$SRC/ekho-9.0" -p1 < "$PKG_DIR/patches/ekho9-pcm-array-delete.patch"
```

前两次是预演，确认补丁对得上这份源码。后两次才真正改文件。四次都出现 `succeeded` 才算成功。第一次预演如果提示 `offset -2 lines`，可以继续，这是正常的。

## 8. 编译 Ekho

配置时只关闭三样用不到的东西：PulseAudio、soxr、mp3lame。命令里不要自己再加 Festival、Flite、speech-dispatcher 的开关。Ekho 9.0 里，这三项一旦出现 `--disable`，反而可能被打开。什么都不写，它们默认就是关的。

```bash
TARGET_TRIPLE="$("$TARGET_CC" -dumpmachine)"
BUILD_TRIPLE="$(/usr/bin/gcc -dumpmachine)"

cd "$SRC/ekho-9.0"
CC="$TARGET_CC" \
CXX="$TARGET_CXX" \
AR="$TARGET_AR" \
RANLIB="$TARGET_RANLIB" \
CPPFLAGS="-I$STAGE$PREFIX/include -I$SRC/utfcpp/source" \
CFLAGS="-O0 -g --sysroot=$SDK_SYSROOT" \
CXXFLAGS="-O0 -g --sysroot=$SDK_SYSROOT" \
LDFLAGS="--sysroot=$SDK_SYSROOT -L$STAGE$PREFIX/lib -Wl,-rpath-link,$STAGE$PREFIX/lib" \
./configure \
  --build="$BUILD_TRIPLE" \
  --host="$TARGET_TRIPLE" \
  --prefix="$PREFIX" \
  --without-pulseaudio \
  --without-soxr \
  --without-mp3lame

grep -n 'HAVE_PULSEAUDIO\|ENABLE_FLITE\|ENABLE_FESTIVAL' config.h
make -j2
make DESTDIR="$STAGE" install
file "$STAGE/opt/ekho/bin/ekho"
```

`--build` 是开发机自己的类型，`--host` 是板子的类型 `arm-linux-gnueabihf`。`-O0 -g` 是这次验证用的调试编译，体积后面打包时会用 `strip` 收掉。

成功时要同时满足两点：

- `grep` 打出的三行都带 `#undef`。
- `file` 显示 `ELF 32-bit LSB executable, ARM`，解释器是 `/lib/ld-linux-armhf.so.3`。

这一步装进 `stage` 的是完整目录，大约 40MB，里面有很多用不到的语言。板子装不下，所以下一步再裁小。

## 9. 编译两个小程序

还要两个程序：

- `tts_demo`：自己的程序怎样调用 Ekho。它固定说普通话，把一句话写成 WAV。输出文件如果已经存在，它会拒绝覆盖。
- `pe20_amp`：开关板上的功放。功放接在引脚 PE20，要通过 `/dev/sunxi_gpio` 控制。

```bash
cd "$WORK"
"$TARGET_CXX" --sysroot="$SDK_SYSROOT" -std=c++11 -O0 -g \
  -I"$SRC/ekho-9.0" \
  -I"$SRC/ekho-9.0/src" \
  -I"$STAGE$PREFIX/include" \
  -I"$SRC/utfcpp/source" \
  "$PKG_DIR/tts_demo.cpp" \
  "$SRC/ekho-9.0/libekho.a" \
  -L"$STAGE$PREFIX/lib" \
  -Wl,-rpath-link,"$STAGE$PREFIX/lib" \
  -lespeak-ng -lsonic -lsndfile -pthread -lm \
  -o "$BUILD/tts_demo"
file "$BUILD/tts_demo"

"$TARGET_CC" --sysroot="$SDK_SYSROOT" -O2 \
  -o "$WORK/pe20_amp" "$WORK/pe20_amp.c"
file "$WORK/pe20_amp"
```

`libekho.a` 是 Ekho 的静态库。`make install` 不会安装它，所以示例直接链接编译目录里的那一份。

成功时两个 `file` 都显示 `ELF 32-bit LSB executable, ARM`。

## 10. 打一个只含普通话和英语的小包

完整目录大约 40MB。这块板的 `/app` 只剩大约 30MB，所以只带走会用到的文件：

- 程序：`ekho`、`espeak-ng`、`tts_demo`、`pe20_amp`，并去掉调试符号。
- 库：`libespeak-ng`、`libsndfile`、`libsonic`，符号链接要一起带走。
- 普通话：`pinyin.voice`、`pinyin.index`、`zh.dict`，以及 a 到 z 的字母声音。
- 英语：eSpeak 的发音数据，词典只留 `en_dict`。

粤语和其他语言的音库体积大，这次不放进去。

```bash
BOARD="$WORK/board-root"
rm -rf "$BOARD"
mkdir -p "$BOARD/ekho/bin" "$BOARD/ekho/lib" \
  "$BOARD/ekho/share/ekho-data/alphabet" \
  "$BOARD/ekho/share/ekho-data/pinyin"

install -m755 "$STAGE$PREFIX/bin/ekho" "$BOARD/ekho/bin/ekho"
install -m755 "$STAGE$PREFIX/bin/espeak-ng" "$BOARD/ekho/bin/espeak-ng"
install -m755 "$BUILD/tts_demo" "$BOARD/ekho/bin/tts_demo"
install -m755 "$WORK/pe20_amp" "$BOARD/ekho/bin/pe20_amp"
"$TC/bin/arm-linux-gnueabihf-strip" --strip-unneeded "$BOARD/ekho/bin/"*

cp -a "$STAGE$PREFIX/lib"/lib*.so* "$BOARD/ekho/lib/"

DATA="$STAGE$PREFIX/share/ekho-data"
install -m644 "$DATA/pinyin.voice" "$DATA/pinyin.index" "$DATA/zh.dict" \
  "$BOARD/ekho/share/ekho-data/"
install -m644 "$DATA/pinyin/COPYING-mandarin-yali" \
  "$BOARD/ekho/share/ekho-data/pinyin/"
install -m644 "$DATA"/alphabet/[a-z].wav \
  "$BOARD/ekho/share/ekho-data/alphabet/"

cp -a "$STAGE$PREFIX/share/espeak-ng-data" "$BOARD/ekho/share/"
find "$BOARD/ekho/share/espeak-ng-data" -name '*_dict' ! -name 'en_dict' -delete

du -sh "$BOARD/ekho"
tar -C "$BOARD" -czf "$WORK/ekho-board-zh-en.tar.gz" ekho
ls -lh "$WORK/ekho-board-zh-en.tar.gz"
file "$BOARD/ekho/bin/ekho"
```

成功时：

- `du` 大约是 `8.xM`。
- `ls` 显示压缩包大约 `4.0M`。
- `file` 显示 32 位 ARM 可执行文件。

把 `ekho-board-zh-en.tar.gz` 拷到 U 盘根目录。开发机上的编译到这里结束。

## 11. 把包装进板子

下面的命令在板子的 shell 里执行。U 盘插上后一般挂在 `/mnt/nandcard`。文件要解到 `/app`，不要解到 U 盘自己、系统分区 `/`，也不要解到 `/tmp`。`/tmp` 是内存盘，空间很小。

```sh
df -h /app
ls -lh /mnt/nandcard/ekho-board-zh-en.tar.gz
rm -rf /app/ekho
tar -xzf /mnt/nandcard/ekho-board-zh-en.tar.gz -C /app
ls /app/ekho/bin
du -sh /app/ekho
```

成功时 `/app` 的剩余空间大于 10MB，`bin` 里有 `ekho`、`espeak-ng`、`tts_demo`、`pe20_amp` 四个文件，`du` 大约 8MB。看到这些之后，U 盘可以拔掉。

## 12. 先生成三句 WAV

这一步只写文件，喇叭还不会响。每开一个新的板子 shell，都要先设置这四个变量：

- `PATH`：让系统找得到 `ekho` 这个命令。
- `LD_LIBRARY_PATH`：让 `ekho` 找得到旁边的三个动态库。
- `EKHO_DATA_PATH`：普通话音库目录，要指到 `ekho-data` 这一层。
- `ESPEAK_DATA_PATH`：指到 `share`。eSpeak 会自己再进下一级的 `espeak-ng-data`。

```sh
export PATH=/app/ekho/bin:$PATH
export LD_LIBRARY_PATH=/app/ekho/lib
export EKHO_DATA_PATH=/app/ekho/share/ekho-data
export ESPEAK_DATA_PATH=/app/ekho/share

ekho -h
ekho -v Mandarin -t wav -o /app/zh.wav "设备已经启动，请连接网络。"
ekho -v English -t wav -o /app/en.wav \
  "The device is ready. Please connect to the network."
ekho -v Mandarin -t wav -o /app/mix.wav \
  "WiFi 连接成功。The device is ready."
ls -lh /app/zh.wav /app/en.wav /app/mix.wav
```

成功时：

- `ekho -h` 里面有 `Version: 9.0`。
- 三份 WAV 都有大小，一般是几十 KB，不会是 0。

三句话分别是普通话、英语、中文里夹英文。英文那一句不读中文音库，由 eSpeak 合成。

## 13. 打开功放，听这三句

板子的播放设备是 0 号声卡。耳机输出默认是静音的，功放默认也是关的。先开通路，再打开 PE20 功放，然后播放。听完把功放关掉。

```sh
amixer sset 'Headphone' 100% unmute
amixer sset 'DAC' on
amixer sset 'Headphone Source' Mixer

pe20_amp 1
aplay -D plughw:0,0 /app/zh.wav
aplay -D plughw:0,0 /app/en.wav
aplay -D plughw:0,0 /app/mix.wav
pe20_amp 0
```

成功时：

- `pe20_amp 1` 打印 `PE20 level 1`。
- 播放普通话那句时，`aplay` 显示 `Signed 16 bit Little Endian, Rate 22050 Hz, Mono`。
- 喇叭依次说出中文、英文、中英混合的三句话。

普通话是把录好的音节拼起来的，采样率 22050 Hz。字和字之间能听出接缝，语调比较平，这是这套音库本身的效果。

## 14. 再试语速和自己的示例程序

还是先保持第 12 步的四个 `export`。想听的话，同样先 `pe20_amp 1`，再用 `aplay -D plughw:0,0` 播放生成的文件。

```sh
ekho -v Mandarin -s 30 -p 10 -t wav \
  -o /app/fast.wav "当前温度二十五点六度。"
ekho -v Mandarin -s -20 -t wav \
  -o /app/slow.wav "当前温度二十五点六度。"

printf '%s\n' '设备已经启动，请连接网络。' > /app/say.txt
ekho -v Mandarin -f /app/say.txt -t wav -o /app/from-file.wav

tts_demo "设备已启动。The device is ready." /app/ekho-api-test.wav
```

`-s` 是语速，`-p` 是音高，单位都是百分比。`tts_demo` 成功时会打印一行，里面有 `22050 Hz` 和大于 0 的帧数。它不允许覆盖旧文件。要再跑一次，先删掉 `/app/ekho-api-test.wav`。

这次编译没有带 MP3。输出格式用 `wav`。

## 全部通过时，你应该看到这些

开发机：

- 编译器报 `arm-linux-gnueabihf`。
- Sonic、libsndfile、eSpeak、Ekho 用 `file` 看都是 32 位 ARM。
- Ekho 的 `config.h` 里三项都是 `#undef`。
- `pinyin.voice` 是 2426996 字节。
- 压缩包大约 4MB。

板子：

- `/app/ekho` 大约 8MB，里面有四个程序。
- `ekho -h` 显示 9.0。
- 中文、英文、中英混合都能生成 WAV，也能从喇叭听到。
- `tts_demo` 打印 22050 Hz。

## 卡住时对照这里

| 你看到的情况 | 怎么处理 |
|---|---|
| 下载 Ekho 后校验不是 `OK` | 删掉 `src/ekho-9.0.tar.xz` 再下一次。下到的可能是网页 |
| 生成英语词典时报 `Exec format error` | 第 3 步用成了 ARM 编译器。取消 `CC`、`CXX` 后重做第 3 步 |
| 编译 eSpeak 命令行时报找不到 `ucd.h` | 把第 6 步开头补头文件的那两行再执行一次 |
| 编译 Ekho 时提示找不到 sonic、sndfile 或 espeak | 看 `src/ekho-9.0/config.log` 最后一次链接错误。确认第 4、5、6 步的 `file` 都是 ARM |
| 板上运行 `ekho` 提示 `not found` | 程序的解释器是 `/lib/ld-linux-armhf.so.3`。看板上有没有这个文件 |
| 提示缺少某个 `.so` | 确认四个 `export` 是在当前这个 shell 里执行的，并且 `/app/ekho/lib` 里有对应的库 |
| 中文合成失败 | `EKHO_DATA_PATH` 要指向 `/app/ekho/share/ekho-data`，里面要有 `pinyin.voice`、`pinyin.index`、`zh.dict` |
| 英文合成失败 | `ESPEAK_DATA_PATH` 要指向 `/app/ekho/share`。可单独试 `espeak-ng -v en-us -w /app/en-check.wav "Hello"` |
| WAV 有了，喇叭没声音 | 先把 WAV 拷回电脑播放。电脑能听到，就再检查第 13 步的三行 `amixer` 和 `pe20_amp 1` |

## 把说明转给别人时带上什么

对方要自己编译，把这些一起给出去：

```text
docs/README.md
tutorial/patches/
tutorial/tts_demo.cpp
tutorial/licenses/Ekho-COPYING
pe20_amp.c
```

对方只在板子上跑，给 `ekho-board-zh-en.tar.gz` 就够了，从第 11 步开始做。`src`、`build`、`stage` 是编译中间产物，不用带。
