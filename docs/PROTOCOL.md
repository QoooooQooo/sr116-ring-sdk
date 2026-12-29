# SR116 智能戒指（LoraFit）BLE 通信协议规格书

> **分析样本**：`input/LoraFit.apk`（官方 `LoraFit 体验版 v1.1.23`，`versionCode=107`，来源：SR116 规格书官方二维码 `https://qr10.cn/DhV9tb` → `LoraFit-china-107-202611171157-1.1.23-c-release.apk`，无加固壳，4 个完整 `.dex`）  
> **硬件基线**：SR116 智能戒指（中科蓝讯 `AB2056D`、SPI Flash `64M`、`MEMS LMA2718` + `NDP 12x`、`AM-DF6D` 单点触摸、`SC7A20HTR` 三轴加速度计、`HRS3918H` 心率血氧）  
> **协议安全性结论**：BLE GATT 业务通道**无 AES/ECDH 加密握手**，明文二进制收发；核心音频压缩采用标准 **Raw Opus（16kHz / Mono / 40B 固定帧）**。

---

## 1. 协议架构与设备识别

`LoraFit` 客户端（`com/watchfun/bleManager/device2/CardManager2.java`、`defpackage/gf0.java`）内置**两套戒指协议栈**，连接发现 GATT 服务后按 Service UUID 自动分流（`defpackage/gf0.java:638-656`）：

| 协议分支 | 内部命名 | 源码实现 | GATT Service 特征 | 适用特征 |
| --- | --- | --- | --- | --- |
| **Type 1（主目标）** | `JIANYUN` / `JYRingDevice` | `defpackage/jb5.java` + `defpackage/ue5.java` | Service UUID 包含 `56FF` | 完整支持音频流、**短视频 HID 开关 (`0x003B/0x003C`)**、**拍照 HID 开关 (`0x0046/0x0047`)**、全套健康与按键指令（与 SR116 规格书功能高度吻合） |
| **Type 2（兼容分支）** | `JIETUO` / `JieTuoBLEProtocolManager` | `defpackage/ic5.java` + `defpackage/wb5.java` | Service UUID 包含 `6800` | 音频/按键/心跳/设备信息**复用 Type 1 的 `FE FC` 帧格式**；电量/时间/心率/血氧/计步/睡眠/闹钟/多运动改用 4 字节头 JieTuo 帧 |

> **广播识别特征**（`defpackage/mi0.java:22-28`、`defpackage/rf0.java:42-47, 545-570, 617-623`）：
> - **Type 1 (JianYun)**：BLE Manufacturer Specific Data 的 Company ID 为 `0x594A`（十进制 `22858`，LE 字节 `4A 59`）。当厂商数据长度 `>= 14` 字节时：
>   - `data[12] & 0x01 != 0`：`isSupportHid`
>   - `data[12] & 0x02 != 0`：`isSupportClassicBt`
>   - `data[13] & 0xFF`：`productType`
>   - 广播 VID 列表含 `0x5A35`（`23093`）。
> - **Type 2 (JieTuo)**：Manufacturer ID 为 `0x05D6`（十进制 `1494`），且厂商数据最后 2 字节为 `0x68 0x00`（`0x6800` = `26624`）。
> - **HID 广播检测**：广播 Service UUID 列表包含 `1812`（`com/watchfun/bleManager/utils/BleBluetoothUtil.java:69-86`）。
> - **广播设备名称前缀**：`[UNVERIFIED]`（`LoraFit` 扫描阶段不按设备名称硬编码过滤，仅过滤空名称并校验上述 Manufacturer ID；实际 SR116 广播名需用 `src/scan_ring.py` 真机确认）。

---

## 2. 完整 GATT UUID 映射表

> 注：源码中所有 Service/Characteristic 均通过**大小写不敏感子串匹配**定位（`iha.contains(uuid.toString(), shortHex, true)`），未硬编码 128-bit 私有基准 UUID，真机扫描后请以 `work/gatt_dump.json` 中的完整 128-bit UUID 为准。

| 角色 | 协议分支 | 短 UUID 匹配片段 | 常见标准/推测完整 UUID | 方向 / 属性 | 源码证据 |
| --- | --- | --- | --- | --- | --- |
| **主控制服务** | Type 1 (JianYun) | `56FF` | `000056ff-0000-1000-8000-00805f9b34fb` `[完整128-bit基址 UNVERIFIED]` | Service | `defpackage/ue5.java:22`, `defpackage/gf0.java:648`, `defpackage/jb5.java:1609` |
| **指令写入特征 (Tx)** | Type 1 (JianYun) | `33F3` | 属于 `56FF` 服务下含 `33F3` 的特征 | Write / Write No Resp | `defpackage/ue5.java:23`, `defpackage/jb5.java:1378-1380, 1613` |
| **通知上报特征 (Rx)** | Type 1 (JianYun) | `33F4` | 属于 `56FF` 服务下含 `33F4` 的特征 | Notify（写 CCCD `2902` = `0100`） | `defpackage/ue5.java:24`, `defpackage/jb5.java:1583, 1618`, `work/jadx_ue5/sources/defpackage/jb5.java:333` |
| **主控制服务** | Type 2 (JieTuo) | `6800` | 含 `6800` 的服务 `[完整128-bit基址 UNVERIFIED]` | Service | `defpackage/wb5.java:24`, `defpackage/gf0.java:651`, `defpackage/ic5.java:2355` |
| **指令写入特征 (Tx)** | Type 2 (JieTuo) | `6801` | 属于 `6800` 服务下含 `6801` 的特征 | Write / Write No Resp | `defpackage/wb5.java:25`, `defpackage/ic5.java:2359` |
| **通知上报特征 (Rx)** | Type 2 (JieTuo) | `6802` | 属于 `6800` 服务下含 `6802` 的特征 | Notify（写 CCCD `2902` = `0100`） | `defpackage/wb5.java:26`, `defpackage/ic5.java:2321, 2364` |
| **标准电池服务** | Type 1 / Type 2 | `180F` | `0000180f-0000-1000-8000-00805f9b34fb` | Service | `defpackage/jb5.java:1626`, `work/jadx_ue5/sources/defpackage/ic5.java:448` |
| **标准电池电量** | Type 1 / Type 2 | `2A19` | `00002a19-0000-1000-8000-00805f9b34fb` | Read / Notify（1 字节 0~100） | `defpackage/jf0.java:90`, `defpackage/jb5.java:1630`, `defpackage/ic5.java:2320` |
| **设备信息服务** | 通用 | `180A` | `0000180a-0000-1000-8000-00805f9b34fb` | Service | `defpackage/xe0.java:69` |
| **设备序列号** | 通用 | `2A25` | `00002a25-0000-1000-8000-00805f9b34fb` | Read | `defpackage/xe0.java:75`, `defpackage/jf0.java:101` |
| **HID 服务（系统层）** | 通用 | `1812` | `00001812-0000-1000-8000-00805f9b34fb` | OS HID（刷短视频/自拍/粘贴） | `com/watchfun/bleManager/utils/BleBluetoothUtil.java:79` |
| **CCCD 描述符** | 通用 | `2902` | `00002902-0000-1000-8000-00805f9b34fb` | Descriptor (`0x01 0x00`) | `defpackage/jb5.java:1300-1314` |
| **Dialog SUOTA（禁止触碰）** | OTA 依赖库 | `FEF5` | `0000fef5-0000-1000-8000-00805f9b34fb` | **禁止操作** | `com/dialog/otacore/config/OtaProfile.java:110` |

### 连接与初始化时序（已验证）
1. **建立 GATT 连接**，延迟 `200ms` 执行 `discoverServices()`（`defpackage/jf0.java:52, 171`）。
2. **MTU 协商**：服务发现成功后延迟 `100ms`，请求 **`MTU = 512`**（`defpackage/jf0.java:232, 258`）。在 macOS/Linux 上 `bleak` 会自动协商最大 MTU，用于单包传输多帧 40B Opus 音频。
3. **连接优先级**：Type 1 建议高吞吐间隔（Android 端调用 `requestConnectionPriority(CONNECTION_PRIORITY_HIGH)`，`CardManager2.java:465`）。
4. **开启 Notify**：使能 `33F4`（Type 1）或 `6802` + `2A19`（Type 2）通知，等待 `500ms`（`work/jadx_ue5/sources/defpackage/jb5.java:333-384`）。
5. **写入类型**：优先使用 `Write Without Response`（当特征属性包含 `0x04` 时），否则使用 `Write With Response`（`defpackage/jb5.java:1378-1380`）。发送队列节拍：Type 1 默认 `300ms`（确认支持录音存储后降至 `150ms`），Type 2 为 `100ms`/`150ms`。
6. **业务握手（非加密）**（`CardManager2.java:265-282`、`defpackage/jb5.java:1124, 2041-2048`）：
   - 同步时间 `setTime`（`0x0001`）
   - 下发 App 标识 `setAppInfo`（`0x001A`）
   - 查询设备信息 `getDeviceInfo`（`0x0025`）与功能位 `queryDeviceFeature`（`0x0037`）
   - **App 心跳保活**：每 **2000ms** 发送一次 `0x003E` 空负载包（`FE FC 3E 00 01 00 01 00 00 00`）。
7. **配对绑定要求**：私有 GATT 控制与音频流本身无配对强制校验；但若使用系统级 HID（刷短视频/拍照/粘贴），需在操作系统蓝牙设置中完成配对。

---

## 3. 帧格式与校验算法

### 3.1 帧格式 A：健云主帧（Type 1 全部指令 & Type 2 音频/按键/心跳/设备信息）
源码证据：`defpackage/ue5.java:241-253, 343-389`、`defpackage/wb5.java:776-788, 928-986`

- **字节序**：全字段 **Little-Endian（小端序）**
- **校验和 / CRC**：**无校验和字段**，接收端仅校验包头魔数 `0xFE 0xFC`（有符号 `short -770` = `0xFCFE` LE）以及总长度严格等于 `10 + data_length`。

```text
+--------+--------+--------+--------+--------+--------+--------+--------+--------+--------+------------------+
| Byte 0 | Byte 1 | Byte 2 | Byte 3 | Byte 4 | Byte 5 | Byte 6 | Byte 7 | Byte 8 | Byte 9 | Byte 10..10+L-1  |
+--------+--------+--------+--------+--------+--------+--------+--------+--------+--------+------------------+
|  0xFE  |  0xFC  |  cmd (uint16 LE)| total (u16 LE)  | current(u16 LE) | dataLen (u16 LE)|  payload (L B)   |
+--------+--------+--------+--------+--------+--------+--------+--------+--------+--------+------------------+
```

**编码/解码伪代码**：
```python
import struct

JY_HEADER = b"\xfe\xfc"  # struct.pack("<h", -770)

def build_jy_packet(cmd: int, payload: bytes = b"", total_packets: int = 1, current_packet: int = 1) -> bytes:
    return struct.pack("<2sHHHH", JY_HEADER, cmd, total_packets, current_packet, len(payload)) + payload

def parse_jy_packet(raw: bytes):
    if len(raw) < 10:
        raise ValueError("Packet shorter than 10 bytes")
    magic, cmd, total_pkts, cur_pkt, data_len = struct.unpack_from("<hHHHH", raw, 0)
    if magic != -770:  # 0xFE 0xFC
        raise ValueError(f"Invalid magic: {raw[:2].hex()}")
    if len(raw) != 10 + data_len:
        raise ValueError(f"Length mismatch: expected {10 + data_len}, got {len(raw)}")
    payload = raw[10:]
    return cmd, total_pkts, cur_pkt, payload
```

### 3.2 帧格式 B：杰拓专用帧（仅 Type 2 的健康/电量/时间/闹钟指令）
源码证据：`defpackage/wb5.java:791-803, 942-956`

```text
+--------+--------+--------+----------+------------------+
| Byte 0 | Byte 1 | Byte 2 |  Byte 3  | Byte 4..4+L-1    |
+--------+--------+--------+----------+------------------+
| frameLen(u16 LE)| cmd(u8)| child(u8)|  payload (L B)   |
+--------+--------+--------+----------+------------------+
```
- `frameLen = 4 + len(payload)`，接收端在 `raw[0:2] != FE FC` 时检查 `uint16_le(raw[0:2]) == len(raw)`。
- **无校验和字段**。

### 3.3 时间戳编码约定（重要）
源码证据：`com/watchfun/bleManager/utils/BleCommonUtils.java:21-36`、`defpackage/ue5.java:102-108, 226-232`
- **发送给戒指的设备时间戳**：`device_ts = int((utc_ms + local_tz_offset_ms) / 1000)`，即**将本地墙钟时间加上时区偏移后作为伪 UTC 秒数**，以 **6 字节 Little-Endian**（Type 1）或 **4 字节 Little-Endian**（Type 2）传输。
- **从戒指解析时间戳**：`utc_ts = device_ts - local_tz_offset_sec`。

---

## 4. 指令集详表（按 P0 / P1 / P2 分类）

> 以下所有示例均使用 **Type 1（`FE FC` 帧）**，除非明确标注 `[Type 2]`。

### 4.1 P0：实时语音流与离线录音协议

#### 核心四问直接结论
1. **「长按翻译」与「实时录音」如何触发推流？**
   - **戒指麦克风实时 BLE 推流（在线录音 / AI 对话）**：需要 App 主动下发 **`0x0030` (`controlAudioMode`)** 开启实时推流（`action=1` 进入在线录音推送 `0x0032`；`action=2` 进入 AI 对话推送 `0x0033`；`action=0` 停止推流）。证据：`defpackage/u00.java:345-358`、`DeviceRecordActivity.java:580`、`ChatAiLoraFitFragment.java:475`。
   - **主页「长按翻译」**：戒指长按/抬手时主动通过 `0x0028` 上报按下（`0x01`）/抬起（`0x02`）事件；官方 App 主页翻译在收到按下事件后默认调用手机 `AudioRecord`（或经典蓝牙 SCO 麦），抬手后发 `0x0029` 触发 HID 粘贴。**个人开发者可自由组合**：收到 `0x0028` 按下后直接下发 `0x0030 (action=1 或 2)` 即可拉起戒指自身麦克风实时 Opus 流！
   - **离线触摸录音**：戒指在离线/独立触摸录音时将 Opus 写入板载 64M SPI Flash，并通过 `0x002F` 上报 `audio_state = 0x10 / 0x30`（离线录音中）或 `0x40 / 0x50`（离线录音完成），随后 App 通过 `0x003D` → `0x0040` → `0x0034` → `0x0036` 状态机同步并清理 Flash 文件。
2. **音频流走哪个通道？**
   - 全部走 **BLE GATT Notify 特征**（Type 1: `56FF`/`33F4`；Type 2: `6800`/`6802`），**不走**经典蓝牙 SPP/HFP。
3. **BLE 音频分包是否有自定义包头？**
   - **有**：外层 10B `FE FC` 协议头（实时流 `totalPackets = 0`，离线同步 `totalPackets = N`，`currentPacket` 为包序号）+ Payload 前 **6B 小端设备时间戳** + 剩余 `N × 40B` 连续拼接的原始 Opus 帧（`defpackage/ue5.java:144-175`）。
4. **音频解码参数（100% 源码证实）**：
   - 编码：**Raw Opus 裸帧**（无 Ogg/长度前缀，直接送标准 `libopus` `opus_decode`）
   - 采样率：**16,000 Hz**
   - 声道数：**1（单声道 Mono）**
   - 输出 PCM：**16-bit Signed Little-Endian**
   - 帧规格：**每帧固定 40 字节 Opus → 解码 320 samples = 640 字节 PCM = 20 ms**（即 16 kbps CBR）。证据：`defpackage/z00.java:22, 55-92, 119`、`defpackage/fg2.java:58, 122, 201`。

#### P0 指令表

| Cmd (Hex / Dec) | 方向 | 名称 | Payload 格式 | 完整 Hex 示例 | 源码证据 |
| --- | --- | --- | --- | --- | --- |
| `0x002F` (47) | Tx | 查询音频状态 `queryAudioState` | `00 00` | `FE FC 2F 00 01 00 01 00 02 00 00 00` | `ue5.java:408-410` |
| `0x002F` (47) | Rx | 音频状态响应/主动上报 | `[audio_state(u8), ext_value(u8)]` | `FE FC 2F 00 01 00 01 00 02 00 01 00` | `ue5.java`(debug L2c7), `TestAudioSyncActivity.java:85-97` |
| `0x0030` (48) | Tx | 控制音频模式 `controlAudioMode` | `[action(u8), 0x00]`<br>`0`=停止, `1`=在线录音, `2`=AI对话 | 开启在线录音：<br>`FE FC 30 00 01 00 01 00 02 00 01 00`<br>开启 AI 对话：<br>`FE FC 30 00 01 00 01 00 02 00 02 00`<br>停止推流：<br>`FE FC 30 00 01 00 01 00 02 00 00 00` | `ue5.java:264-266`, `u00.java:345-358` |
| `0x0030` (48) | Rx | 模式控制响应 | `[action(u8), final_state(u8)]` | `FE FC 30 00 01 00 01 00 02 00 01 01` | `ue5.java`(debug L2a3), `jb5.java:1009-1026` |
| `0x0031` (49) | Tx | 暂停/恢复实时音频 `pauseOrResumeAudio` | `[action(u8), 0x00]`<br>`0`=暂停, `1`=恢复 | 暂停：`FE FC 31 00 01 00 01 00 02 00 00 00`<br>恢复：`FE FC 31 00 01 00 01 00 02 00 01 00` | `ue5.java:391-393`, `u00.java:319-343` |
| `0x0031` (49) | Rx | 暂停/恢复响应 | `[action(u8), final_state(u8)]` | `FE FC 31 00 01 00 01 00 02 00 00 02` | `ue5.java`(debug L2a3) |
| `0x0032` (50) | Rx | **在线录音实时音频流** `ONLINE_RECORDING` | `timestamp(6B LE) + N × OpusFrame(40B)`（`totalPackets=0`） | `FE FC 32 00 00 00 01 00 2E 00 <6B ts> <40B opus>` | `ue5.java:144-174`, `jb5.java:1027-1073` |
| `0x0033` (51) | Rx | **AI 对话实时音频流** `AI_DIALOG` | `timestamp(6B LE) + N × OpusFrame(40B)`（`totalPackets=0`） | `FE FC 33 00 00 00 01 00 2E 00 <6B ts> <40B opus>` | `ue5.java:144-174`, `jb5.java:1027-1073` |
| `0x003D` (61) | Tx | 查询离线录音文件数 | 空 | `FE FC 3D 00 01 00 01 00 00 00` | `ue5.java:421-423` |
| `0x003D` (61) | Rx | 离线录音文件数响应 | `[offline_file_count(u16 LE)]` | `FE FC 3D 00 01 00 01 00 02 00 02 00` | `ue5.java`(debug L172) |
| `0x0040` (64) | Tx | 停止残留离线传输 `stopOfflineRecordTransfer` | 空（首次拉取 `0x0034` 前先发并等待 1s） | `FE FC 40 00 01 00 01 00 00 00` | `ue5.java:575-577`, `jb5.java:1728-1747` |
| `0x0034` (52) | Tx | 请求拉取离线音频文件 `getOfflineAudioData` | 空 | `FE FC 34 00 01 00 01 00 00 00` | `ue5.java:298-300` |
| `0x0034` (52) | Rx | **离线录音音频分包** `OFFLINE_SYNC` | `timestamp(6B LE) + N × OpusFrame(40B)`（`totalPackets=Total`, `currentPacket=1..Total`） | `FE FC 34 00 64 00 01 00 56 00 <6B ts> <80B opus>` | `ue5.java:144-208` |
| `0x0035` (53) | Rx | 离线录音为空 | 空 | `FE FC 35 00 01 00 01 00 00 00` | `jb5.java:1074-1083`, `u00.java:201-207` |
| `0x0036` (54) | Rx | 单个离线文件传输完成 | `[remaining_file_count(u16 LE)]` | `FE FC 36 00 01 00 01 00 02 00 01 00` | `ue5.java`(debug L213), `u00.java:254-305` |
| `0x0036` (54) | Tx | 确认清除已同步离线文件 `clearOfflineAudioData` | `[remaining_file_count(u16 LE)]` | `FE FC 36 00 01 00 01 00 02 00 01 00` | `ue5.java:584-589`（注：仅在用户显式请求清理时发送，避免误删戒指内录音） |
| `0x003F` (63) | Tx | 强制停止戒指离线录音 `stopOfflineRecord` | 空 | `FE FC 3F 00 01 00 01 00 00 00` | `ue5.java:571-573` |
| `0x003E` (62) | Tx | App 保活心跳 `sendAppHeartbeat` | 空（每 2 秒发送一次） | `FE FC 3E 00 01 00 01 00 00 00` | `ue5.java:433-435`, `jb5.java:123, 1928` |

**`audio_state` 状态位定义**（`TestAudioSyncActivity.java:85-97`, `u00.java:11-15`, `jb5.java:40-43, 300-335`）：
- `0x00` (0)：空闲
- `0x01` (1)：在线录音中；`0x02` (2)：在线录音已暂停
- `0x04` (4)：AI 对话中；`0x08` (8)：AI 对话已暂停
- `0x10` (16) / `0x30` (48)：离线录音进行中
- `0x20` (32)：离线同步中
- `0x40` (64)：离线录音完成；`0x50` (80)：前一段离线录音完成且新一轮离线录音立即开始

#### 音频流拆包与解码流程图
```mermaid
flowchart LR
    A["BLE Notify (33F4 / 6802)"] --> B{"前 2B == FE FC?"}
    B -- 否 --> Z["丢弃 / 按 JieTuo 帧处理"]
    B -- 是 --> C["解析 10B 头: cmd, total, current, dataLen"]
    C --> D{"len == 10 + dataLen 且 cmd in {0x32, 0x33, 0x34}?"}
    D -- 否 --> E["路由至控制/传感器事件解析"]
    D -- 是 --> F["读取 Payload[0:6] 6B LE 设备时间戳"]
    F --> G["提取 Payload[6:] 原始 Opus 负载"]
    G --> H["按 40B 固定步长切片为 N 帧 Raw Opus"]
    H --> I["libopus Decoder (16000Hz, 1ch)"]
    I --> J["每帧输出 320 samples = 640B (16-bit LE PCM, 20ms)"]
    J --> K["写入标准 16kHz 16-bit Mono .wav"]
```

---

### 4.2 P1：触摸交互与 HID 控制

- **单击/双击/三击与 HID 机制结论**：
  - 戒指的**刷短视频（单击/双击滑屏）**和**遥控自拍（三击拍照）**通过 **标准 BLE HID (`0x1812`)** 直接向操作系统上报键盘/消费类控制 HID 报告（`BleBluetoothUtil.java:79`、`CardManager2.java:619-649, 746-764`）。
  - 戒指的**长按按下/抬起**事件通过私有 BLE Notify **`0x0028`** 上报。
  - 固件提供独立的私有 BLE 指令来**开启或彻底关闭短视频 HID 与自拍 HID**（避免在个人开发项目中误触刷屏/拍照）！

| Cmd (Hex / Dec) | 方向 | 名称 | Payload 格式 | 完整 Hex 示例 | 源码证据 |
| --- | --- | --- | --- | --- | --- |
| `0x0028` (40) | Rx | 触摸按键按下/抬起事件 | `[raw_event(u8)]`<br>`0x01` = 按下 (`button_event=1`)<br>`0x02` = 抬起 (`button_event=0`)<br>其他值 = 未知 (`-1`) | 按下：`FE FC 28 00 01 00 01 00 01 00 01`<br>抬起：`FE FC 28 00 01 00 01 00 01 00 02` | `ue5.java`(debug L53f), `wb5.java:371-376`, `jb5.java:901-915` |
| `0x003B` (59) | Tx/Rx | **设置短视频 HID 控制开关** `setShortVideoControl` | `[enabled(u8)]` (`0x01`=开, `0x00`=关) | 关闭：`FE FC 3B 00 01 00 01 00 01 00 00`<br>开启：`FE FC 3B 00 01 00 01 00 01 00 01` | `ue5.java:524-526`, `ShortVideoControlActivity.java:304` |
| `0x003C` (60) | Tx/Rx | 查询短视频 HID 开关状态 `queryShortVideoControl` | Tx: 空；Rx: `[value(u8)]` (`0x00`/`0x01`) | 查询：`FE FC 3C 00 01 00 01 00 00 00` | `ue5.java:425-427`, `ue5.java`(debug L189) |
| `0x0046` (70) | Tx/Rx | **设置遥控自拍 HID 控制开关** `setCameraControl` | `[enabled(u8)]` (`0x01`=开, `0x00`=关) | 关闭：`FE FC 46 00 01 00 01 00 01 00 00`<br>开启：`FE FC 46 00 01 00 01 00 01 00 01` | `ue5.java:520-522`, `ShortVideoControlActivity.java:309` |
| `0x0047` (71) | Tx/Rx | 查询遥控自拍 HID 开关状态 `queryCameraControl` | Tx: 空；Rx: `[value(u8)]` (`0x00`/`0x01`) | 查询：`FE FC 47 00 01 00 01 00 00 00` | `ue5.java:412-414`, `ue5.java`(debug Lb8) |
| `0x0029` (41) | Tx | 触发戒指发送 HID 粘贴键 `sendPaste` | `[0x01]` | `FE FC 29 00 01 00 01 00 01 00 01` | `ue5.java:438-440`, `HomeTempFragment.java:1910` |
| `0x000D` (13) | Tx | 辅助功能集合 `setAuxFunction` | 13 字节：`[liftWrist, vib, 0, 0, dnd, dndSH, dndSM, dndEH, dndEM, phoneRem, shortVideoCtrl, wearHand, brightness]` | 见 `ue5.java:492-509` | `ue5.java:492-509` |

> **关于私有双击/三击事件的说明 `[UNVERIFIED]`**：`CardManager2.java:473-482, 872` 中保留了 `if (i == 2) onDoubleClick()` 的上层分发代码，但底层 `ue5.java` 与 `wb5.java` 的 `0x0028` 解析仅将 `raw=1` 映射为 `1`（按下）、`raw=2` 映射为 `0`（抬起）、其余映射为 `-1`。真机若在 `0x0028` 上报 `0x03`/`0x04` 等额外字节或通过 HID 上报，请通过 `ring_controller.py --listen-events --debug` 实测抓包确认。

---

### 4.3 P2：健康传感器、基础信息与设备状态

| Cmd (Hex / Dec) | 方向 | 名称 | Payload 格式 | 完整 Hex 示例 | 源码证据 |
| --- | --- | --- | --- | --- | --- |
| `0x0001` (1) | Tx | 同步时间 `setTime` | `device_ts(6B LE) + 0x00` | `FE FC 01 00 01 00 01 00 07 00 <6B ts> 00` | `ue5.java:537-549` |
| `0x0001` (1) | Rx | 时间同步回复 | `year(u16 LE) + month + day + hour + min + sec` | `FE FC 01 00 01 00 01 00 07 00 EA 07 0C 1D 0A 1E 00` | `ue5.java`(debug L732) |
| `[Type 2] 0x01/0x00` | Tx | 杰拓时间同步 | `device_ts(4B LE) + tz_offset_min(i16 LE)` | `0A 00 01 00 <4B ts> E0 01` | `wb5.java:1171-1185` |
| `0x0004` (4) | Tx | 振动/LED 提示 `vibrateLED` | `[times(u8)]` | `FE FC 04 00 01 00 01 00 01 00 01` | `ue5.java:580-582` |
| `0x0006` (6) | Tx | 查询电量 `getBattery` | `00 00` | `FE FC 06 00 01 00 01 00 02 00 00 00` | `ue5.java:279-281` |
| `0x0006` (6) | Rx | 电量回复 | `[battery_percent(u8), charging(u8)]` | `FE FC 06 00 01 00 01 00 02 00 55 00` (85%, 未充电) | `ue5.java`(debug L70d) |
| `[Type 2] 0x05/0x01` | Tx/Rx | 杰拓查询电量 | Tx: 空；Rx: `[battery_percent(u8)]` | Tx: `04 00 05 01` | `wb5.java:511-518, 847-849` |
| `0x0025` (37) | Tx | 查询设备信息 `getDeviceInfo` | 空 | `FE FC 25 00 01 00 01 00 00 00` | `ue5.java:284-286` |
| `0x0025` (37) | Rx | 设备信息回复（12B） | `fw_ver(u16 LE) + mac(6B) + mfr_code/VID(u16 LE) + model/PID(u16 LE)` | `FE FC 25 00 01 00 01 00 0C 00 6A 00 41 42 A5 7A 79 A2 07 11 ...` | `ue5.java`(debug L300), `HeartRateBleTestActivity.java:145-169` |
| `0x0037` (55) | Tx | 查询功能支持项 `queryDeviceFeature` | `00 00` | `FE FC 37 00 01 00 01 00 02 00 00 00` | `ue5.java:417-419` |
| `0x0037` (55) | Rx | 功能位回复（2~4B） | `[remote_rec(u8), rec_storage(u8), classic_bt(u8)?, alarm(u8)?]` | `FE FC 37 00 01 00 01 00 04 00 01 01 00 01` | `ue5.java`(debug L1b1), `jb5.java:1097-1125` |
| `0x001A` (26) | Tx | 下发 App UUID `setAppInfo` | `0x00 + appId(12B)` | `FE FC 1A 00 01 00 01 00 0D 00 00 <12B>` | `ue5.java:462-468`, `SimpleDeviceId.java:25-46` |
| `0x0007` (7) | Tx | **开启实时心率** `openHeartRate` | 空 | `FE FC 07 00 01 00 01 00 00 00` | `ue5.java:338-340` |
| `0x0008` (8) | Tx | **关闭实时心率** `closeHeartRate` | 空 | `FE FC 08 00 01 00 01 00 00 00` | `ue5.java:260-262` |
| `0x000B` (11) | Rx | **实时心率上报** | `timestamp(6B LE) + heart_rate(u8)` | `FE FC 0B 00 01 00 01 00 07 00 29 FA 65 69 00 00 5F` (95 bpm) | `ue5.java`(debug L4e2), `HeartRateBleTestActivity.java:93-112` |
| `[Type 2] 0x20/0x02` | Tx | 杰拓开关心率 | `[0x00]` 开 / `[0x01]` 关 | 开：`05 00 20 02 00` / 关：`05 00 20 02 01` | `wb5.java:810-820, 915-925` |
| `0x001E` (30) | Tx | 自动心率监测设置 | `[startH, startM, endH, endM, enabled(0/1), interval_min]` | `FE FC 1E 00 01 00 01 00 06 00 00 00 17 3B 01 05` | `ue5.java:479-489`, `jb5.java:1958-1962` |
| `0x0017` (23) | Tx | **开关实时血氧** `openCloseSpo2` | `[0x01]` 开 / `[0x00]` 关 | 开：`FE FC 17 00 01 00 01 00 01 00 01`<br>关：`FE FC 17 00 01 00 01 00 01 00 00` | `ue5.java:328-330` |
| `0x0018` (24) | Rx | **实时血氧上报** | `timestamp(6B LE) + spo2(u8)` | `FE FC 18 00 01 00 01 00 07 00 <6B ts> 63` (99%) | `ue5.java`(debug L6c0), `HeartRateBleTestActivity.java:116-135` |
| `0x0019` (25) | Rx | 血氧测量结束通知 | 空 | `FE FC 19 00 01 00 01 00 00 00` | `jb5.java:531-538` |
| `[Type 2] 0x21/0x02` | Tx | 杰拓开关血氧 | `[0x00]` 开 / `[0x01]` 关 | 开：`05 00 21 02 00` / 关：`05 00 21 02 01` | `wb5.java:896-907` |
| `0x001D` (29) | Tx/Rx | 查询实时计步 `getStepInfo` | Tx: 空；Rx: `ts(6B) + steps(u32 LE) + calories(u16 LE) + distance(u16 LE)` | Tx: `FE FC 1D 00 01 00 01 00 00 00` | `ue5.java:318-320`, `ue5.java`(debug L561) |
| `0x0021` (33) | Tx/Rx | 历史计步（按天）`getStepCountInfo(day)` | Tx: `[day(u8)]`；Rx: 每条 16B (`ts(6B)+dur(u16)+steps(u32)+cal(u16)+dist(u16)`)，空回 `0x002A` | Tx(今天): `FE FC 21 00 01 00 01 00 01 00 00` | `ue5.java:313-315`, `ue5.java`(debug L44b) |
| `0x0022` (34) | Tx/Rx | 历史睡眠（按天）`getSleepData(day)` | Tx: `[day(u8)]`；Rx: 每条 8B (`ts(6B)+sleepQuality(u8)+moveIntensity(u8)`)，空回 `0x002B` | Tx(今天): `FE FC 22 00 01 00 01 00 01 00 00` | `ue5.java:303-305`, `ue5.java`(debug L3ee) |
| `0x0024` (36) | Tx/Rx | 历史健康记录（心率/血氧/体温） | Tx: `[day(u8)]`；Rx: 每条 14B (`ts(6B)+hr(u8)+spo2(u8)+temp_tenths(i16)+rsv(4B)`)，空回 `0x002D` | Tx(今天): `FE FC 24 00 01 00 01 00 01 00 00` | `ue5.java:289-291`, `ue5.java`(debug L35d) |
| `0x0014` (20) / `0x0015` (21) | Tx/Rx | 体温开关 / 体温上报 | Tx: `[0x01]`/`[0x00]`；Rx: `ts(6B) + temp_raw(i16 LE, /100.0℃)` + 5B | Tx: `FE FC 14 00 01 00 01 00 01 00 01` | `ue5.java:333-335`, `ue5.java`(debug L6e0) |
| `0x0026` (38) / `0x001B` (27) | Tx/Rx | 多运动模式开关 / 实时运动上报 | Tx: `[mode(u8)]`（`0`=停止）；Rx `0x1B`: 26B 运动实时遥测 | Tx: `FE FC 26 00 01 00 01 00 01 00 01` | `ue5.java:269-271`, `ue5.java`(debug L5a0) |
| `0x0042` (66) | Rx | 经典蓝牙地址上报 | `[android_req(u8), ios_req(u8), classic_mac(6B)]` | - | `ue5.java`(debug L10d), `jb5.java:1383-1403` |
| **三轴加速度计原始 XYZ** | - | **`[UNVERIFIED / 源码未提供]`** | 整个 APK 源码中无任何原始 G-Sensor (`SC7A20HTR`) 三轴流式读取指令；加速度计仅由固件内部用于计步与睡眠体动强度 | 无 | 全量检索 `ue5.java`/`wb5.java`/`com/watchfun` 确认 |

---

## 5. 高危指令红线（禁止调用）

以下指令已在源码中发现，**严禁在任何原型脚本中封装或调用**：
- **`0x0027` (`39`, `deviceOperation`)** / JieTuo `cmd=0x06`：包含重启、关机、**恢复出厂设置 (`FACTORY_RESET_REBOOT`)**（`CardManager2.java:173-176`, `ue5.java:274-276`）。
- **`0x0043` (`67`, `requestDeviceUnbind`)**：触发固件侧解绑清理（`ue5.java:429-431`）。
- **Dialog SUOTA 服务（`0000fef5-...`）及任何 FOTA 写 Flash 指令**：防止固件损坏变砖。
- **`0x0036` (`54`, `clearOfflineAudioData`)**：会删除戒指 SPI Flash 中已录制的离线音频文件，除非明确需要测试清理流程，否则拉取离线录音时默认**不自动发送**删除确认。

---

## 6. 反编译源码索引

| 模块 | 反编译文件路径 | 关键符号 / 行号 |
| --- | --- | --- |
| GATT 回调 & MTU=512 | `work/jadx_out/sources/defpackage/jf0.java` | `onCharacteristicChanged:68`, `requestMtu(512):258` |
| 服务分流 (Type 1 vs Type 2) | `work/jadx_out/sources/defpackage/gf0.java` | `checkService:638-656` |
| BLE 广播过滤与解析 | `work/jadx_out/sources/defpackage/mi0.java`<br>`work/jadx_out/sources/defpackage/rf0.java` | `mi0:23-28`, `rf0.isSupportedManufacturer:561`, `rf0.parseJyBroadcastInfo:617` |
| Type 1 协议封装与解析 | `work/jadx_out/sources/defpackage/ue5.java`<br>`work/jadx_ue5/sources/defpackage/ue5.java` | `p/q/r:22-24`, `parseAudioPacketData:144-209`, `buildPacket:241-253`, `parseCommandData`(bytecode L218-L1147) |
| Type 1 设备驱动 & 队列/心跳 | `work/jadx_out/sources/defpackage/jb5.java`<br>`work/jadx_ue5/sources/defpackage/jb5.java` | `delegateConnect:1594-1642`, `enableNotifications`(d.invokeSuspend), `onDataReceived:407-1185`, `sendAppHeartbeat:1910` |
| Type 2 协议与设备驱动 | `work/jadx_out/sources/defpackage/wb5.java`<br>`work/jadx_out/sources/defpackage/ic5.java` | `wb5:24-27, 253-611, 776-803, 928-986`, `ic5:2340-2377` |
| 业务聚合层 & HID 开关 | `work/jadx_out/sources/com/watchfun/bleManager/device2/CardManager2.java`<br>`work/jadx_out/sources/com/wq/lorafit/ui/mine/ShortVideoControlActivity.java` | `CardManager2:408-656, 1992-2017, 2402-2433`, `ShortVideoControlActivity:194-215, 291-317` |
| 音频会话状态机 | `work/jadx_out/sources/defpackage/u00.java`<br>`work/jadx_out/sources/com/wq/lorafit/audiosync/test/TestAudioSyncActivity.java` | `u00:119-375`, `TestAudioSyncActivity.describeAudioState:85-97` |
| Opus 解码参数 (16kHz/1ch/40B) | `work/jadx_out/sources/defpackage/z00.java`<br>`work/jadx_out/sources/defpackage/fg2.java`<br>`work/jadx_out/sources/com/book/studio/opus/OpusBridge.java` | `z00:22, 55-92, 119`, `fg2:58, 122, 201`, `OpusBridge:12-16` |
| 主页长按翻译 & 粘贴流程 | `work/jadx_out/sources/com/wq/lorafit/ui/home/HomeTempFragment.java` | `onRuntimeBtn:1831-1970` |
| 音频/心率/血氧单包样例 | `work/jadx_out/sources/com/wq/lorafit/ui/HeartRateBleTestActivity.java` | `onClick:92-170` |

---

## 7. 待真机验证清单 (`[UNVERIFIED]`)

1. **广播名与完整 128-bit UUID**：确认 SR116 真机广播名称、`56FF` vs `6800` 实际归属，以及 128-bit UUID 完整前缀/后缀。
2. **`33F4` 音频流写入与 MTU 行为**：确认 macOS CoreBluetooth 实际协商 MTU 值，以及开启 `0x0030` (`action=1` / `action=2`) 后每个 Notify 包携带的 Opus 帧数（预计 `N × 40B`，例如 MTU 247/512 下每包 4~6 帧）。
3. **心跳保活必要性**：验证不发 `0x003E` 时戒指是否会在数秒后自动中断实时音频推流（`ring_controller.py` 默认开启 2s 心跳，并支持 `--no-heartbeat` 对照测试）。
4. **单点触摸所有手势回包**：实测单击、双击、三击、长按、离线触摸录音时，`33F4` 是否推送 `0x0028`、`0x002F`（以及关闭短视频/拍照 HID 后按键是否仍上报 `0x0028`）。
5. **Opus 实际帧长与编码复杂度**：源码写死 `40B/帧 -> 640B PCM (16kHz/Mono/20ms)`，需真机录一段人声验证标准 `libopus` 解码无杂音、语速正常（若固件实际使用 VBR 或不同帧长，日志会立刻打印 `remainder != 0`）。
