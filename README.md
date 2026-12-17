# Ekho 9.0 中文语音合成 — MI30x（全志 V3s）

在 MI30x 板子上把中文文本合成为 MP3，再用板上自带的 `mplay` 播放。

- 引擎：[Ekho](https://eguidedog.net/ekho.php) 9.0，普通话女声，音节拼接合成
- 输出：MP3（单声道、22050 Hz、CBR），可直接给 `mplay` 播放
- 体积：安装包约 2.9 MB，板上占用约 3.8 MB
- 依赖：只用板子固件里已有的 `/app/comtom/lib/libmp3lame.so.0`，其余库都在安装包内

## 目录结构

```
build.sh              构建脚本：下载源码 → 交叉编译 → 打包
patches/              对 Ekho 9.0 源码的修改（按编号顺序打）
  overlay/            直接覆盖到源码树的文件
tools/wav2gsm.c       构建时用的主机工具，把字母读音 WAV 压成 GSM 6.10
examples/tts_demo.cpp 在自己的程序里调用 Ekho 的示例
licenses/             Ekho 许可证（GPL-2.0）
release/              构建产物：ekho-board-zh-only.tar.gz 及其 sha256

third_party/          （不入库）下载的源码包和解压目录
build/                （不入库）全部中间产物
```

## 构建

在 Linux 编译机上执行：

```bash
./build.sh
```

需要：

- 交叉工具链：默认 `/usr/local/comtom_toolchain/mi30x/mi30_toolchain`，可用 `TC=...` 指定。
  其 sysroot 中需要有 `usr/include/comtom/lame/lame.h` 和 `usr/lib/libmp3lame.so.0`（MI30x SDK 自带）。
- 主机工具：`gcc` `make` `cmake` `curl` `tar` `xz` `gzip` `patch`。

脚本会自动完成：

1. 下载 Ekho 9.0、Sonic 0.2.0、libsndfile 1.2.2、utfcpp 3.2.5 到 `third_party/`，并校验 sha256。
   已存在的源码包不会重复下载；如果编译机下载太慢，可以把源码包手动放进 `third_party/`，文件名见 `build.sh` 里的 `SOURCES`。
2. 交叉编译 Sonic 和 libsndfile。
3. 给 Ekho 打 `patches/` 里的补丁，交叉编译 `ekho` 命令行程序和示例 `build/tts_demo`。
4. 打包到 `release/ekho-board-zh-only.tar.gz`。

首次完整构建约 4 分钟（主要耗在 Ekho 的 `symbol_array.cpp`），之后再构建会复用缓存，几秒钟完成。

其他命令：

```bash
./build.sh clean       # 删除 build/
./build.sh distclean   # 再删除 third_party/ 里解压出的源码（保留源码包）
```

安装路径默认是板子上的 `/app/comtom/bin/ekho`，并作为默认音库路径编进程序。
如果要装到别处，用 `INSTALL_DIR=/其他/路径/ekho ./build.sh` 重新构建；
或者在运行时设置 `EKHO_DATA_PATH=<安装目录>/share/ekho-data`。

## 部署到板子

把安装包放到板子的 `/app/comtom/bin` 下解压，得到 `/app/comtom/bin/ekho`：

```sh
cd /app/comtom/bin
rm -rf ekho
tar -xzf ekho-board-zh-only.tar.gz
rm ekho-board-zh-only.tar.gz
```

用 `soc-tftp` 时：

```bash
soc-tftp push 192.168.1.3 release/ekho-board-zh-only.tar.gz /app/comtom/bin/ekho-board-zh-only.tar.gz \
  -u root -p <密码>
soc-tftp exec 192.168.1.3 -u root -p <密码> \
  "cd /app/comtom/bin && rm -rf ekho && tar -xzf ekho-board-zh-only.tar.gz && rm ekho-board-zh-only.tar.gz"
```

安装后的文件：

```
/app/comtom/bin/ekho/
├── bin/ekho                       476 KB
├── lib/libsndfile.so.1.0.37       271 KB（含软链接）
├── lib/libsonic.so.0.2.0           14 KB（含软链接）
└── share/ekho-data/
    ├── pinyin.voice               2.4 MB  普通话音节库
    ├── zh.dict                    688 KB  汉字拼音词典
    ├── pinyin.index                16 KB
    └── alphabet/[a-z].wav          38 KB  单个字母的读音
```

## 板上使用

不需要设置任何环境变量：

```sh
cd /app/comtom/bin
./ekho/bin/ekho -t mp3 -o /tmp/tts.mp3 "设备已经启动，当前温度25.6度。"
./mplay /tmp/tts.mp3 50
rm /tmp/tts.mp3
```

`mplay` 的第二个参数是音量（0–100）。

常用参数：

| 参数 | 说明 |
|---|---|
| `-t mp3` | 输出 MP3（**播放请用这个**） |
| `-o 文件` | 输出文件路径 |
| `-f 文件` | 从 UTF-8 文本文件读入，`-f -` 表示标准输入 |
| `-s N` | 语速增减百分比，-50 到 300 |
| `-p N` | 音高增减百分比，-100 到 100 |
| `-a N` | 音量增减百分比，-100 到 100 |

在自己的程序里调用可以参考 `examples/tts_demo.cpp`：链接 `build/ekho/libekho.a`、
`-lmp3lame -lsonic -lsndfile -pthread`，编译参数见 `build.sh` 的 `build_demo`。

## 注意事项

- **只读普通话。** 多个字母组成的英文单词（如 `WiFi`）会被跳过不读；单个字母（如 `A区`）用普通话音库里的字母读音。
  早期版本用 eSpeak NG 读英文，但它是男声、机械感重，和中文女声差异太大，已去掉。
- **请输出 MP3，不要用 WAV 给 `mplay`。** 板上的 `ctmediasrv` 解析 WAV 有问题：
  不读文件头而是固定按 16 kHz 单声道处理；按每 4096 字节 20 ms 估算时长，小于约 200 KB 的 WAV 达不到 1 秒起播缓存，完全不出声。
  MP3 走的是正常解码流程，没有这些问题。
- **短句会自动补静音。** `ctmediasrv` 要缓存满 1 秒才开始输出，所以生成的 MP3 至少 1.25 秒，像“你好”这样的短句也能正常播出。
- 合成时会在 `/tmp` 下写一个临时 WAV，打开后立即删除，不会残留。
- 依赖板子固件里的 `/app/comtom/lib/libmp3lame.so.0`；`ekho` 的 RPATH 是 `$ORIGIN/../lib:/app/comtom/lib`。

## 对 Ekho 9.0 的修改

| 补丁 | 内容 |
|---|---|
| `0001-fd-lifetime.patch` | 修复每读一个音节泄漏一个文件描述符 |
| `0002-pcm-array-delete.patch` | `new[]` 分配的 PCM 缓冲改用 `delete[]` 释放 |
| `0003-cantonese-null-guard.patch` | 粤语查表为空时返回空指针而不是崩溃 |
| `overlay/src/zhy_symbol_map.cpp` | 用空实现替换 637 KB 的粤语查表，减小程序体积 |
| `0004-drop-espeak.patch` | 去掉 eSpeak NG，只保留普通话 |
| `0005-mp3-output.patch` | MP3 输出：临时文件不残留、单声道 CBR、短句补静音 |

## 版本

- `v0.2.0`：只保留普通话，安装包 2.9 MB；构建流程整理为单个 `build.sh`。
- `v0.1.0`：普通话 + 英文（eSpeak NG），支持 MP3 输出，安装包 3.4 MB。

## 许可

Ekho 以 GPL-2.0-or-later 发布，见 `licenses/Ekho-COPYING`。Sonic、libsndfile、utfcpp 各自的许可证在其源码包内。
`examples/tts_demo.cpp` 和 `tools/wav2gsm.c` 为 MIT。
