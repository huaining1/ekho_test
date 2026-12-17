# V3s 上的 Ekho 9.0 离线中英文 TTS 移植教程

已经在 MI30 上跑通的步骤写在 [../docs/README.md](../docs/README.md)。本文是当初的移植提纲。

本教程面向全志 V3s 的 ARM32 Linux 设备。构建主机采用 Ubuntu/Debian；目标编译器和 sysroot 必须来自生成设备现有固件的 SDK。第一阶段使用 Ekho 生成 WAV，再用 ALSA 的 aplay 播放；同时提供直接调用 libekho.a 的 C++ 示例。

版本与配置已对照源码检查，两个补丁已通过原版 Ekho 9.0 的应用检查。这里没有设备 SDK，尚未完成真实交叉编译、链接及 V3s 实机音频测试；因此这是一份需要代入板卡参数的移植教程，不是预编译固件。涉及优化、峰值内存和实时性，均以板上测量为准。

## 1 阅读顺序和版本

按本文件第 2 节准备环境 → 执行 dependencies.md 第 1 至 5 节 → 回到本文件第 3 节继续。命令分为开发电脑和设备端；保持开发电脑上的变量在同一个终端中有效。

| 组件 | 固定版本 | 用途 |
|---|---|---|
| Ekho | 9.0 普通发行包 | 中文合成与英文调度 |
| eSpeak NG | 1.52.0 | 英文合成，必须部署匹配的数据文件 |
| Sonic | release-0.2.0 | Ekho 9.0 的强制依赖 |
| libsndfile | 1.2.2 | 读取语音片段、输出 WAV，保留内置 GSM 解码 |
| utf8cpp | v3.2.5 | UTF-8 头文件，兼容本教程的 C++11 构建 |

选用普通发行包，先验证基本语音。GitHub master 已与 9.0 的目录、依赖和后端配置存在区别，不要混用两者的构建参数。Baker 包属于另一套语音数据，等普通包跑通再评估。

## 2 开发电脑准备

安装构建工具；以下 apt 命令只用于开发电脑。

```bash
sudo apt update
sudo apt install build-essential cmake pkg-config git curl xz-utils \
  patch autoconf automake libtool

# 在解压后的本教程包根目录执行。
PKG_DIR="$(pwd)"
```

确认你的 SDK 提供 ARM32 C/C++ 编译器。下面是要在 dependencies.md 中替换的参数，不是真实路径：

```bash
TARGET_CC=/absolute/path/to/sdk/bin/arm-your-sdk-gcc
TARGET_CXX=/absolute/path/to/sdk/bin/arm-your-sdk-g++
TARGET_AR=/absolute/path/to/sdk/bin/arm-your-sdk-ar
SDK_SYSROOT=/absolute/path/to/sdk/sysroot
```

可用这些命令确认工具链目标和默认 sysroot：

```bash
"$TARGET_CC" -dumpmachine
"$TARGET_CC" -print-sysroot
"$TARGET_CXX" --version
```

需要使用与设备 rootfs 一致的 libc、动态加载器、C++ 运行库和浮点 ABI。即使都是 ARM32，glibc 与 musl/uClibc 的库也不能随意混合。不要因为开发电脑 apt 能安装 arm-linux-gnueabihf-gcc，就认为它一定匹配你的设备。V3s 不能使用 AArch64 二进制。

本教程所有组件统一沿用 SDK 默认的 CPU/FPU/浮点 ABI，只分别设置优化级别。不要仅在 dependencies.md 的 TARGET_CFLAGS 中追加 ABI 参数；如果你的 SDK 必须显式指定这类参数，应统一加入依赖、Ekho 和示例的编译及链接命令。

现在执行 **dependencies.md 的第 1 至 5 节**。完成后应该有：

```text
$STAGE/opt/ekho/include/sndfile.h
$STAGE/opt/ekho/include/sonic.h
$STAGE/opt/ekho/include/espeak-ng/
$STAGE/opt/ekho/lib/libsonic.so*
$STAGE/opt/ekho/lib/libsndfile.so*
$STAGE/opt/ekho/lib/libespeak-ng.so*
$STAGE/opt/ekho/share/espeak-ng-data/
```

这些是开发电脑上的暂存文件，不代表已经安装到板上。

## 3 下载 Ekho 和 UTF-8 头文件

仍在开发电脑的同一终端执行；SRC、BUILD、STAGE、PREFIX 来自 dependencies.md。

```bash
curl -fL \
  'https://sourceforge.net/projects/e-guidedog/files/Ekho/9.0/ekho-9.0.tar.xz/download' \
  -o "$SRC/ekho-9.0.tar.xz"

printf '%s  %s\n' \
  'fd8ef0c31c48142442a8d02c20cc5cf20ad4fc148ff7ea411ff82e865efa8c13' \
  "$SRC/ekho-9.0.tar.xz" | sha256sum -c -

tar -xJf "$SRC/ekho-9.0.tar.xz" -C "$SRC"

git clone --depth 1 --branch v3.2.5 \
  https://github.com/nemtrif/utfcpp.git "$SRC/utfcpp"
```

校验应显示 OK。不要把 SourceForge 下载失败后的 HTML 页面当成压缩包解压。

普通包已带语音数据。检查：

```bash
ls -lh "$SRC/ekho-9.0/ekho-data/pinyin.voice" \
  "$SRC/ekho-9.0/ekho-data/pinyin.index" \
  "$SRC/ekho-9.0/ekho-data/zh.dict"
```

本次核验的 pinyin.voice 为 2,426,996 字节，pinyin.index 为 16,285 字节，zh.dict 为 703,508 字节。语音片段为 WAV/GSM 6.10，普通话索引采样率为 22,050 Hz；不要删掉 libsndfile 的内置 GSM 支持，也不要给输出音频强行按 16 kHz 播放。

## 4 应用两个小范围资源管理补丁

本教程附带的补丁只针对上述校验值对应的原版 9.0。它们不是上游已经发布的修复版本。

```bash
patch --dry-run -d "$SRC/ekho-9.0" -p1 \
  < "$PKG_DIR/patches/ekho9-fd-lifetime.patch"
patch --dry-run -d "$SRC/ekho-9.0" -p1 \
  < "$PKG_DIR/patches/ekho9-pcm-array-delete.patch"

patch -d "$SRC/ekho-9.0" -p1 \
  < "$PKG_DIR/patches/ekho9-fd-lifetime.patch"
patch -d "$SRC/ekho-9.0" -p1 \
  < "$PKG_DIR/patches/ekho9-pcm-array-delete.patch"
```

第一个修复音节读取路径中未释放的 libsndfile 对象和 FILE。FILE 保留描述符所有权，libsndfile 通过 SF_FALSE 借用描述符，依次 sf_close、fclose，避免泄漏和双重关闭。第二个把与 new char[] 对应的两处 delete 改为 delete[]。补丁已做原版源码应用检查，没有完成目标平台运行测试，也不代表对整个上游项目做了完整内存审计。

先保留默认 PCM 缓存设置，用短句、单任务验证。后续如果需要常驻服务，分别测重复句子、包含大量不同音节的文本，以及数小时运行后的内存和文件描述符数量。setPcmCache(false) 不是所有内存问题的通用解决办法。

## 5 交叉编译 Ekho

发布包已有 configure 和 Makefile.in，通常不需要先运行 autogen.sh。

```bash
# 同一套 SDK 的 ranlib。必须替换占位路径。
TARGET_RANLIB=/absolute/path/to/sdk/bin/arm-your-sdk-ranlib
TARGET_TRIPLE="$("$TARGET_CC" -dumpmachine)"
BUILD_TRIPLE="$(/usr/bin/gcc -dumpmachine)"

unset PKG_CONFIG_PATH
export PKG_CONFIG_SYSROOT_DIR="$STAGE"
export PKG_CONFIG_LIBDIR="$STAGE$PREFIX/lib/pkgconfig"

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

make -j2
make DESTDIR="$STAGE" install
```

Ekho 9.0 的 INSTALL 使用 -O0 验证；本例先保留调试构建。功能、资源管理和音质验证通过后，再单独比较 -Os/-O2 对速度、体积及稳定性的影响。依赖库的模板已经使用 Release/MinSizeRel。

**不要追加 --disable-festival、--disable-flite、--disable-speechd。** 9.0 对这些选项的处理有问题，只要传入就可能进入启用分支；保持不传，默认关闭即可。--without-pulseaudio 虽可能提示未规范声明，但此版确实读取 with_pulseaudio=no 来关闭依赖。检查生成 config.h 中没有定义 HAVE_PULSEAUDIO。

```bash
grep -n 'HAVE_PULSEAUDIO\|ENABLE_FLITE\|ENABLE_FESTIVAL' config.h
```

configure 如果报某个库检测失败，先看 config.log 中链接测试的具体错误。不要用宿主机的 .so 来补齐目标依赖，也不要盲目改 config.h 跳过检测。

## 6 编译自己的 C++ 示例

Ekho 9.0 会生成 libekho.a，但它声明为 noinst_LIBRARIES，make install 不会安装该静态库，也不会生成 libekho.so。示例直接使用构建目录里的 archive 和本次生成的 config.h。

```bash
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
```

这个命令对应本教程关闭可选后端、只构建三个共享依赖的配置。如果你的 SDK 已自动探测到了 mpg123 等额外可选库，应以实际构建的 ekho_LDADD/LIBS 和链接日志为准补齐对应目标库，而不是拷贝宿主机库。

示例使用 setVoice("Mandarin") 与 saveWav()，检查输出文件可解析且存在音频帧。它没有通过 system() 拼接用户文本。WAV 有效不代表读音正确，最后仍要试听。

在此配置下不要直接期待 blockSpeak() 出声；PulseAudio 已关闭。synth3() 会把整段音频读回内存，synth4() 在原版 9.0 中面向 Android，均不作为本教程的低内存 Linux 中英流式接口。先跑通 saveWav，再设计串行调用和 PCM/ALSA 的常驻集成。

## 7 打包并检查目标运行文件

```bash
RUNTIME="$WORK/runtime"
mkdir -p "$RUNTIME$PREFIX/bin" "$RUNTIME$PREFIX/lib" "$RUNTIME$PREFIX/share"

install -m755 "$STAGE$PREFIX/bin/ekho" "$RUNTIME$PREFIX/bin/ekho"
install -m755 "$STAGE$PREFIX/bin/espeak-ng" "$RUNTIME$PREFIX/bin/espeak-ng"
install -m755 "$BUILD/tts_demo" "$RUNTIME$PREFIX/bin/tts_demo"
cp -a "$STAGE$PREFIX/lib"/lib*.so* "$RUNTIME$PREFIX/lib/"
cp -a "$STAGE$PREFIX/share/ekho-data" "$RUNTIME$PREFIX/share/"
cp -a "$STAGE$PREFIX/share/espeak-ng-data" "$RUNTIME$PREFIX/share/"

file "$RUNTIME$PREFIX/bin/ekho"
readelf -h "$RUNTIME$PREFIX/bin/ekho"
readelf -l "$RUNTIME$PREFIX/bin/ekho"
readelf -d "$RUNTIME$PREFIX/bin/ekho"
readelf -d "$RUNTIME$PREFIX/bin/tts_demo"

tar -C "$RUNTIME" -czf "$WORK/ekho-v3s-runtime.tar.gz" opt/ekho
```

预期 ELF 为 32-bit ARM。查看解释器路径是否在目标上存在，检查 NEEDED 列表，并继续检查依赖库的 NEEDED。libstdc++.so.6、libgcc_s.so.1 等应由匹配的固件/SDK 提供。应用包只带自建依赖，不能解决 libc ABI 不匹配。

如果设备缺少 SDK 对应的 C++ 运行库，从同一 SDK/runtime 安装；保留 .so 符号链接，别从开发电脑的 /usr/lib 复制。熟悉工具链后可用它的 strip 处理运行包副本，但保留原始调试构建。

## 8 设备上先验证声卡

以下命令在 V3s 设备上执行。rootfs 需要 ALSA 库/配置以及 aplay、amixer；通常由板卡 SDK 的 alsa-lib、alsa-utils 提供。

```sh
uname -m
cat /proc/asound/cards
aplay -l
amixer scontrols
```

先播放一个已知正常的短 WAV，确认声卡、设备树、输出路由和功放都工作。声卡编号和 mixer 控件按实际输出选择，不要盲目假设一定有 Master 控件。

```sh
# 0,0 仅为示例，替换成 aplay -l 显示的实际卡号/设备号。
aplay -D plughw:0,0 /path/to/known-good.wav
```

ALSA 的 plug 插件可做格式、声道与采样率转换；若 rootfs 裁掉了对应插件/配置，需要从 SDK 补回。hw 直接访问硬件，不会替你转换 22,050 Hz 音频。

## 9 设备上部署并验证三类文本

将 ekho-v3s-runtime.tar.gz 通过 SCP、TF 卡等方式传到设备。本例假设它在 /mnt/sdcard，且使用独立的 /opt/ekho 安装目录。

```sh
tar -xzf /mnt/sdcard/ekho-v3s-runtime.tar.gz -C /

export PATH=/opt/ekho/bin:$PATH
export LD_LIBRARY_PATH=/opt/ekho/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
export EKHO_DATA_PATH=/opt/ekho/share/ekho-data
export ESPEAK_DATA_PATH=/opt/ekho/share

ekho -h

ekho -v Mandarin -t wav -o /tmp/ekho-zh.wav \
  "设备已经启动，请连接网络。"
aplay -D plughw:0,0 /tmp/ekho-zh.wav

ekho -v English -t wav -o /tmp/ekho-en.wav \
  "The device is ready. Please connect to the network."
aplay -D plughw:0,0 /tmp/ekho-en.wav

ekho -v Mandarin -t wav -o /tmp/ekho-mixed.wav \
  "WiFi 连接成功。The device is ready."
aplay -D plughw:0,0 /tmp/ekho-mixed.wav

# tts_demo 拒绝覆盖已有文件，因此首次执行时选一个不存在的输出路径。
tts_demo "设备已启动。The device is ready." /tmp/ekho-api-test.wav
aplay -D plughw:0,0 /tmp/ekho-api-test.wav
```

文件中所有文本使用 UTF-8。终端显示乱码时，先检查文本编码和串口终端设置，不要立即归因于词典。

EKHO_DATA_PATH 指向 ekho-data 目录本身。对本教程固定的 eSpeak NG 1.52.0，ESPEAK_DATA_PATH=/opt/ekho/share 会找到下一级 espeak-ng-data。两个数据目录都要部署；原版 saveWav() 在纯中文场景也初始化英文后端。

/tmp 必须可写。若它是 tmpfs，临时语音片段和输出 WAV 都占内存；短句测试后删除测试音频，长音频写到实际挂载的存储盘，避免堆积。

## 10 验收与排障

先验证单任务短句，再测长文本和长期运行。建议记录初始化耗时、合成耗时、音频时长、峰值 RSS，以及多音字、数字单位和英文缩写的读法。

如果目标镜像有 GNU time，可测：

```sh
/usr/bin/time -v ekho -v Mandarin -t wav -o /tmp/ekho-perf.wav \
  "当前温度二十五点六度，剩余电量百分之八十。"
```

BusyBox time 未必支持 -v；需要时在 SDK 中加入 GNU time。不要把压缩包或语音文件大小作为 RAM 用量，也不要用单句结果代替长期运行结果。

| 现象 | 先检查什么 |
|---|---|
| 缺少 utf8.h | CPPFLAGS 是否包含 utf8cpp/source，确认它下面直接有 utf8.h |
| sonic/sndfile/espeak-ng 检测失败 | config.log 的真实链接错误、同一 SDK 编译的库、依赖库路径 |
| 构建时 Exec format error | 是否在 x86 开发机执行了 ARM eSpeak 数据生成工具 |
| 链接出现 rpl_malloc | 查看 AC_FUNC_MALLOC 检测与目标 libc 的 malloc(0) 语义；验证后再设置 configure cache，不要盲删宏 |
| 明明存在 ekho 却报 not found | readelf -l 显示的动态加载器在设备上是否存在、ABI 是否匹配 |
| error while loading shared libraries | LD_LIBRARY_PATH、.so 符号链接及递归 NEEDED 列表 |
| 中文音库加载失败 | EKHO_DATA_PATH，pinyin.voice/index、zh.dict，以及读取权限 |
| 英文不读/初始化失败 | 同版本 espeak-ng-data；先独立运行 espeak-ng -v en-us -w /tmp/en-check.wav "Hello" |
| WAV 已生成但无声 | 先把 WAV 拷到电脑试听；再查设备 ALSA、mixer、功放和实际输出口 |
| Invalid argument / 不支持采样率 | 检查 WAV 参数，使用可用的 plughw 插件转换，不要改 WAV 文件头冒充重采样 |
| 跑一段时间后内存/FD 上升 | 确认补丁、缓存策略、文本长度和调用生命周期；对常驻进程做重复/多样文本压测 |

## 11 官方资料

- Ekho 项目主页：https://www.eguidedog.net/ekho.php
- Ekho 9.0 源码与语音包：https://sourceforge.net/projects/e-guidedog/files/Ekho/9.0/
- 官方安装说明：https://www.eguidedog.net/doc/doc_install_ekho.php （2017 年，作为流程参考）
- 官方 C++ 接口教程：https://www.eguidedog.net/doc/doc_programme_with_ekho.php （2020 年；本教程采用 WAV 路线）
- Ekho 仓库：https://github.com/hgneng/ekho （master 与 9.0 不同）
- eSpeak NG 1.52.0：https://github.com/espeak-ng/espeak-ng/tree/1.52.0
- libsndfile 1.2.2：https://github.com/libsndfile/libsndfile/tree/1.2.2
- Sonic release-0.2.0：https://github.com/waywardgeek/sonic/tree/release-0.2.0
- utf8cpp v3.2.5：https://github.com/nemtrif/utfcpp/tree/v3.2.5
- libsndfile 文件句柄生命周期：https://libsndfile.github.io/libsndfile/api.html
- ALSA PCM 插件：https://www.alsa-project.org/alsa-doc/alsa-lib/pcm_plugins.html
- Buildroot 手册：https://buildroot.org/downloads/manual/manual.html

附带补丁基于 Ekho 9.0，继承其源码许可；完整 Ekho COPYING 附在 licenses 中。本包没有重新分发第三方二进制或语音数据。正式分发固件时，按所用引擎、依赖和语音数据的许可证分别处理。
