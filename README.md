# SR116 Smart Ring Open-Source SDK & Offline AI Companion (`RingMind · 指尖记忆` Beta)

> **v0.1.0-beta** · Open-source BLE protocol documentation, Python CLI controller/decoder, and **100% local-first offline Flutter mobile app** (iOS & Android) for the **SR116 Smart Ring** (`AB2056D` / BLE 5.4 / 64M SPI Flash / `MEMS LMA2718` / `AM-DF6D` / `HRS3918H` / `SC7A20HTR`).

![RingMind Calendar & Detail Preview](./docs/assets/ui_calendar_suite.jpg)

![RingMind Ring Control & Health Preview](./docs/assets/ui_ring_health_suite.jpg)

---

## Highlights / 核心特性

### 1. Open SR116 BLE Protocol & Python SDK (`docs/` + `src/`)
- **Full BLE Protocol Spec** ([docs/PROTOCOL.md](./docs/PROTOCOL.md)): Verified GATT UUIDs (Type 1 `56FF`/`33F3`/`33F4` & Type 2 `6800`/`6801`/`6802`), `FE FC` framing, keepalive heartbeat (`0x003E`), real-time & offline 40-byte Raw Opus (`16kHz / Mono / 20ms`) audio streaming, touch events (`0x0028`), short-video/camera HID toggles (`0x003B`/`0x0046`), and health telemetry (HR, SpO2, Temperature, Steps, Sleep, Multi-Sport).
- **Python Control & Opus Decoder Prototype** (`src/scan_ring.py`, `src/ring_controller.py`, `src/audio_decoder.py`): Scan GATT trees, live/offline Opus capture, and decode to 16kHz 16-bit Mono `.wav` (`libopus` / `opuslib` / `ffmpeg` fallback).
- **Safety Red Line**: High-risk OTA/SUOTA (`FEF5`), reboot/factory reset (`0x0027`), and force unbind (`0x0043`) commands are strictly omitted.

### 2. Local-First Offline Flutter App (`ringmind_app/`)
- **Apple-Style Pure-White Minimalist Calendar**: Smooth month/week switching, fast Year-Month jump sheet with per-month counts, global cross-date search, and anti-clutter **Grouped / Compact / Card** daily views.
- **Layered Offline Voice Architecture**:
  1. **Layer 1 — Deterministic Fixed Voice Command Router**: Separates control commands (`指令，创建任务：维生素D3，每两天中午12点半`, pause/resume/delete, explicit/natural check-ins, and `指令，电脑：…` remote T3 Code dispatch) before summarization.
  2. **Layer 2 — On-Device Offline ASR**: `sherpa_onnx` integration for local **SenseVoice-Small (INT8 ONNX)** (`16kHz` mono WAV, zero cloud dependency).
  3. **Layer 3 — Continuous Recording Consolidator & Entity Extractor**: Auto-merges consecutive recordings on the same topic into one reversible entry with lossless segments, while keeping independent topics (e.g., medication check-in after a meeting) cleanly separate.
- **Extensible Categories, Habit Charts & Ring Vibration Reminders**: Unlimited user-defined categories, medication sub-item extraction, `fl_chart` line charts & continuous streak heatmaps, flexible recurrence (`daily` / `every N days` / `weekdays`), and missed check-in alerts via local notification + offline TTS + SR116 **`0x0004` ring vibration**.
- **Audio Retention Policy + Flag Protection**: Compact RFC 7845 `.ogg` persistence (~120 KB/min), configurable 30-day / 90-day / permanent retention that auto-cleans expired unflagged audio while **permanently keeping all text & Flag-protected audio**.
- **Elderly / Children / Visually-Impaired Care Mode**: High-contrast oversized white UI, simplified 3-tab navigation, VoiceOver semantic chart descriptions, and offline TTS readouts.
- **T3 Code Mobile Remote Bridge**: Optional LAN / Tailscale / Cloudflare Tunnel WebSocket client (`POST /api/auth/websocket-ticket` → `GET /ws`) to dispatch ring voice prompts to desktop AI coding agents (`Claude Code`, `Codex`, `Antigravity`) with mobile approval cards.

---

## Repository Layout

```text
.
├── docs/
│   ├── PROTOCOL.md            # Verified SR116 BLE GATT & Opus protocol spec
│   ├── PRD.md                 # Full Product Requirements Document (v2.0)
│   └── assets/                # UI design mockups
├── src/                       # Python bleak scanner, controller & Opus->WAV decoder
├── tests/                     # Python pytest suite (5/5 passing)
└── ringmind_app/              # Flutter iOS & Android application (15/15 tests passing)
    ├── lib/protocol/          # SR116 BLE codec & RFC 7845 OggOpus/WAV muxer
    ├── lib/ble/               # flutter_blue_plus auto-reconnect & full ring control
    ├── lib/ai/                # Command router, Sherpa-ONNX ASR & consolidator
    ├── lib/data/              # Local SQLite DB & Flag-aware audio retention sweeper
    ├── lib/services/          # Habit reminders, offline TTS & T3 Code WS client
    ├── lib/ui/                # 5-tab Apple-light UI, charts & Care Mode
    └── README_IOS_INSTALL.md  # Free Apple ID + Xcode USB install guide
```

---

## Quick Start

### Python Prototype
```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
pytest -v
python src/scan_ring.py --auto
```

### Flutter Mobile App (iOS & Android)
```bash
cd ringmind_app
flutter pub get
flutter analyze
flutter test
flutter run
```
For iOS sideloading with a free personal Apple ID and importing local SenseVoice / GGUF weights via Finder / Files, see [ringmind_app/README_IOS_INSTALL.md](./ringmind_app/README_IOS_INSTALL.md).

---

## Disclaimer / 免责声明
This open-source Beta project is provided for personal research, hardware interoperability, and educational experimentation on user-owned SR116 devices. No proprietary third-party APK binaries or vendor firmware images are included in this repository.
