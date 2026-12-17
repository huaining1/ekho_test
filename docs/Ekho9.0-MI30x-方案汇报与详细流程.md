# Ekho 9.0 离线中英文 TTS 移植方案汇报与完整操作手册（MI30x / 全志 V3s）

> **文档定位**：本文档面向**技术评审会议展示**与**工程复现落地**。前半部分（第 1～4 章）重点交代 Ekho 库的当前现状、能力边界、打包与裁剪清单、体积优化成果，便于会上快速对齐结论与决策；后半部分（第 5～6 章）给出从交叉编译、打补丁、裁剪打包到板端验证、业务集成与排障的完整详细流程。
>
> **验证状态**：已在 MI30（全志 V3s，ARMv7-A hard-float Linux）实机验证通过普通话、英语、中英混排离线合成及喇叭播放。

---

## 目录

- [一、一页总览（会议快速结论）](#一一页总览会议快速结论)
- [二、Ekho 库当前现状深度盘点](#二ekho-库当前现状深度盘点)
  - [2.1 技术定位与整体合成链路](#21-技术定位与整体合成链路)
  - [2.2 组件与版本锁定清单（五件套）](#22-组件与版本锁定清单五件套)
  - [2.3 已修复的两个源码级缺陷（定制补丁）](#23-已修复的两个源码级缺陷定制补丁)
  - [2.4 当前听感、硬件约束与工程边界](#24-当前听感硬件约束与工程边界)
- [三、打包范围详解：打包了什么 vs 没打包什么](#三打包范围详解打包了什么-vs-没打包什么)
  - [3.1 编译期功能裁剪矩阵](#31-编译期功能裁剪矩阵)
  - [3.2 已打包内容明细（ekho-board-zh-en.tar.gz）](#32-已打包内容明细ekho-board-zh-entargz)
  - [3.3 未打包 / 已裁掉内容清单及原因](#33-未打包--已裁掉内容清单及原因)
- [四、打包体积做到了什么程度（量化演进与结构分析）](#四打包体积做到了什么程度量化演进与结构分析)
  - [4.1 四版交付包横向对比](#41-四版交付包横向对比)
  - [4.2 从 38.06 MB 压到 7.07 MB 的精确瘦身拆解](#42-从-3806-mb-压到-707-mb-的精确瘦身拆解)
  - [4.3 为什么净字节 7.07 MB，板上 du 显示约 8 MB？](#43-为什么净字节-707-mb板上-du-显示约-8-mb)
  - [4.4 量产阶段进一步瘦身空间评估（可压至 ~4.5–5.5 MB）](#44-量产阶段进一步瘦身空间评估可压至-4555-mb)
- [五、端到端完整构建、打包与板端验证流程](#五端到端完整构建打包与板端验证流程)
  - [5.0 全流程总览图](#50-全流程总览图)
  - [5.1 开发机环境与交叉工具链配置（Step 1）](#51-开发机环境与交叉工具链配置step-1)
  - [5.2 下载基础依赖源码（Step 2）](#52-下载基础依赖源码step-2)
  - [5.3 在开发机（x86）上生成 eSpeak NG 词典数据（Step 3）](#53-在开发机x86上生成-espeak-ng-词典数据step-3)
  - [5.4 交叉编译三大动态依赖库（Step 4～6）](#54-交叉编译三大动态依赖库step-46)
  - [5.5 获取 Ekho 9.0、校验、打补丁与交叉编译（Step 7～8）](#55-获取-ekho-90校验打补丁与交叉编译step-78)
  - [5.6 编译业务示例与功放控制程序（Step 9）](#56-编译业务示例与功放控制程序step-9)
  - [5.7 裁剪、剥离与打板端部署包（Step 10）](#57-裁剪剥离与打板端部署包step-10)
  - [5.8 板端部署、环境变量与实机出声验证（Step 11～14）](#58-板端部署环境变量与实机出声验证step-1114)
- [六、业务集成指引、合规提醒与下一步决策项](#六业务集成指引合规提醒与下一步决策项)
  - [6.1 业务接入方式对比（CLI 进程调用 vs C++ 静态链接）](#61-业务接入方式对比cli-进程调用-vs-c-静态链接)
  - [6.2 常见故障排查速查表](#62-常见故障排查速查表)
  - [6.3 对外移交文件清单](#63-对外移交文件清单)
  - [6.4 建议会上拍板的 5 项后续决策](#64-建议会上拍板的-5-项后续决策)

---

## 一、一页总览（会议快速结论）

| 评估维度 | 当前结论（截至实机验证完成） |
|---|---|
| **目标平台** | MI30（全志 V3s，ARMv7-A 32 位硬浮点 `arm-linux-gnueabihf`，配套 Linaro GCC 7.5.0 SDK） |
| **核心方案** | **Ekho 9.0（中文拼接）+ eSpeak NG 1.52.0（英文合成）+ Sonic 0.2.0（变速变调）+ libsndfile 1.2.2（GSM 解码/WAV 输出）** |
| **当前主推交付包** | `ekho-board-zh-en.tar.gz`（仅含**普通话 + 英语**，适配板载 `/app` 分区安装） |
| **打包体积成果** | **压缩包 3.95 MB**（4,139,774 B）→ **解压净大小 7.07 MB**（7,418,601 B）→ **板上 `du` 约 8 MB**；相比未裁剪完整版（解压 38.06 MB / 压缩 21.03 MB）**体积压缩率达 81.4%** |
| **板端存储余量** | MI30 `/` 剩余 ~18 MB、`/tmp` 内存盘极小且易满、`/app` 剩余 ~30 MB；装入 `/app/ekho` 后仅占 ~8 MB，仍余 ~20+ MB |
| **已验证功能** | 离线普通话、纯英语、中英混排合成 22050 Hz 单声道 16-bit WAV；语速/音高调节；文本文件输入；C++ API 示例 `tts_demo`；ALSA `plughw:0,0` + PE20 功放实机出声 |
| **质量与缺陷修复** | 已合入 2 个自研源码补丁（修复音节 GSM 解码文件描述符/句柄泄漏、修复 `new char[]` 与 `delete` 不匹配） |
| **后续可瘦身空间** | 当前包仍含 `tts_demo`、`espeak-ng` CLI 且 Ekho 为 `-O0` 编译；量产去演示程序 + 切 `-Os` + 精简小文件后，**可进一步压至 ~4.5–5.5 MB** |
| **开源合规提示** | Ekho 为 **GPLv2+**、Yali 音库为 **GPLv2**、eSpeak NG 为 **GPLv3+**；**商业闭源主程序强烈建议通过独立子进程调用，避免静态链接引发 GPL 传染** |

> [!IMPORTANT]
> **一句话总结现状**：Ekho 9.0 离线中英文 TTS 在 MI30x 上已经从“原型验证（~40 MB，放不进板载分区）”演进到“**板上可用精简包（压缩 3.95 MB / 解压 ~8 MB）**”，已实机跑通全链路出声，可直接进入业务接入方式拍板与长稳压测阶段。

---

## 二、Ekho 库当前现状深度盘点

### 2.1 技术定位与整体合成链路

Ekho（余音）是一个经典的轻量级离线拼接式语音合成引擎，非常适合**无 NPU、低主频、小内存、无网络**的嵌入式 ARM Linux 设备（如全志 V3s）。它在当前方案中承担“总调度 + 中文拼接”角色，英文部分自动委派给 eSpeak NG 同步合成。

```mermaid
flowchart LR
    A["UTF-8 输入文本（中/英/混排）"] --> B["Ekho 9.0 文本前端：标点/分词/语种切分"]
    B -->|中文汉字| C["查 zh.dict + pinyin.index 切片读取 pinyin.voice（GSM 6.10, 22050 Hz）"]
    B -->|单个英文字母| D["读取 alphabet/a-z.wav"]
    B -->|英文单词/句子| E["eSpeak NG 1.52.0 同步合成（phondata + en_dict）"]
    C --> F["libsndfile 1.2.2：GSM 解码为 16-bit PCM"]
    D --> F
    F --> G["Ekho 静音段重叠拼接（Overlap Merge）"]
    E --> G
    G --> H["Sonic 0.2.0：语速 / 音高 / 音量处理"]
    H --> I["libsndfile 1.2.2：写出 22050 Hz 16-bit Mono WAV"]
    I --> J["板端播放：amixer + pe20_amp + aplay -D plughw:0,0"]
```

**关键实现细节（已核对 Ekho 9.0 源码）**：
1. **中文路径**：运行时查二进制词典 `zh.dict` 获取拼音序列，按 `pinyin.index` 中的偏移与长度从 `pinyin.voice` 切片取出 GSM 6.10 压缩音节，经 `libsndfile` 解码为 PCM 后做低音量区重叠拼接。
2. **英文路径**：单个字母读 `alphabet/[a-z].wav`；英文单词/短语由 `EkhoImpl::initEnglish()` 初始化 `espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, ...)` 同步生成 PCM，并回流到同一音频管线。
3. **强制初始化特征**：原版 `EkhoImpl::saveWav()` 即使输入纯中文文本，也会先调用 `initEnglish()`，因此**板端必须同时部署 `espeak-ng-data`**，否则纯中文合成也会初始化异常。
4. **临时文件行为（工程注意）**：`PhoneticSymbol::getPcm()` 解码 `pinyin.voice` 中每个未缓存的音节时，会调用 `Audio::genTempFilename()` 写一个瞬时 GSM 文件再交给 `sf_open_fd()` 解码并立即 `remove()`，默认路径前缀为 `/tmp/ekho<N>`。由于 MI30 的 `/tmp` 是小容量内存盘，**业务常驻集成时建议调用 `Audio::setTempDirectory()` 或保持 `/tmp` 有一定余量**。

---

### 2.2 组件与版本锁定清单（五件套）

本次移植对所有上游组件做了**版本冻结与源码核对**（不使用 GitHub master，避免与 Ekho 9.0 的接口和依赖规则冲突）：

| 组件 | 固定版本 | 源码校验 / Commit | 构建形态与优化 | 在系统中的职责 | 开源协议 |
|---|---|---|---|---|---|
| **Ekho** | `9.0`（普通发行包） | SHA-256 `fd8ef0c3...5efa8c13` | `libekho.a` 静态库 + `ekho` CLI（当前 `-O0 -g` 后 `strip`） | 中文拼接合成、中英调度、WAV 输出 | **GPLv2+**（Yali 音库 **GPLv2**） |
| **eSpeak NG** | `1.52.0` | `4870adfa...37c58d6c` | `libespeak-ng.so.1.52.0` + `espeak-ng` CLI（`MinSizeRel` `-Os`） | 英文同步语音合成 + 独立英文排障工具 | **GPLv3+** |
| **Sonic** | `release-0.2.0` | `60eeb064...9df9780` | `libsonic.so.0.2.0`（`-Os`） | 语速/音高变换，**Ekho 9.0 强制链接依赖** | **Apache-2.0** |
| **libsndfile** | `1.2.2` | `72f6af15...828b7001` | `libsndfile.so.1.0.37`（`MinSizeRel` `-Os`） | 内置 GSM 6.10 解码读取音库 + 写出 WAV | **LGPLv2.1+** |
| **utf8cpp** | `v3.2.5` | Tag `v3.2.5` | Header-only（仅编译期使用，不进入运行包） | 处理 UTF-8 汉字编码，兼容 C++11 | **BSL-1.0** |

> [!NOTE]
> **为什么选 Ekho 9.0 普通发行包而不是 GitHub master 或 Baker 包？**
> - GitHub `master`（11.x）目录结构、依赖和后端配置与 9.0 差异较大，不可混用参数；
> - `ekho-9.0.tar.xz` 普通发行包自带 `configure` 脚本及完整普通话/粤语声库，适合第一时间在 V3s 上打通基线；
> - Baker 音库属于另一套更大体积的语音数据，待普通包基线稳定后如有音质升级需求再另行评估。

---

### 2.3 已修复的两个源码级缺陷（定制补丁）

在交叉编译前，针对原版 Ekho 9.0 源码审查发现了 2 个明确的资源管理缺陷，已以最小侵入补丁形式合入（存放于 `tutorial/patches/`，不影响任何读音逻辑）：

| 补丁文件 | 作用源码 | 原版缺陷 | 修复方案 | 工程意义 |
|---|---|---|---|---|
| `ekho9-fd-lifetime.patch` | `src/phonetic_symbol.cpp` | `sf_open_fd(fd, ..., 1)` 后从未调用 `sf_close()` 与 `fclose()`，每读一个新音节就泄漏 `SNDFILE` 对象与 `FILE`/FD | 改为 `sf_open_fd(fd, SFM_READ, &sfinfo, SF_FALSE)` 借用描述符，读取后按序执行 `sf_close(sndfile)` + `fclose(gsmfile)` | 彻底避免长时间播报或常驻服务把板端文件描述符耗尽，同时杜绝双重关闭（double-close） |
| `ekho9-pcm-array-delete.patch` | `src/phonetic_symbol.h` | `mPcm` 由 `new char[mSize]` 分配，但析构与 `setPcm()` 中误用 `delete mPcm` | 2 处统一改为 `delete[] mPcm` | 消除 C++ 未定义行为与潜在堆内存异常 |

---

### 2.4 当前听感、硬件约束与工程边界

为了让团队在会上对“能做什么、极限在哪”形成一致预期，汇总当前实测边界如下：

1. **听感与音质上限**
   - 普通话音库为预先录制的 22,050 Hz GSM 6.10 单音节拼接，**字与字之间能听出明显接缝，语调较平**；英语为 eSpeak NG 共振峰合成，清晰度够但偏电子音。
   - 这是拼接式轻量级引擎的固有上限（与是否跑在开发机还是板子上无关），适合**设备状态播报、告警提示、配网引导、数字/参数播报**等工业/物联网语音提示场景，不适合追求拟人化情感朗读的场景。
2. **MI30x 硬件与系统实测约束**
   - **存储分区**：`/` 仅余 ~18 MB，`/tmp` 为极小 tmpfs 内存盘且运行期可能已满，**仅 `/app` 有约 30 MB 可用空间**，因此程序、音库与临时 WAV 均需落在 `/app`。
   - **声卡与功放**：板载声卡为 `card 0, device 0`，默认静音且功放关闭。功放挂在引脚 **PE20**，必须通过内核字符设备 `/dev/sunxi_gpio`（`ioctl` 控制 `group=4, bits=20` 推挽输出，不能用标准 `/sys/class/gpio/gpio61`），本项目已配套编写并交叉编译了工具 `pe20_amp`。
   - **采样率匹配**：音库原生采样率为 **22,050 Hz Mono 16-bit LE**，播放必须使用 `aplay -D plughw:0,0` 由 ALSA `plug` 插件做自动适配，不可直接用 `hw:0,0` 强行按 16 kHz 或其他固定采样率播放。
3. **当前已验证 vs 待压测项**
   - **已验证**：开发机完整交叉编译链路、四类体积打包方案、板上部署至 `/app/ekho`、中文/英文/中英混排 WAV 生成、语速/音高参数、文本文件输入、`tts_demo` C++ API 调用、功放开关与喇叭实机出声。
   - **待业务联调阶段补充压测**：单句初始化与合成耗时、CPU 占用、峰值 RSS 内存、长文本及常驻进程数小时运行的内存与 FD 趋势、业务高频多音字/单位/缩写读法校对。

---

## 三、打包范围详解：打包了什么 vs 没打包什么

### 3.1 编译期功能裁剪矩阵

在编译 `libsndfile`、`eSpeak NG`、`Ekho 9.0` 时，已针对嵌入式离线播报场景完成功能级裁剪（已通过 `src/ekho-9.0/config.h` 及 CMake 构建日志核实）：

| 模块 / 特性 | 当前状态 | 对应配置项 | 说明与影响 |
|---|---|---|---|
| **Ekho 中文拼接引擎** | ✅ 已编入 | 默认核心（`libekho.a`） | 仅启用普通话数据；保留静态库供 CLI 与 C++ 业务链接 |
| **eSpeak NG 英文同步引擎** | ✅ 已编入 | `HAVE_LIBESPEAK_NG=1` | 同步回调输出 PCM，供纯英文与中英混排使用 |
| **Sonic 变速/变调引擎** | ✅ 已编入 | `HAVE_LIBSONIC=1`、`USE_LIBSONIC=ON` | 支持 `-s` 语速、`-p` 音高调节，Ekho 9.0 强依赖 |
| **libsndfile WAV + 内置 GSM 6.10** | ✅ 已编入 | `HAVE_LIBSNDFILE=1` | 读取 `pinyin.voice`（GSM 6.10）并写出 16-bit PCM WAV |
| **POSIX 线程支持** | ✅ 已编入 | `HAVE_LIBPTHREAD=1` | Ekho/Sonic 基础依赖 |
| **PulseAudio 音频服务直出** | ❌ 未编入 | `--without-pulseaudio`（`#undef HAVE_PULSEAUDIO`） | 板端无 PulseAudio；故 `blockSpeak()` 不直接出声，统一走 WAV/PCM → ALSA |
| **MP3 编码输出（mp3lame）** | ❌ 未编入 | `--without-mp3lame`（`#undef HAVE_MP3LAME`） | 不可使用 `-t mp3` / `saveMp3()` |
| **MP3 解码（mpg123）** | ❌ 未编入 | `#undef HAVE_MPG123` | 减少无关音频解码库依赖 |
| **高质量重采样（libsoxr）** | ❌ 未编入 | `--without-soxr`（`#undef HAVE_SOXR`） | 采样率适配交由 ALSA `plughw` 完成 |
| **FLAC / OGG Vorbis / Opus / MPEG** | ❌ 未编入 | `ENABLE_EXTERNAL_LIBS=OFF`、`ENABLE_MPEG=OFF` | `libsndfile` 不拉第三方编解码库；`saveOgg()` 不可用 |
| **Festival / Flite 英文后端** | ❌ 未编入 | 不传开关默认关闭（`#undef ENABLE_FESTIVAL/FLITE`） | 英文统一由 eSpeak NG 承担，避免多套英文引擎臃肿 |
| **speech-dispatcher 服务模块** | ❌ 未编入 | 默认关闭 | 嵌入式板端不需要桌面无障碍守护服务 |
| **GTK2 桌面图形界面** | ❌ 未编入 | `#undef HAVE_GTK2` | 纯命令行/库运行，无 X11/GTK 依赖 |
| **eSpeak pcaudiolib / 异步 / MBROLA / SpeechPlayer** | ❌ 未编入 | `USE_LIBPCAUDIO=OFF`、`USE_ASYNC=OFF`、`USE_MBROLA=OFF`、`USE_SPEECHPLAYER=OFF` | 仅保留同步合成核心，消除多余音频后端和音色引擎 |

---

### 3.2 已打包内容明细（`ekho-board-zh-en.tar.gz`）

当前主推的板上最小中英包 `ekho-board-zh-en.tar.gz` 解压后位于 `/app/ekho`，包含 **288 个常规文件 + 6 个动态库符号链接**，净字节总计 **7,418,601 字节（7.07 MB）**，每一项明细如下：

| 目录 / 文件 | 文件数 | 精确大小（字节） | 大小（易读） | 占总净大小 | 作用说明 |
|---|---:|---:|---:|---:|---|
| **`ekho/bin/`（可执行程序小计）** | **4** | **2,249,524** | **2.15 MB** | **30.3%** | **全部经过 `arm-linux-gnueabihf-strip --strip-unneeded` 剥离** |
| ├─ `bin/ekho` | 1 | 1,127,304 | 1.08 MB | 15.2% | Ekho 9.0 命令行主程序（静态链接 `libekho.a`） |
| ├─ `bin/tts_demo` | 1 | 1,098,592 | 1.05 MB | 14.8% | 自研 C++ API 最小调用示例（静态链接 `libekho.a`） |
| ├─ `bin/espeak-ng` | 1 | 18,056 | 17.6 KB | 0.2% | eSpeak NG 命令行工具（用于独立排查英文合成故障） |
| └─ `bin/pe20_amp` | 1 | 5,572 | 5.4 KB | 0.1% | MI30 板载 PE20 功放控制小程序（操作 `/dev/sunxi_gpio`） |
| **`ekho/lib/`（动态依赖库小计）** | **3 + 6 软链** | **735,472** | **0.70 MB** | **9.9%** | **保留标准 `.so` / `.so.X` 符号链接（`/app` 支持软链）** |
| ├─ `lib/libespeak-ng.so.1.52.0`（+2 软链） | 1 | 363,748 | 355.2 KB | 4.9% | eSpeak NG 英文合成动态库 |
| ├─ `lib/libsndfile.so.1.0.37`（+2 软链） | 1 | 350,668 | 342.4 KB | 4.7% | 音频读写与内置 GSM 6.10 解码动态库 |
| └─ `lib/libsonic.so.0.2.0`（+2 软链） | 1 | 21,056 | 20.6 KB | 0.3% | 语速与音高处理动态库 |
| **`ekho/share/ekho-data/`（普通话数据小计）** | **30** | **3,518,006** | **3.36 MB** | **47.4%** | **普通话全量运行所需最小集合** |
| ├─ `pinyin.voice` | 1 | 2,426,996 | 2.31 MB | 32.7% | 普通话（女声 yali）GSM 6.10 压缩音节库 |
| ├─ `zh.dict` | 1 | 703,508 | 687.0 KB | 9.5% | 编译好的普通话汉字→拼音二进制查询词典 |
| ├─ `alphabet/[a-z].wav` | 26 | 352,856 | 344.6 KB | 4.8% | 26 个单字母 WAV 读音（中文夹单个英文字母时使用） |
| ├─ `pinyin/COPYING-mandarin-yali` | 1 | 18,361 | 17.9 KB | 0.2% | 普通话音库许可声明文件 |
| └─ `pinyin.index` | 1 | 16,285 | 15.9 KB | 0.2% | 每个拼音音节在 `pinyin.voice` 中的字节偏移索引 |
| **`ekho/share/espeak-ng-data/`（英语数据小计）** | **251** | **915,599** | **0.87 MB** | **12.3%** | **仅保留英语词典与公共音素核心** |
| ├─ `phondata` | 1 | 554,740 | 541.7 KB | 7.5% | eSpeak 音素波形与声学表 |
| ├─ `en_dict` | 1 | 168,204 | 164.3 KB | 2.3% | 英语发音词典（114 个词典中唯一保留的 1 个） |
| ├─ `phontab` / `phonindex` / `phondata-manifest` / `intonations` | 4 | 126,146 | 123.2 KB | 1.7% | 音素表、索引与语调规则 |
| ├─ `voices/*` | 104 | 51,289 | 50.1 KB | 0.7% | 音色变体小配置文件 |
| └─ `lang/*` | 141 | 15,220 | 14.9 KB | 0.2% | 语言描述小配置文件 |
| **合计（解压净大小 / 压缩包大小）** | **288 文件 + 6 软链** | **7,418,601** | **7.07 MB（压缩后 3.95 MB）** | **100.0%** | **板上 `du -sh /app/ekho` 实占约 8 MB** |

---

### 3.3 未打包 / 已裁掉内容清单及原因

为把体积从近 40 MB 压缩到板载 `/app` 轻松容纳的 ~8 MB，以下内容**明确未打入 `ekho-board-zh-en.tar.gz`**（注：开发机 `stage/` 与 `src/` 目录仍完整保留，随时可恢复或二次开发）：

| 类别 | 未打包的具体文件 / 内容 | 节省净体积 | 为什么不打包？ |
|---|---|---:|---|
| **eSpeak 非英语词典** | `espeak-ng-data/*_dict` 中除 `en_dict` 外的 **113 个**语言词典（如德、法、日、俄、西、阿拉伯语及 eSpeak 自带中文词典等） | **16.65 MB**<br/>(17,457,766 B) | 本项目仅用 eSpeak 合成英语；中文由 Ekho 自己拼接，无需其余 113 种语言词典 |
| **粤语全套音库与字典** | `jyutping.voice`（5.37 MB）、`jyutping.index`（49 KB）、`zhy.dict`（231 KB）、`zhy_list`（489 KB）、`jyutping/COPYING-cantonese-wong`（18 KB） | **6.14 MB**<br/>(6,440,552 B) | 当前产品基线仅需普通话 + 英语；若后续业务需要粤语，可直接切换或补回 `ekho-board.tar.gz` |
| **二进制调试符号** | `ekho`、`tts_demo`、`espeak-ng`、`pe20_amp` 内部的 DWARF 调试段与非必要符号表（`strip --strip-unneeded`） | **4.16 MB**<br/>(4,363,224 B) | 板端运行不需要调试信息；原始带 `-g` 二进制仍保留在开发机 `stage/` 和 `build/` 供 GDB 排障 |
| **上游自测程序** | `stage/opt/ekho/bin/test_ekho` | **3.05 MB**<br/>(3,199,268 B) | Ekho 自带测试样例，其中包含粤语/多线程等测试代码，板端无需部署 |
| **整段字母合并音频** | `ekho-data/alphabet/a-z_uk.wav`（1.01 MB）、`a-z_us.wav`（813 KB） | **1.80 MB**<br/>(1,886,808 B) | 源码核实运行时单字母读音读取的是 `alphabet/[a-z].wav`（26 个单文件，共 345 KB），这两个整段录音文件运行时不用 |
| **普通话文本原始词表** | `zh_listx`（1.20 MB）、`zh_list`（36 KB）、`zh_patch`（5 KB） | **1.24 MB**<br/>(1,298,103 B) | 源码 `Dict::loadMandarin()` 优先加载已编译的二进制 `zh.dict`；仅当 `zh.dict` 不存在时才会读取这 3 个原始词表重建 |
| **其他方言/小语种词表** | 藏语 `bo_list`（500 KB）、客家话 `ka_list`（236 KB）、台山话 `toisanese_list`（189 KB）、壮语 `ngangien_list`（76 KB）、韩语 `ko_list`（20 KB） | **1.00 MB**<br/>(1,046,322 B) | 不在本次语种范围内，且 Ekho 9.0 普通发行包本身也**未附带**这 5 种方言/语言的 `.voice` 音频目录 |
| **开发机构建产物与头文件** | `libekho.a`（7.95 MB）、`include/*.h`（151 KB）、`lib/cmake/`、`lib/pkgconfig/`、`utfcpp` 头文件、`src/`、`build/` | **~8.11 MB**<br/>(仅构建期产物) | 仅在开发机编译 C++ 业务程序时使用，目标板运行时完全不需要 |
| **系统运行库** | `libc.so.6`、`libstdc++.so.6`、`libgcc_s.so.1`、`libm.so.6`、`ld-linux-armhf.so.3`、ALSA 库/工具 | — | 由 MI30x 原厂固件 rootfs 与同源 SDK 提供，严禁与应用包混打或从宿主机复制 |

---

## 四、打包体积做到了什么程度（量化演进与结构分析）

### 4.1 四版交付包横向对比

从最初打通全量编译到最终适配 MI30x `/app` 分区，工程中共沉淀出 **4 个阶段的归档包**（均位于工作区根目录，数据为实测精确值）：

| 阶段 / 包文件名 | 定位与适用场景 | 压缩包大小 (`.tar.gz`) | 解压净字节大小 | 板上估算磁盘占用 (`du`) | 文件 / 软链数 | 相比初始全量包缩减 |
|---|---|---:|---:|---:|---:|---:|
| ① `ekho-v3s-runtime.tar.gz` | 初始全量运行包（未 strip、全语种词典、全 ekho-data） | 21.03 MB<br/>(22,051,298 B) | 38.06 MB<br/>(39,905,804 B) | ~40 MB | 415 文件 + 6 软链 | 基准（0%） |
| ② `ekho-v3s-runtime-vfat.tar.gz` | U 盘 VFAT 就地运行兼容包（展开 6 个 `.so` 软链为实体副本） | 21.71 MB<br/>(22,762,521 B) | 39.46 MB<br/>(41,376,748 B) | ~41 MB | 421 文件 + 0 软链 | +3.7%（多占 1.40 MB） |
| ③ `ekho-board.tar.gz` | 板上多语种精简包（`strip` + 删 eSpeak 非英词典 + 保留全 `ekho-data` 含粤语 + 含 `pe20_amp`） | 11.30 MB<br/>(11,848,836 B) | 17.25 MB<br/>(18,090,386 B) | ~19 MB | 303 文件 + 6 软链 | 压缩 **-46.3%** / 解压 **-54.7%** |
| ④ **`ekho-board-zh-en.tar.gz`（当前主推）** | **板上普通话 + 英语最小包**（在 ③ 基础上再裁粤语/方言词表/多余字母大音频/原始词表） | **3.95 MB**<br/>(4,139,774 B) | **7.07 MB**<br/>(7,418,601 B) | **~8 MB** | **288 文件 + 6 软链** | **压缩 -81.2% / 解压 -81.4%** |

> [!TIP]
> **汇报重点数据**：当前主推包 `ekho-board-zh-en.tar.gz` 压缩体积压至 **3.95 MB**（适合 OTA/U 盘快速下发），解压部署后净大小 **7.07 MB**（板上 `du` 约 **8 MB**），不到 `/app` 可用空间的 1/3，且相比初始全量运行包**缩减了 81.4%（净省 30.98 MB）**。

---

### 4.2 从 38.06 MB 压到 7.07 MB 的精确瘦身拆解

```mermaid
flowchart TD
    S0["① 初始全量运行包 ekho-v3s-runtime：解压 38.06 MB / 压缩 21.03 MB"]
    S1["裁 eSpeak 113 个非英词典（-16.65 MB）+ strip 剥离 bin（-4.16 MB）+ 加 pe20_amp（+5.4 KB）"]
    S2["③ 板上全方言包 ekho-board：解压 17.25 MB / 压缩 11.30 MB（累计 -54.7%）"]
    S3["裁粤语全套（-6.14 MB）+ 裁 a-z_uk/us（-1.80 MB）+ 裁 zh_list*（-1.24 MB）+ 裁他语词表（-1.00 MB）"]
    S4["④ 当前主推中英包 ekho-board-zh-en：解压 7.07 MB / 压缩 3.95 MB / du ~8 MB（累计 -81.4%）"]

    S0 --> S1 --> S2 --> S3 --> S4
```

**当前 7.07 MB 的内部占比结构**：

```text
share/ekho-data      ████████████████████████  3.36 MB (47.4%)  ← 普通话声库 + 词典 + 字母
bin                  ███████████████           2.15 MB (30.3%)  ← ekho + tts_demo (双份静态库)
share/espeak-ng-data ██████                    0.87 MB (12.3%)  ← 音素核心 + 英语词典
lib                  █████                     0.70 MB ( 9.9%)  ← 3 个核心动态库
```

---

### 4.3 为什么净字节 7.07 MB，板上 `du` 显示约 8 MB？

在会上若有人问“为什么明细加起来是 7.07 MB，而板子上 `du -sh /app/ekho` 看到是 8.x MB”，原因非常明确：
- `share/espeak-ng-data/lang/`（141 个文件，总计仅 14.9 KB，平均 108 字节/文件）和 `voices/`（104 个文件，总计仅 50.1 KB，平均 493 字节/文件）共计 **245 个超小文本文件**。
- 在 Linux 常见 4 KB 块大小文件系统上，每个非空小文件至少占用 1 个 4 KB 数据块，这 245 个文件虽然净内容只有 ~65 KB，但实际磁盘块占用接近 **~980 KB（~0.96 MB）**，从而使 `du -sh` 结果从 7.07 MB 变为约 **8.0～8.2 MB**。

---

### 4.4 量产阶段进一步瘦身空间评估（可压至 ~4.5–5.5 MB）

当前 `ekho-board-zh-en.tar.gz` 为了便于开发与测试验收，故意保留了 `tts_demo`、`espeak-ng` CLI，且 Ekho 本体沿用官方验证的 `-O0` 编译参数。**若量产阶段 Flash 空间更紧张，还有四项零功能损失的二次瘦身抓手**：

| 优化项 | 预计可再省空间 | 实施前提与风险 |
|---|---:|---|
| 1. 移除板端演示程序 `tts_demo` 与诊断工具 `espeak-ng` | **-1.07 MB** | 仅发布生产必需的 `ekho`（或业务单一进程），零风险 |
| 2. 业务进程合并调用（不重复携带两份 `libekho.a` 代码） | **最多再省 ~1.08 MB** | 避免 `ekho` CLI 和业务程序各自静态链接一份 `libekho.a`（需同步评估 GPL 合规，见 6.1 节） |
| 3. Ekho 编译参数从 `-O0` 切为 `-Os`（验证后启用） | **预计可缩减 `ekho` 二进制 30%～45%（约 -0.35～0.5 MB）** | 需对切 `-Os` 后的版本重跑中英合成与长稳回归测试 |
| 4. 清理 `espeak-ng-data/lang/` 和 `voices/` 中非英语小文件 | **净大小 -60 KB，板上 `du` 块占用实省 ~0.9 MB** | 仅保留 `lang/gmw/en*` 与默认英语 voice，实机验证 `espeak_Initialize` 与英文合成通过即可 |

> **瘦身极限预期**：纯生产单二进制中英文部署包，板上实际 `du` 占用可进一步压缩至 **~4.5–5.5 MB**（压缩包 **~3.0 MB 以内**）。

---

## 五、端到端完整构建、打包与板端验证流程

### 5.0 全流程总览图

```mermaid
flowchart TD
    subgraph HOST["开发机阶段（x86_64 Ubuntu，保持同一终端会话）"]
        H1["Step 1：配置目录、MI30x 交叉工具链与 v3s-toolchain.cmake"]
        H2["Step 2：下载 Sonic / libsndfile / eSpeak NG 固定版本源码"]
        H3["Step 3：用本机 x86 gcc 构建 eSpeak Host 版，生成词典 data"]
        H4["Step 4：交叉编译 Sonic → 暂存 stage"]
        H5["Step 5：隔离 pkg-config，交叉编译 libsndfile（留内置 GSM）→ stage"]
        H6["Step 6：修补 ucd.h，交叉编译 eSpeak（只编 bin）并复用 Step 3 词典 → stage"]
        H7["Step 7：下载并 SHA-256 校验 Ekho 9.0 + utfcpp，合入 2 个修复补丁"]
        H8["Step 8：交叉编译 Ekho 9.0（关 PulseAudio/soxr/mp3lame）→ stage"]
        H9["Step 9：交叉编译 tts_demo（链接 libekho.a）与 pe20_amp"]
        H10["Step 10：strip 剥离 + 裁剪词典/音库 → 打出 ekho-board-zh-en.tar.gz"]
        H1 --> H2 --> H3 --> H4 --> H5 --> H6 --> H7 --> H8 --> H9 --> H10
    end

    subgraph BOARD["板端阶段（MI30x / 全志 V3s Shell）"]
        B1["Step 11：经 U 盘拷入，解压到 /app/ekho（检查剩余空间）"]
        B2["Step 12：配置 4 个环境变量，生成中文/英文/混排 WAV"]
        B3["Step 13：amixer 开通路 + pe20_amp 1 开功放 + aplay -D plughw:0,0 试听"]
        B4["Step 14：验证语速/音高参数、文本文件输入与 tts_demo API"]
        B1 --> B2 --> B3 --> B4
    end

    H10 -->|U 盘拷贝 ekho-board-zh-en.tar.gz| B1
```

> [!WARNING]
> **操作总则**：Step 1 到 Step 10 务必在开发机的**同一个终端窗口**中顺序执行，切勿中途关闭终端（否则路径变量丢失）。每一步均附有**验收判据**，确认通过后再进入下一步。

---

### 5.1 开发机环境与交叉工具链配置（Step 1）

**宿主机前置软件**（Ubuntu / Debian）：
```bash
sudo apt update
sudo apt install -y build-essential cmake pkg-config curl xz-utils patch
```

**已验证环境规格**：
- 构建主机：x86_64 Linux（Ubuntu 20.04）
- 目标工具链：`/usr/local/comtom_toolchain/mi30x/mi30_toolchain`（`Linaro GCC 7.5-2019.12`，`arm-linux-gnueabihf`，ARMv7-A / `vfpv3-d16` / `hard-float` / `thumb`）

**1) 初始化工作目录与编译器变量**

```bash
cd /path/to/ekho-mi30x          # 替换为你的实际工作目录
PKG_DIR="$PWD/tutorial"
WORK="$PWD"
SRC="$WORK/src"
BUILD="$WORK/build"
STAGE="$WORK/stage"
PREFIX=/opt/ekho                # 逻辑安装前缀，通过 DESTDIR 暂存到 $STAGE，不会污染宿主机 /opt
mkdir -p "$SRC" "$BUILD" "$STAGE"

TC=/usr/local/comtom_toolchain/mi30x/mi30_toolchain
TARGET_CC=$TC/bin/arm-linux-gnueabihf-gcc
TARGET_CXX=$TC/bin/arm-linux-gnueabihf-g++
TARGET_AR=$TC/bin/arm-linux-gnueabihf-ar
TARGET_RANLIB=$TC/bin/arm-linux-gnueabihf-ranlib
SDK_SYSROOT=$TC/arm-linux-gnueabihf/libc
TARGET_CFLAGS="-Os"

"$TARGET_CC" -dumpmachine
"$TARGET_CC" -print-sysroot
```

**验收判据**：
- `-dumpmachine` 输出 `arm-linux-gnueabihf`；
- `-print-sysroot` 输出 `/usr/local/comtom_toolchain/mi30x/mi30_toolchain/arm-linux-gnueabihf/libc`。

**2) 生成 CMake 交叉编译工具链文件 `v3s-toolchain.cmake`**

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
set(CMAKE_C_FLAGS_INIT "$TARGET_CFLAGS")
set(CMAKE_CXX_FLAGS_INIT "$TARGET_CFLAGS")
EOF
```

> **原理说明**：`CMAKE_FIND_ROOT_PATH_MODE_LIBRARY/INCLUDE/PACKAGE` 全部设为 `ONLY`，防止 CMake 误搜宿主机 `/usr/include` 或 `/usr/lib/x86_64-linux-gnu`；`CMAKE_SYSROOT` 始终指向 SDK sysroot，`STAGE` 仅作增量暂存根目录。

---

### 5.2 下载基础依赖源码（Step 2）

由于内网/开发机直连 `github.com:443` 容易超时，推荐通过发布包地址 `codeload.github.com` 拉取固定 Tag（网络通畅时也可等价使用 `git clone --depth 1 --branch <tag>`）：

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

**验收判据**：依次打印 `sonic_ok`、`sndfile_ok`、`espeak_ok`。

---

### 5.3 在开发机（x86）上生成 eSpeak NG 词典数据（Step 3）

**为什么必须单独编一版 Host 工具？**
eSpeak NG 的音素表（`phondata`）与语言词典（`en_dict` 等）不是源码里自带的现成二进制，必须在编译期**运行编译出来的 `espeak-ng` 工具**来生成。如果直接用 ARM 编译器构建 `data` 目标，x86 宿主机运行 ARM 可执行文件会立刻报 `Exec format error`。此外，eSpeak 1.52.0 尚未提供新版 master 的 `ESPEAK_NATIVE_BUILD_DIR` 选项，因此采用**“Host 编词典 → ARM 编程序后拷入复用”**的两段式方案。

> 若当前终端曾导出过交叉编译 `CC/CXX/CFLAGS/CXXFLAGS/LDFLAGS`，请先执行 `unset CC CXX CFLAGS CXXFLAGS LDFLAGS`。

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

> **关键参数避坑**：即使 `USE_LIBSONIC=OFF`，1.52.0 的 `cmake/deps.cmake` 仍可能尝试联网拉取 Sonic 源码，传入 `-DFETCHCONTENT_SOURCE_DIR_SONIC-GIT="$SRC/sonic"` 可强制指向本地源码，避免构建中断。词典生成工具用 `--parallel 1` 防止并发竞争。

**验收判据**：打印 `phondata_ok` 和 `en_dict_ok`。

---

### 5.4 交叉编译三大动态依赖库（Step 4～6）

#### Step 4：交叉编译 Sonic 共享库

只构建 `libsonic.so.0.2.0` 目标并手工暂存，避免老版 `Makefile` 的 `make install` 额外要求命令行程序或静态库：

```bash
make -C "$SRC/sonic" \
  CC="$TARGET_CC" AR="$TARGET_AR" \
  CFLAGS="$TARGET_CFLAGS --sysroot=$SDK_SYSROOT -fPIC -pthread" \
  libsonic.so.0.2.0

mkdir -p "$STAGE$PREFIX/lib" "$STAGE$PREFIX/include"
cp -a "$SRC/sonic"/libsonic.so* "$STAGE$PREFIX/lib/"
install -m 644 "$SRC/sonic/sonic.h" "$STAGE$PREFIX/include/sonic.h"
file "$STAGE$PREFIX/lib/libsonic.so.0.2.0"
```

**验收判据**：`file` 输出包含 `ELF 32-bit LSB shared object, ARM`。

#### Step 5：隔离 `pkg-config` 并交叉编译 libsndfile

关闭 FLAC/Vorbis/Opus（`ENABLE_EXTERNAL_LIBS=OFF`）及 MPEG（`ENABLE_MPEG=OFF`），**保留内置 WAV 与 GSM 6.10 解码**（`pinyin.voice` 必需）：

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

**验收判据**：`file` 输出 `ELF 32-bit LSB shared object, ARM`。

#### Step 6：交叉编译 eSpeak NG（复用 Step 3 词典）

eSpeak NG 1.52.0 存在一个小缺陷：`espeak-ng-bin` 命令行目标漏配了 `ucd-tools/src/include` 路径，在 MI30x 配套老版本 libc 环境下会报缺少 `ucd.h`。先用 `sed` 幂等补齐一行，再**仅构建 `espeak-ng-bin`**（严禁构建 `all` 或 `data`），随后拷贝 Step 3 的 `espeak-ng-data` 并执行 `cmake --install`（不走 `cmake --build --target install`，防止触发重编 `data`）：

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
file "$STAGE$PREFIX/bin/espeak-ng" "$STAGE$PREFIX/lib/libespeak-ng.so.1.52.0"
test -f "$STAGE$PREFIX/share/espeak-ng-data/phondata" && echo espeak_data_ok
```

**验收判据**：两个 `file` 均显示 32-bit ARM，且打印 `espeak_data_ok`。

---

### 5.5 获取 Ekho 9.0、校验、打补丁与交叉编译（Step 7～8）

#### Step 7：下载并校验 Ekho 9.0、utfcpp，应用 2 个补丁

```bash
# 下载 Ekho 9.0（如本地已有缓存包可直接 cp 到 $SRC/ekho-9.0.tar.xz）
curl -fL --retry 5 --retry-delay 2 --connect-timeout 15 --max-time 600 \
  -o "$SRC/ekho-9.0.tar.xz" \
  'https://sourceforge.net/projects/e-guidedog/files/Ekho/9.0/ekho-9.0.tar.xz/download'

# 严格 SHA-256 校验，防止 SourceForge 跳转返回 HTML 页面
printf '%s  %s\n' \
  'fd8ef0c31c48142442a8d02c20cc5cf20ad4fc148ff7ea411ff82e865efa8c13' \
  "$SRC/ekho-9.0.tar.xz" | sha256sum -c -
tar -xJf "$SRC/ekho-9.0.tar.xz" -C "$SRC"

# 下载 UTF-8 头文件库
curl -fL --retry 5 --retry-delay 2 --connect-timeout 15 --max-time 120 \
  -o "$SRC/utfcpp.tar.gz" \
  'https://codeload.github.com/nemtrif/utfcpp/tar.gz/refs/tags/v3.2.5'
rm -rf "$SRC/utfcpp"
tar -xzf "$SRC/utfcpp.tar.gz" -C "$SRC"
mv "$SRC/utfcpp-3.2.5" "$SRC/utfcpp"

# 核验关键文件
test -f "$SRC/utfcpp/source/utf8.h" && echo utf8_ok
stat -c '%n %s' \
  "$SRC/ekho-9.0/ekho-data/pinyin.voice" \
  "$SRC/ekho-9.0/ekho-data/pinyin.index" \
  "$SRC/ekho-9.0/ekho-data/zh.dict"
```

**音库三件套精确字节核对**：
- `pinyin.voice`：`2426996` 字节（2.31 MB）
- `pinyin.index`：`16285` 字节
- `zh.dict`：`703508` 字节

**先预演再应用两个补丁**（第一个补丁提示 `offset -2 lines` 属正常现象）：

```bash
patch --dry-run -d "$SRC/ekho-9.0" -p1 < "$PKG_DIR/patches/ekho9-fd-lifetime.patch"
patch --dry-run -d "$SRC/ekho-9.0" -p1 < "$PKG_DIR/patches/ekho9-pcm-array-delete.patch"

patch -d "$SRC/ekho-9.0" -p1 < "$PKG_DIR/patches/ekho9-fd-lifetime.patch"
patch -d "$SRC/ekho-9.0" -p1 < "$PKG_DIR/patches/ekho9-pcm-array-delete.patch"
```

#### Step 8：交叉编译 Ekho 9.0

> [!CAUTION]
> **重大避坑**：绝对**不要**在 `./configure` 中添加 `--disable-festival`、`--disable-flite` 或 `--disable-speechd`！Ekho 9.0 的 `configure.ac` 对部分 `AC_ARG_ENABLE` 处理存在缺陷，只要传入 `--disable-*` 仍会落入“用户提供了该开关”的启用分支。**什么都不传，默认即为关闭。**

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

**验收判据**：
- `grep` 输出的三行必须全部为 `/* #undef ... */`；
- `file` 输出 `ELF 32-bit LSB executable, ARM`，动态解释器为 `/lib/ld-linux-armhf.so.3`；
- 此时 `$STAGE/opt/ekho` 已装入完整构建树（约 38～40 MB），接下来进入示例编译与裁剪打包。

---

### 5.6 编译业务示例与功放控制程序（Step 9）

Ekho 9.0 的 `Makefile.am` 将 `libekho.a` 声明为 `noinst_LIBRARIES`，因此 `make install` 不会安装 `libekho.a`，也不会编译 `libekho.so`。自研 C++ 程序直接链接编译目录 `$SRC/ekho-9.0/libekho.a` 与生成好的 `config.h`。

```bash
cd "$WORK"

# 1) 编译 C++ API 示例程序 tts_demo（固定普通话 + saveWav + 帧有效性校验，拒绝覆盖已有文件）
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

# 2) 编译 MI30 板载 PE20 功放控制程序 pe20_amp（通过 /dev/sunxi_gpio 控制 group=4, bits=20）
"$TARGET_CC" --sysroot="$SDK_SYSROOT" -O2 \
  -o "$WORK/pe20_amp" "$WORK/pe20_amp.c"
file "$WORK/pe20_amp"
```

**验收判据**：两个 `file` 均显示 `ELF 32-bit LSB executable, ARM`。

---

### 5.7 裁剪、剥离与打板端部署包（Step 10）

此步骤从 `$STAGE` 中按需挑出“普通话 + 英语”运行最小集合，对 `bin/*` 做符号剥离，删除除 `en_dict` 外的 113 个 eSpeak 语言词典，保留动态库软链接，打包为 `ekho-board-zh-en.tar.gz`（不改动 `$STAGE` 中的全量调试产物）：

```bash
BOARD="$WORK/board-root"
rm -rf "$BOARD"
mkdir -p "$BOARD/ekho/bin" "$BOARD/ekho/lib" \
  "$BOARD/ekho/share/ekho-data/alphabet" \
  "$BOARD/ekho/share/ekho-data/pinyin"

# 1) 拷贝可执行程序并剥离调试符号（6.30 MB -> 2.15 MB）
install -m755 "$STAGE$PREFIX/bin/ekho" "$BOARD/ekho/bin/ekho"
install -m755 "$STAGE$PREFIX/bin/espeak-ng" "$BOARD/ekho/bin/espeak-ng"
install -m755 "$BUILD/tts_demo" "$BOARD/ekho/bin/tts_demo"
install -m755 "$WORK/pe20_amp" "$BOARD/ekho/bin/pe20_amp"
"$TC/bin/arm-linux-gnueabihf-strip" --strip-unneeded "$BOARD/ekho/bin/"*

# 2) 拷贝三大动态库及符号链接（0.70 MB）
cp -a "$STAGE$PREFIX/lib"/lib*.so* "$BOARD/ekho/lib/"

# 3) 仅拷贝普通话运行所需最小数据（3.36 MB）
DATA="$STAGE$PREFIX/share/ekho-data"
install -m644 "$DATA/pinyin.voice" "$DATA/pinyin.index" "$DATA/zh.dict" \
  "$BOARD/ekho/share/ekho-data/"
install -m644 "$DATA/pinyin/COPYING-mandarin-yali" \
  "$BOARD/ekho/share/ekho-data/pinyin/"
install -m644 "$DATA"/alphabet/[a-z].wav \
  "$BOARD/ekho/share/ekho-data/alphabet/"

# 4) 拷贝 eSpeak 数据并裁掉除 en_dict 外的 113 个语言词典（17.52 MB -> 0.87 MB）
cp -a "$STAGE$PREFIX/share/espeak-ng-data" "$BOARD/ekho/share/"
find "$BOARD/ekho/share/espeak-ng-data" -name '*_dict' ! -name 'en_dict' -delete

# 5) 统计体积并打包
du -sh "$BOARD/ekho" "$BOARD/ekho/bin" "$BOARD/ekho/lib" "$BOARD/ekho/share/"*
tar -C "$BOARD" -czf "$WORK/ekho-board-zh-en.tar.gz" ekho
ls -lh "$WORK/ekho-board-zh-en.tar.gz"
file "$BOARD/ekho/bin/ekho"
```

**验收判据**：
- `du -sh "$BOARD/ekho"` 约 `8.xM`（净字节 7.07 MB）；
- `ekho-board-zh-en.tar.gz` 约 `4.0M`（精确 3.95 MB / 4,139,774 B）；
- `file` 显示 32 位 ARM 可执行文件。

> **如需粤语版本（`ekho-board.tar.gz`）**：将上述第 3 步替换为整目录 `cp -a "$DATA" "$BOARD/ekho/share/"`，打出的包压缩约 11.30 MB、解压约 17.25 MB（`du` 约 19 MB），安装前需确认 `/app` 至少有 ~25 MB 可用空间。

将 `ekho-board-zh-en.tar.gz` 拷到 U 盘根目录，至此**开发机侧全部完成**。

---

### 5.8 板端部署、环境变量与实机出声验证（Step 11～14）

以下命令均在 **MI30x 板子 Shell** 中执行（假设 U 盘自动挂载于 `/mnt/nandcard`）。

#### Step 11：安装到 `/app/ekho`

不要解压到 `/`、`/tmp` 或 U 盘自身目录（VFAT 不支持 `.so` 符号链接）：

```sh
df -h / /app /tmp /mnt/nandcard
ls -lh /mnt/nandcard/ekho-board-zh-en.tar.gz
rm -rf /app/ekho
tar -xzf /mnt/nandcard/ekho-board-zh-en.tar.gz -C /app
ls -l /app/ekho/bin
du -sh /app/ekho
```

**验收判据**：`/app` 解压后剩余空间充裕（>10 MB），`/app/ekho/bin` 下包含 `ekho`、`espeak-ng`、`tts_demo`、`pe20_amp`，`du` 约 `8.xM`。确认后**即可拔掉 U 盘**，后续完全脱离 U 盘运行。

#### Step 12：配置四个环境变量并离线合成三类 WAV

每次新开板端 Shell（或在业务启动脚本中）均需设置这四个变量。注意最后两个路径的**目录层级差异**：
- `EKHO_DATA_PATH` → 精确指到 **`ekho-data` 这一层**；
- `ESPEAK_DATA_PATH` → 指到上一级 **`share`**（eSpeak NG 1.52.0 自动向下拼 `espeak-ng-data`）。

```sh
export PATH=/app/ekho/bin:$PATH
export LD_LIBRARY_PATH=/app/ekho/lib
export EKHO_DATA_PATH=/app/ekho/share/ekho-data
export ESPEAK_DATA_PATH=/app/ekho/share

ekho -h
ekho -v Mandarin -t wav -o /app/zh.wav "设备已经启动，请连接网络。"
ekho -v English  -t wav -o /app/en.wav "The device is ready. Please connect to the network."
ekho -v Mandarin -t wav -o /app/mix.wav "WiFi 连接成功。The device is ready."
ls -lh /app/zh.wav /app/en.wav /app/mix.wav
```

**验收判据**：`ekho -h` 打印 `Version: 9.0`；三个 `.wav` 文件均为非零大小（通常几十 KB）。

#### Step 13：打开声卡通路与 PE20 功放，实机试听

```sh
# 打开 0 号声卡播放通路
amixer sset 'Headphone' 100% unmute
amixer sset 'DAC' on
amixer sset 'Headphone Source' Mixer

# 打开功放 → 依次播放 → 播完关闭功放（防底噪与待机功耗）
pe20_amp 1
aplay -D plughw:0,0 /app/zh.wav
aplay -D plughw:0,0 /app/en.wav
aplay -D plughw:0,0 /app/mix.wav
pe20_amp 0
```

**验收判据**：
- `pe20_amp 1` 打印 `PE20 level 1`；
- `aplay` 输出 `Signed 16 bit Little Endian, Rate 22050 Hz, Mono`；
- 喇叭清晰播报中文、英文及中英混排三句话。

#### Step 14：语速/音高参数、文本文件输入与 C++ 示例验证

```sh
# 语速 (+30% / -20%) 与音高 (+10%) 调节
ekho -v Mandarin -s 30  -p 10 -t wav -o /app/fast.wav "当前温度二十五点六度。"
ekho -v Mandarin -s -20       -t wav -o /app/slow.wav "当前温度二十五点六度。"

# 从 UTF-8 文本文件读取合成
printf '%s\n' '设备已经启动，请连接网络。' > /app/say.txt
ekho -v Mandarin -f /app/say.txt -t wav -o /app/from-file.wav

# C++ API 示例程序验证（输出路径不能已存在）
rm -f /app/ekho-api-test.wav
tts_demo "设备已启动。The device is ready." /app/ekho-api-test.wav
```

**常用 `ekho` CLI 参数速查**：

| 参数 | 含义 | 有效取值 / 备注 |
|---|---|---|
| `-v, --voice` | 音色选择（默认 `Mandarin`） | 当前最小包支持 `Mandarin`、`English` |
| `-t, --type` | 输出格式 | 仅用 `wav`（MP3/OGG 已关闭） |
| `-o, --output` | 输出文件路径 | 建议落在 `/app` 或外部可写盘，避开已满的 `/tmp` |
| `-f, --file` | 从文件读 UTF-8 文本 | `-` 表示标准输入 |
| `-s, --speed` | 中文语速增量（%） | `-50` ～ `300` |
| `--english-speed` | 英文语速增量（%） | `-50` ～ `150` |
| `-p, --pitch` | 音高增量（%） | `-100` ～ `100` |
| `-a, --volume` | 合成音量增量（%） | `-100` ～ `100` |
| `--samplerate` | 输出采样率 | 音库原生 22050 Hz，最低 8000 |
| `--channels` | 声道数 | `1`（默认）或 `2` |
| `-l, --symbol` | 仅打印拼音音标不合成 | 调试读音/多音字很有用 |

---

## 六、业务集成指引、合规提醒与下一步决策项

### 6.1 业务接入方式对比（CLI 进程调用 vs C++ 静态链接）

| 对比维度 | 方式 A：独立进程调用 `ekho` CLI（或封装独立守护进程） | 方式 B：业务程序直接静态链接 `libekho.a` |
|---|---|---|
| **开源合规风险（关键）** | **低（推荐）**：通过 `fork/exec` 或本地 IPC 与闭源主业务进程隔离，避免 GPLv2+/GPLv3+ 传染主程序 | **高**：静态链接 Ekho（GPLv2+）及链接 eSpeak NG（GPLv3+），若产品对外分发闭源固件存在 GPL 合规风险 |
| **故障隔离与稳定性** | **优**：每次调用或独立小进程崩溃/泄漏不会拖垮主控程序 | **中**：主进程需承担 Ekho 内部缓存、线程锁及内存风险 |
| **响应延迟** | 每次启停进程需重新加载 `zh.dict`（几百毫秒级）；可改由独立常驻 TTS 进程 + 管道/Socket 降低延迟 | 进程内常驻免重复加载，首字延迟最低 |
| **推荐接口与注意事项** | 通过参数传入文本（勿用 `system()` 拼接未转义用户输入，推荐 `execv` 或 `-f` 管道），输出 WAV 交给播放模块 | 串行调用 `setVoice("Mandarin")` + `saveWav()`；**勿用 `blockSpeak()`**（无 PulseAudio）、**勿用 `synth3()`**（整段音频驻留 RAM）、**勿用 `synth4()`**（面向 Android）；建议设置 `Audio::setTempDirectory()` 避开小 `/tmp` |

---

### 6.2 常见故障排查速查表

| 故障现象 | 根因定位与处理方法 |
|---|---|
| 下载 `ekho-9.0.tar.xz` 后 `sha256sum` 失败 | SourceForge 返回了 HTML 页面而非压缩包，删除后重新下载校验 |
| Step 3 生成词典报 `Exec format error` | 终端残留了 ARM `CC/CXX` 环境变量，执行 `unset CC CXX CFLAGS CXXFLAGS LDFLAGS` 后重跑 Step 3 |
| Step 6 编译 eSpeak 报找不到 `ucd.h` | 重新执行 Step 6 开头修补 `CMakeLists.txt` 的两行命令 |
| Step 8 配置 Ekho 报缺 sonic / sndfile / espeak | 检查 `src/ekho-9.0/config.log` 末尾真实链接报错，确认 Step 4/5/6 的 `file` 均为 32 位 ARM 且 `PKG_CONFIG_LIBDIR` 已隔离 |
| 板上执行 `ekho` 提示 `not found`（文件明明存在） | ELF 动态解释器 `/lib/ld-linux-armhf.so.3` 与板子 rootfs 不匹配，确认工具链与板子固件是否同源 |
| 报 `error while loading shared libraries` | 确认 4 个 `export` 已在当前 Shell 生效，且 `/app/ekho/lib` 保留了 `.so` 软链 |
| 中文合成失败 / 无声 | 核对 `EKHO_DATA_PATH=/app/ekho/share/ekho-data`，确认 `pinyin.voice`、`pinyin.index`、`zh.dict` 存在可读 |
| 英文不读或初始化失败 | 核对 `ESPEAK_DATA_PATH=/app/ekho/share`，并用 `espeak-ng -v en-us -w /app/en-check.wav "Hello"` 独立排除 |
| WAV 已生成但喇叭无声 | 先将 WAV 拷回电脑播放确认音频内容正常；再核查 `amixer` 三条通路命令与 `pe20_amp 1` 是否执行 |
| `aplay` 报 `Invalid argument` / 不支持采样率 | 音库为 22050 Hz，必须使用 `-D plughw:0,0` 而非 `hw:0,0` |
| 播报中报错 `Fail to create temparary file` | `/tmp` 内存盘已满或不可写，清理 `/tmp` 或通过 `Audio::setTempDirectory()` 重定向临时目录到 `/app` |

---

### 6.3 对外移交文件清单

- **只需在板子上部署运行**：仅移交 **`ekho-board-zh-en.tar.gz`（3.95 MB）** + 本文档第 5.8 节，从 Step 11 开始执行即可。
- **需要在其他开发机重新编译**：移交以下最小源码与说明集合（`src/`、`build/`、`stage/` 为中间产物，无需打包）：
  ```text
  docs/Ekho9.0-MI30x-方案汇报与详细流程.md
  docs/README.md
  tutorial/patches/ekho9-fd-lifetime.patch
  tutorial/patches/ekho9-pcm-array-delete.patch
  tutorial/tts_demo.cpp
  tutorial/licenses/Ekho-COPYING
  pe20_amp.c
  ```

---

### 6.4 建议会上拍板的 5 项后续决策

1. **语种范围确认**：是否确定产品仅需**普通话 + 英语**（锁定 3.95 MB 压缩 / ~8 MB 板上路线），还是需要预留**粤语**（需切换至 11.30 MB 压缩 / ~19 MB 板上路线）？
2. **听感验收拍板**：现场试听实机录制的普通话/英语/中英混排 WAV，确认拼接式音质是否满足当前产品提示音要求，或是否需要后续另行评估 Baker 音库 / 轻量神经网络 TTS。
3. **集成架构与开源合规拍板**：确认采用**独立进程调用（推荐，规避 GPL 传染且故障隔离）**还是静态链接集成；以及是否要封装成**轻量常驻 TTS 服务进程**（支持队列排队 + 功放自动启停 + ALSA 直出 PCM 免落地 WAV）。
4. **量产体积目标**：是否需要执行 4.4 节二次瘦身（去 `tts_demo`/`espeak-ng` CLI + 切 `-Os` + 清非英小文件），将板上占用进一步压至 **~4.5–5.5 MB**？
5. **压测与稳定性准入标准**：安排板上实测单句耗时、峰值内存 RSS、`/tmp` 临时路径重定向验证，以及连续数小时播报的内存/FD 监控基线。
