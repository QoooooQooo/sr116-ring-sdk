# TASK_PROGRESS - SR116 智能戒指（LoraFit）BLE 协议分析

> 最后更新：2026-12-29 12:44 (+08:00)  
> 当前状态：**SR116 Python 协议原型 + 首版纯白底极简风 Flutter App Demo（`ringmind_app/`）全部建成并通过静态分析与 15/15 自动化测试，待用户真机安装与 SR116 联调**

---

## 阶段总览

| 阶段 | 内容 | 状态 | 核心结论与产物 |
| --- | --- | --- | --- |
| Phase 0 | 环境与输入检查 | ✅ 完成 | 独立下载 `jadx 1.5.7` 至 `work/tools/jadx/`；从 SR116 规格书官方二维码解析并下载 `input/LoraFit.apk`（v1.1.23, 128MB, 4 个完整 `.dex`，**无加固壳**） |
| Phase 1 | 反编译与原生库摸底 | ✅ 完成 | `jadx` 成功反编译 13,724 个类至 `work/jadx_out/`，并对跳过方法输出调试字节码至 `work/jadx_ue5/`；确认无私有蓝牙加密 `.so`，音频使用标准 `libopus.so` (`OpusBridge`) |
| Phase 2 | BLE 协议与音频链路深度提取 | ✅ 完成 | 完整提取 Type 1 健云（`56FF`/`33F3`/`33F4`）与 Type 2 杰拓（`6800`/`6801`/`6802`）两套协议、`FE FC` 无 CRC 帧格式、P0 实时/离线 40B Raw Opus（16kHz 单声道）、P1 触摸事件 `0x0028` 与短视频/拍照 HID 开关（`0x003B`/`0x0046`）、P2 心率/血氧/电量/计步指令 |
| Phase 3 | 输出协议规格书与产品 PRD | ✅ 完成 | 已交付 `docs/PROTOCOL.md` 与 `docs/PRD.md`（PRD v2.0 + Nano Banana 效果图） |
| Phase 4 | Python 协议原型 & Flutter App 首版 Demo | ✅ 完成 | Python 原型 5/5 单元测试通过；本机已安装 Flutter 3.50.4，交付完整 Flutter 工程 `ringmind_app/`（24 个源码文件 / 4 组测试），`flutter analyze` 0 issues，`flutter test` **15/15 全部通过** |
| Phase 5 | 停机交接 iPhone 17 Pro & SR116 真机联调 | ⏸️ 等待真机联调 | 已检测到本机无线连接的 `J’s iPhone`（iOS 26.7.1）与 Xcode 26.6，补装 CocoaPods 并用个人 Apple ID 签名即可直装真机 |

---

## 交付文件清单

- 任务规格：[TASK.md](./TASK.md)
- 协议文档：[docs/PROTOCOL.md](./docs/PROTOCOL.md)
- 协议编解码层：[src/protocol.py](./src/protocol.py)
- 蓝牙扫描与 GATT 导出：[src/scan_ring.py](./src/scan_ring.py)
- Opus 裸流重组与 WAV 解码：[src/audio_decoder.py](./src/audio_decoder.py)
- 戒指本地控制客户端：[src/ring_controller.py](./src/ring_controller.py)
- 单元测试：[tests/test_audio_decoder.py](./tests/test_audio_decoder.py)
- Python 依赖：[requirements.txt](./requirements.txt)（已预装至 `.venv/`）
- 反编译产物：`work/jadx_out/`、`work/jadx_ue5/`、`work/apk_unzip/`
- 本地反编译工具：`work/tools/jadx/bin/jadx`（1.5.7）

---

## Phase 1 & Phase 2 关键摸底记录

1. **APK 信息**：`LoraFit-china-107-202611171157-1.1.23-c-release.apk`（通过规格书二维码 `https://qr10.cn/DhV9tb` → `https://app.stwl-smart.com/?code=lorafit-beta` 获取），未加壳。
2. **原生库分析**：
   - `libopus.so`：标准 `libopus` + `com.book.studio.opus.OpusBridge`（`16000 Hz`, `1 ch`）。
   - `libjy_audio_enhancement_sdk.so`：可选流式 Opus 解码与 WebRTC NS4 降噪（非必需，标准 `libopus` 即可直接解码）。
   - 其余为 `ffmpegkit`、`mp3lame`、`AMap`、`Zego`、`AIKIT`，无任何蓝牙协议加密 `.so`。
3. **音频参数实锤**：
   - 实时流指令：`0x0030`（`action=1` 在线录音推 `0x0032`，`action=2` AI 对话推 `0x0033`，`action=0` 停止）。
   - 分包格式：`FE FC` 10B 头 + `6B` 小端设备时间戳 + `N × 40B` Raw Opus 帧 → 每帧解码为 `320 samples` = `640B` 16-bit LE PCM（20ms）。
4. **安全红线**：未封装 OTA/SUOTA、重启/恢复出厂 (`0x0027`)、解绑 (`0x0043`)；离线同步默认不自动发删除确认 (`0x0036`)。

---

## Phase 5 待用户真机验证事项

1. 运行扫描与 GATT 导出，确认 SR116 真机广播名、Manufacturer ID 及完整 128-bit UUID（输出至 `work/gatt_dump.json`）。
2. 运行 `--info --debug` 验证握手、设备信息、功能位、电量与 HID 开关状态。
3. 运行 `--record-stream test.wav --duration 10 --debug` 验证 P0 实时 Opus 音频流与 WAV 解码音质。
4. 运行 `--listen-events --debug` 测试触摸单击/双击/三击/长按回包，以及 `--toggle-hid off` 关闭短视频 HID 效果。
