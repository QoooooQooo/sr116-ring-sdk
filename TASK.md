# 任务目标：SR116 智能戒指（LoraFit）BLE 协议逆向与本地控制原型

## 1. 最终交付物
在不依赖官方 `LoraFit` App 的前提下，逆向提取 SR116 智能戒指的蓝牙通信协议，并在当前项目目录下交付：
1. `docs/PROTOCOL.md`：经源码或抓包验证的完整 BLE 协议文档（含 UUID、包头/校验和格式、指令表、音频编码参数）。
2. `src/scan_ring.py`：扫描附近 SR116 戒指并导出完整 GATT 服务树的脚本（基于 Python `bleak`）。
3. `src/ring_controller.py`：本地控制与事件监听客户端（优先打通**长按/触摸录音音频流**、**单击/双击/三击事件与 HID 开关**，其次打通**电量/心率/血氧/加速度计**）。
4. `src/audio_decoder.py`：将戒指推送的压缩音频裸流解包并解码为 16kHz 单声道 `.wav` 文件，供后续接入本地 ASR。
5. `TASK_PROGRESS.md`：每完成一个阶段自动更新状态，便于中断后断点续跑。

---

## 2. 已知硬件与软件基线（切勿猜测修改）
- **设备型号**：SR116 智能戒指
- **主控芯片**：中科蓝讯 `AB2056D`（Bluetooth 5.4，1024K ROM，64KB + 8KB RAM）
- **扩展存储**：SPI Flash `64M`（64 Mbit = 8 MB，标称离线录音总时长 3 小时 → 音频必然经过低码率压缩，重点排查 Opus / ADPCM / SBC / LC3）
- **音频链路**：`MEMS LMA2718` 硅麦 + `NDP 12x` 音频处理
- **交互与传感器**：
  - 单点触摸：`AM-DF6D`（支持触摸录音、长按翻译、单击/双击刷短视频、三击遥控自拍）
  - 三轴加速度计：`SC7A20HTR`
  - 心率/血氧：`HRS3918H`（50Hz）
- **配套官方 App**：`LoraFit`（Android / iOS）

---

## 3. 约定目录结构
```text
.
├── TASK.md
├── TASK_PROGRESS.md
├── input/
│   ├── LoraFit.apk          # [人工提供] 官方安卓 APK（优先 Google Play 无加固版）
│   ├── nrf_scan.txt         # [可选，人工提供] nRF Connect 扫描导出的 GATT 列表
│   └── btsnoop_hci.log      # [可选，人工提供] 仅当静态分析受阻时提供的蓝牙抓包
├── work/
│   ├── apk_unzip/           # APK 解压目录（用于检查 .so 与资源）
│   ├── jadx_out/            # jadx 反编译源码目录
│   └── gatt_dump.json       # 真机扫描输出
├── docs/
│   └── PROTOCOL.md          # 最终协议文档
└── src/
    ├── scan_ring.py
    ├── ring_controller.py
    └── audio_decoder.py
```

---

## 4. 严格执行约束（防幻觉与止损红线）
- **严禁编造协议**：`PROTOCOL.md` 和代码中的每一个 UUID、命令字（Opcode）、校验和算法、音频解码参数，必须附带确切的反编译文件路径与类名/函数名证据；源码中找不到的字段明确标注 `[UNVERIFIED]`。
- **命中以下任一止损条件时立即停止并向用户报告，不要盲目硬猜**：
  - `input/LoraFit.apk` 不存在（如果存在 `.xapk`，先自动解压提取其中的主 `base.apk`）。
  - 检测到加固壳（例如 `classes.dex` 只有极少数 Stub 类，或 `lib/` 下存在 `libjiagu.so`、`libshell`、`libDexHelper.so`、`libexec.so` 等特征），提示用户改下 Google Play 国际版无壳 APK。
  - 核心蓝牙协议加密握手（AES/ECDH 等）或音频解码逻辑完全封死在去符号（stripped）的 `.so` 原生库中且无法从导出符号/字符串推断，此时停止静态分析并列出需要用户抓取的具体操作日志清单（用于 PacketLogger / `btsnoop_hci.log` 动态对照）。
- **禁止触碰 OTA / FOTA 刷写指令**：不要在任何测试脚本中调用固件升级、擦除 Flash 或写配置寄存器等高危指令，避免戒指变砖。

---

## 5. 分阶段执行步骤

### Phase 0：环境与输入检查
- 创建约定目录结构，初始化 `TASK_PROGRESS.md`。
- 检查本地工具链：`jadx`（若缺失且环境允许则尝试 `brew install jadx` 或提示安装）、`python3`、`unzip`、`strings`、`nm`/`objdump`、`ffmpeg`。
- 检查 `input/` 下的 APK 文件：
  - 若为 `.xapk` / `.apks`，自动解压提取主 APK 及所有含 `lib/` 的 split APK。
  - 解压 APK 到 `work/apk_unzip/`，列出 `lib/` 下全部 `.so` 文件，判断是否加壳。
- 更新 `TASK_PROGRESS.md`。

### Phase 1：反编译与原生库摸底
- 运行 `jadx -d work/jadx_out --deobf <apk_path>` 反编译（如 `--deobf` 耗时过长或内存不足，去掉 `--deobf` 并加 `JAVA_OPTS="-Xmx4G"` 重试）。
- 分析 `work/apk_unzip/lib/` 下的所有 `.so` 文件名与关键导出符号：
  - 重点识别音频编解码库（如 `opus`、`adpcm`、`lc3`、`speex`、`bluetrum`、`ab`、`ndp` 等）。
  - 重点识别蓝牙厂商 SDK（如中科蓝讯 BLE SDK、公版手环/戒指 SDK 包名）。
- 将初步摸底结果写入 `TASK_PROGRESS.md`。

### Phase 2：BLE 协议与音频链路深度提取（核心阶段）
在 `work/jadx_out/sources/` 中系统检索并梳理以下模块（按优先级排序）：
- **蓝牙通道与连接管理**
  - 搜索关键词：`BluetoothGatt`、`onCharacteristicChanged`、`writeCharacteristic`、`setCharacteristicNotification`、`00001812`、`6e40`、`UUID.fromString`。
  - 提取全部 Service UUID、Write/Notify Characteristic UUID，以及是否需要配对绑定、MTU 协商值、连接握手/鉴权包。
- **包帧结构与校验算法**
  - 提取发送（Tx）与接收（Rx）的完整帧格式（包头魔数、长度字段、Command ID、序号、Payload、CRC/Sum 校验逻辑）。
- **优先级 P0：实时语音流与离线录音协议**
  - 搜索关键词：`translate`、`record`、`voice`、`audio`、`opus`、`adpcm`、`pcm`、`mic`、`longPress`、`file`、`flash`。
  - 明确回答 4 个问题：
    1. 「长按翻译」时，App 是否需要下发“进入翻译/开启实时麦克风推流”指令？还是戒指主动推送？
    2. 音频流走哪个 Characteristic UUID（或是否走经典蓝牙 HFP/SPP）？
    3. BLE 音频分包是否有自定义包头（帧序号、有效长度、结束标志）？
    4. 解码所需参数（编码格式、采样率、位深、声道数、每帧字节数/时长）。
- **优先级 P1：触摸交互与 HID 控制**
  - 搜索关键词：`selfie`、`camera`、`video`、`tiktok`、`douyin`、`hid`、`click`、`touch`、`gesture`。
  - 查明单击/双击/三击是走标准 BLE HID（`0x1812`），还是走私有 Notify 事件；是否存在切换/关闭短视频 HID 模式的指令。
- **优先级 P2：健康传感器与基础状态**
  - 提取电量查询、时间同步、心率（`HRS3918H`）实时开关、血氧开关、三轴加速度计（`SC7A20HTR`）原始数据开关（如有）。

### Phase 3：输出协议规格书
将 Phase 2 的全部发现整理为 `docs/PROTOCOL.md`，必须包含：
- 完整 UUID 映射表
- 帧格式与校验和伪代码
- 按 P0 / P1 / P2 分类的指令十六进制示例表
- 音频流拆包与解码流程图
- 每一项对应的反编译源码路径索引，以及尚待真机验证的疑问点清单

### Phase 4：编写 Python 控制与解码原型
创建虚拟环境（或提供 `requirements.txt`：`bleak` 及必要解码依赖），编写：
- `src/scan_ring.py`：
  - 扫描周围 BLE 设备，高亮匹配 SR116 广播名或已提取 Service UUID 的设备。
  - 支持传入设备地址/名称自动连接，遍历并打印全部 Service、Characteristic、Descriptor 属性，保存至 `work/gatt_dump.json`。
- `src/audio_decoder.py`：
  - 严格按 `docs/PROTOCOL.md` 实现音频 BLE 分包重组与解码，输出标准 16kHz 16-bit Mono `.wav`。
  - 附带单元测试（使用合成/样本包验证解包逻辑无越界崩溃）。
- `src/ring_controller.py`：
  - 命令行交互工具（支持 `--scan`、`--info`、`--listen-events`、`--record-stream out.wav`、`--toggle-hid off`、`--hr` 等子命令，仅实现源码已证实的指令）。
  - 开启详细十六进制 Tx/Rx 日志（`--debug`），方便真机联调。

### Phase 5：停机交接真机测试
在没有实体蓝牙连接或完成代码编写后停止，向用户输出简明测试指引：
- 第一条要运行的命令（扫描并确认真机 GATT 与 APK 提取结果一致）。
- 针对 P0 音频流的真机验证命令与预期日志输出。
- 若出现协议不匹配，需要用户复制回传的具体 debug 日志片段。
