"""SR116 / LoraFit BLE protocol framing, constants, and verified packet codecs.

Every UUID fragment, opcode, and payload layout in this module is backed by
decompiled evidence from input/LoraFit.apk (v1.1.23) documented in docs/PROTOCOL.md.
High-risk commands (OTA/SUOTA, factory reset 0x0027, device unbind 0x0043) are
intentionally NOT implemented here.
"""

from __future__ import annotations

import struct
import time
import uuid as uuid_mod
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

# ---------------------------------------------------------------------------
# GATT UUID matching fragments (case-insensitive substring match per APK)
# Evidence: defpackage/ue5.java:22-24, wb5.java:24-26, jb5.java:1609-1634,
#           ic5.java:2355-2369, xe0.java:69-75, BleBluetoothUtil.java:79
# ---------------------------------------------------------------------------
JY_SERVICE_FRAG = "56ff"
JY_WRITE_FRAG = "33f3"
JY_NOTIFY_FRAG = "33f4"

JT_SERVICE_FRAG = "6800"
JT_WRITE_FRAG = "6801"
JT_NOTIFY_FRAG = "6802"

BATTERY_SERVICE_FRAG = "180f"
BATTERY_CHAR_FRAG = "2a19"
DEVICE_INFO_SERVICE_FRAG = "180a"
SERIAL_CHAR_FRAG = "2a25"
HID_SERVICE_FRAG = "1812"

# Standard readable Device Information Service characteristics (read-only)
SAFE_READ_DIS_FRAGS = ("2a29", "2a24", "2a25", "2a27", "2a26", "2a28", "2a19")

# Advertising identification constants
# Evidence: defpackage/mi0.java:23-28, defpackage/rf0.java:42-47, 545-570, 617-623
JY_MANUFACTURER_ID = 0x594A  # 22858
JY_VID_CANDIDATES = (0x5A35,)  # 23093
JT_MANUFACTURER_ID = 0x05D6  # 1494
JT_MFR_TAIL_UUID = b"\x68\x00"  # 0x6800 = 26624

# Protocol constants
JY_HEADER_BYTES = b"\xfe\xfc"  # signed int16 LE = -770 (ue5.java:25, 244)
JY_HEADER_MAGIC_I16 = -770
OPUS_FRAME_SIZE = 40  # ue5.java:20, z00.java:22
OPUS_SAMPLE_RATE = 16000  # z00.java:119, fg2.java:122
OPUS_CHANNELS = 1  # z00.java:119, fg2.java:122
OPUS_SAMPLE_WIDTH = 2  # 16-bit LE PCM
OPUS_FRAME_PCM_SAMPLES = 320  # 20ms @ 16kHz -> 640 bytes (fg2.java:58, 201)
OPUS_FRAME_PCM_BYTES = 640


# ---------------------------------------------------------------------------
# Command Opcodes (Type 1 JianYun & shared FE FC audio/common commands)
# Evidence: defpackage/ue5.java:34-100, 240-590; work/jadx_ue5/.../ue5.java
# ---------------------------------------------------------------------------
class JyCmd:
    SET_TIME = 0x0001  # 1
    GET_MTU = 0x0003  # 3
    VIBRATE_LED = 0x0004  # 4
    GET_BATTERY = 0x0006  # 6
    OPEN_HEART_RATE = 0x0007  # 7
    CLOSE_HEART_RATE = 0x0008  # 8
    GET_SPORT_STATUS = 0x0009  # 9
    PAUSE_RESUME_SPORT = 0x000A  # 10
    HEART_RATE_REPORT = 0x000B  # 11
    SET_AUX_FUNCTION = 0x000D  # 13
    OPEN_CLOSE_TEMP = 0x0014  # 20
    TEMP_REPORT = 0x0015  # 21
    OPEN_CLOSE_SPO2 = 0x0017  # 23
    SPO2_REPORT = 0x0018  # 24
    SPO2_FINISHED = 0x0019  # 25
    SET_APP_INFO = 0x001A  # 26
    MULTI_SPORT_REALTIME = 0x001B  # 27
    SET_APP_RUNNING_INFO = 0x001C  # 28
    GET_STEP_INFO = 0x001D  # 29
    SET_AUTO_HEART_RATE = 0x001E  # 30
    GET_STEP_HISTORY = 0x0021  # 33
    GET_SLEEP_HISTORY = 0x0022  # 34
    GET_HEALTH_HISTORY = 0x0024  # 36
    GET_DEVICE_INFO = 0x0025  # 37
    CONTROL_MULTI_SPORT = 0x0026  # 38
    # 0x0027 (39) DEVICE_OPERATION intentionally omitted (reboot/factory reset)
    BUTTON_EVENT = 0x0028  # 40
    SEND_PASTE = 0x0029  # 41
    STEP_HISTORY_EMPTY = 0x002A  # 42
    SLEEP_HISTORY_EMPTY = 0x002B  # 43
    HEALTH_HISTORY_EMPTY = 0x002D  # 45
    QUERY_AUDIO_STATE = 0x002F  # 47
    CONTROL_AUDIO_MODE = 0x0030  # 48
    PAUSE_RESUME_AUDIO = 0x0031  # 49
    AUDIO_ONLINE_STREAM = 0x0032  # 50
    AUDIO_AI_DIALOG_STREAM = 0x0033  # 51
    AUDIO_OFFLINE_DATA = 0x0034  # 52
    AUDIO_OFFLINE_EMPTY = 0x0035  # 53
    AUDIO_OFFLINE_DONE_OR_CLEAR = 0x0036  # 54
    QUERY_DEVICE_FEATURE = 0x0037  # 55
    SET_SHORT_VIDEO_CONTROL = 0x003B  # 59
    QUERY_SHORT_VIDEO_CONTROL = 0x003C  # 60
    QUERY_OFFLINE_AUDIO_COUNT = 0x003D  # 61
    APP_HEARTBEAT = 0x003E  # 62
    STOP_OFFLINE_RECORD = 0x003F  # 63
    STOP_OFFLINE_TRANSFER = 0x0040  # 64
    CLASSIC_BT_REPORT = 0x0042  # 66
    # 0x0043 (67) REQUEST_DEVICE_UNBIND intentionally omitted
    SET_CAMERA_CONTROL = 0x0046  # 70
    QUERY_CAMERA_CONTROL = 0x0047  # 71


class JtCmd:
    """Type 2 JieTuo-specific command IDs (wb5.java:57-76)."""

    SET_TIME = 0x01  # child 0x00
    BATTERY = 0x05  # child 0x01 query / response
    SET_APP_INFO = 0x11  # child 0x00
    HEART_RATE = 0x20  # child 0x02 open(0)/close(1), child 0x00 report
    SPO2 = 0x21  # child 0x02 open(0)/close(1), child 0x00 report
    DAILY_ACTIVITY = 0x25  # 37
    SLEEP = 0x2A  # 42


# ---------------------------------------------------------------------------
# Timestamp helpers (BleCommonUtils.java:21-36)
# ---------------------------------------------------------------------------
def local_tz_offset_seconds(ts: Optional[float] = None) -> int:
    """Return local timezone UTC offset in seconds (same as Calendar.getTimeZone().getOffset())."""
    dt = datetime.fromtimestamp(time.time() if ts is None else ts).astimezone()
    offset = dt.utcoffset()
    return int(offset.total_seconds()) if offset is not None else 0


def current_device_timestamp() -> int:
    """Encode current local wall-clock seconds as pseudo-UTC epoch (BleCommonUtils.getCurrentTimestamp2)."""
    now = time.time()
    return int(now) + local_tz_offset_seconds(now)


def device_timestamp_to_utc(device_ts: int) -> int:
    """Convert 6B/4B device timestamp back to UTC Unix seconds (BleCommonUtils.deviceTimestampToUtcTimestamp)."""
    if device_ts <= 0:
        return 0
    return device_ts - local_tz_offset_seconds(float(device_ts))


def encode_ts6_le(device_ts: int) -> bytes:
    """6-byte little-endian timestamp (ue5.java:102-108)."""
    return int(device_ts & 0xFFFFFFFFFFFF).to_bytes(6, "little", signed=False)


def decode_ts6_le(raw: bytes, offset: int = 0) -> int:
    """Read 6-byte little-endian device timestamp and convert to UTC seconds (ue5.java:226-232)."""
    dev_ts = int.from_bytes(raw[offset : offset + 6], "little", signed=False)
    return device_timestamp_to_utc(dev_ts)


def decode_ts4_le(raw: bytes, offset: int = 0) -> int:
    """Read 4-byte little-endian device timestamp and convert to UTC seconds (wb5.java:761-767)."""
    dev_ts = int.from_bytes(raw[offset : offset + 4], "little", signed=False)
    return device_timestamp_to_utc(dev_ts)


# ---------------------------------------------------------------------------
# Advertising info parser (rf0.java:617-623)
# ---------------------------------------------------------------------------
@dataclass
class JyBroadcastInfo:
    product_type: int
    is_support_hid: bool
    is_support_classic_bt: bool


def parse_jy_broadcast_info(mfr_data: bytes) -> Optional[JyBroadcastInfo]:
    """Parse JianYun manufacturer data (Company ID 0x594A). Evidence: rf0.java:617-623."""
    if not mfr_data or len(mfr_data) < 14:
        return None
    flags = mfr_data[12]
    product_type = mfr_data[13]
    return JyBroadcastInfo(
        product_type=product_type,
        is_support_hid=(flags & 0x01) != 0,
        is_support_classic_bt=(flags & 0x02) != 0,
    )


def is_jietuo_manufacturer_data(mfr_id: int, mfr_data: bytes) -> bool:
    """Check JieTuo advertising signature. Evidence: rf0.java:545-558."""
    return (
        mfr_id == JT_MANUFACTURER_ID
        and len(mfr_data) >= 2
        and mfr_data[-2:] == JT_MFR_TAIL_UUID
    )


# ---------------------------------------------------------------------------
# Frame builders & parsers
# ---------------------------------------------------------------------------
def build_jy_packet(
    cmd: int,
    payload: bytes = b"",
    total_packets: int = 1,
    current_packet: int = 1,
) -> bytes:
    """Build Type 1 / shared FE FC packet (ue5.java:241-253). No CRC."""
    return (
        struct.pack(
            "<hHHHH",
            JY_HEADER_MAGIC_I16,
            cmd & 0xFFFF,
            total_packets & 0xFFFF,
            current_packet & 0xFFFF,
            len(payload) & 0xFFFF,
        )
        + payload
    )


def build_jt_packet(cmd: int, child_cmd: int, payload: bytes = b"") -> bytes:
    """Build Type 2 JieTuo packet (wb5.java:791-803). No CRC."""
    total_len = 4 + len(payload)
    return struct.pack("<HBB", total_len, cmd & 0xFF, child_cmd & 0xFF) + payload


@dataclass
class ParsedFrame:
    family: str  # "JIANYUN" or "JIETUO"
    cmd: int
    child_cmd: Optional[int] = None
    total_packets: int = 1
    current_packet: int = 1
    payload: bytes = b""
    parsed: Dict[str, Any] = field(default_factory=dict)
    raw: bytes = b""


def describe_audio_state(state: int) -> str:
    """Decode audio_state bitmask. Evidence: TestAudioSyncActivity.java:85-97, jb5.java:40-43."""
    if state == 0:
        return "IDLE(空闲)"
    labels: List[str] = []
    if state & 0x01:
        labels.append("ONLINE_RECORDING(在线录音)")
    if state & 0x02:
        labels.append("ONLINE_PAUSED(在线录音已暂停)")
    if state & 0x04:
        labels.append("AI_DIALOG(AI对话)")
    if state & 0x08:
        labels.append("AI_PAUSED(AI对话已暂停)")
    if state & 0x10:
        labels.append("OFFLINE_RECORDING(离线录音中)")
    if state & 0x20:
        labels.append("OFFLINE_SYNCING(离线同步中)")
    if state & 0x40:
        labels.append("OFFLINE_DONE(离线录音完成)")
    return " | ".join(labels) if labels else f"UNKNOWN(0x{state:02X})"


def parse_audio_payload(payload: bytes) -> Dict[str, Any]:
    """Parse payload of 0x0032 / 0x0033 / 0x0034 audio packets (ue5.java:144-175)."""
    info: Dict[str, Any] = {
        "packet_data_length": len(payload),
        "opus_frame_size": OPUS_FRAME_SIZE,
    }
    if len(payload) < 6:
        info["timestamp_utc"] = 0
        info["frame_count"] = 0
        info["opus_frames"] = []
        info["remainder_bytes"] = 0
        return info

    info["timestamp_utc"] = decode_ts6_le(payload, 0)
    opus_blob = payload[6:]
    frame_count = len(opus_blob) // OPUS_FRAME_SIZE
    remainder = len(opus_blob) % OPUS_FRAME_SIZE
    frames = [
        opus_blob[i * OPUS_FRAME_SIZE : (i + 1) * OPUS_FRAME_SIZE]
        for i in range(frame_count)
    ]
    info["opus_payload_length"] = len(opus_blob)
    info["frame_count"] = frame_count
    info["remainder_bytes"] = remainder
    info["opus_frames"] = frames
    return info


def parse_frame(raw: bytes) -> Optional[ParsedFrame]:
    """Parse incoming BLE notify frame (auto-detects FE FC vs JieTuo length-prefixed frame)."""
    if not raw or len(raw) < 4:
        return None

    magic_i16 = struct.unpack_from("<h", raw, 0)[0]
    if magic_i16 == JY_HEADER_MAGIC_I16:
        if len(raw) < 10:
            return None
        _, cmd, total_pkts, cur_pkt, data_len = struct.unpack_from("<hHHHH", raw, 0)
        if len(raw) != 10 + data_len:
            return None
        payload = raw[10:]
        parsed = _decode_jy_payload(cmd, total_pkts, cur_pkt, payload)
        return ParsedFrame(
            family="JIANYUN",
            cmd=cmd,
            total_packets=total_pkts,
            current_packet=cur_pkt,
            payload=payload,
            parsed=parsed,
            raw=raw,
        )

    # Otherwise check Type 2 JieTuo frame (wb5.java:942-956)
    frame_len = struct.unpack_from("<H", raw, 0)[0]
    if frame_len == len(raw):
        cmd = raw[2]
        child_cmd = raw[3]
        payload = raw[4:]
        parsed = _decode_jt_payload(cmd, child_cmd, payload)
        return ParsedFrame(
            family="JIETUO",
            cmd=cmd,
            child_cmd=child_cmd,
            payload=payload,
            parsed=parsed,
            raw=raw,
        )

    return None


def _decode_jy_payload(cmd: int, total_pkts: int, cur_pkt: int, payload: bytes) -> Dict[str, Any]:
    """Decode Type 1 / shared FE FC payload per ue5.java parseCommandData bytecode."""
    out: Dict[str, Any] = {}
    if cmd == JyCmd.SET_TIME and len(payload) >= 7:
        yr = struct.unpack_from("<H", payload, 0)[0]
        out.update(
            year=yr,
            month=payload[2],
            day=payload[3],
            hour=payload[4],
            minute=payload[5],
            second=payload[6],
        )
    elif cmd == JyCmd.GET_BATTERY and len(payload) >= 2:
        out["battery_percent"] = payload[0]
        out["charging"] = payload[1]
    elif cmd == JyCmd.HEART_RATE_REPORT and len(payload) >= 7:
        out["timestamp_utc"] = decode_ts6_le(payload, 0)
        out["heart_rate"] = payload[6]
    elif cmd == JyCmd.TEMP_REPORT and len(payload) >= 13:
        out["timestamp_utc"] = decode_ts6_le(payload, 0)
        raw_temp = struct.unpack_from("<h", payload, 6)[0]
        out["temperature_raw"] = raw_temp
        out["temperature_celsius"] = raw_temp / 100.0
    elif cmd == JyCmd.SPO2_REPORT and len(payload) >= 7:
        out["timestamp_utc"] = decode_ts6_le(payload, 0)
        out["spo2"] = payload[6]
    elif cmd == JyCmd.SPO2_FINISHED:
        out["spo2_finished"] = True
    elif cmd == JyCmd.GET_STEP_INFO and len(payload) >= 14:
        out["timestamp_utc"] = decode_ts6_le(payload, 0)
        steps, calories, distance = struct.unpack_from("<IHH", payload, 6)
        out.update(steps=steps, calories=calories, distance=distance)
    elif cmd == JyCmd.GET_DEVICE_INFO and len(payload) >= 12:
        fw_ver = struct.unpack_from("<H", payload, 0)[0]
        mac_hex = ":".join(f"{b:02X}" for b in payload[2:8])
        mfr_code, model_code = struct.unpack_from("<HH", payload, 8)
        out.update(
            firmware_version=fw_ver,
            mac_address=mac_hex,
            manufacturer_code=f"{mfr_code:04X}",
            manufacturer_code_dec=mfr_code,
            product_model=f"{model_code:04X}",
            product_model_dec=model_code,
        )
    elif cmd == JyCmd.BUTTON_EVENT and len(payload) >= 1:
        raw_btn = payload[0]
        # ue5.java bytecode L53f: 1 -> 1 (press), 2 -> 0 (release), else -1
        mapped = 1 if raw_btn == 1 else (0 if raw_btn == 2 else -1)
        out["raw_button_value"] = raw_btn
        out["button_event"] = mapped
        out["event_name"] = {1: "PRESS", 2: "RELEASE"}.get(raw_btn, f"UNKNOWN(0x{raw_btn:02X})")
    elif cmd == JyCmd.QUERY_AUDIO_STATE and len(payload) >= 2:
        out["audio_state"] = payload[0]
        out["ext_value"] = payload[1]
        out["audio_state_desc"] = describe_audio_state(payload[0])
    elif cmd in (JyCmd.CONTROL_AUDIO_MODE, JyCmd.PAUSE_RESUME_AUDIO) and len(payload) >= 2:
        out["action"] = payload[0]
        out["final_state"] = payload[1]
        out["final_state_desc"] = describe_audio_state(payload[1])
    elif cmd in (
        JyCmd.AUDIO_ONLINE_STREAM,
        JyCmd.AUDIO_AI_DIALOG_STREAM,
        JyCmd.AUDIO_OFFLINE_DATA,
    ):
        out["streaming"] = total_pkts == 0
        out["audio_source"] = {
            JyCmd.AUDIO_ONLINE_STREAM: "ONLINE_RECORDING",
            JyCmd.AUDIO_AI_DIALOG_STREAM: "AI_DIALOG",
            JyCmd.AUDIO_OFFLINE_DATA: "OFFLINE_SYNC",
        }[cmd]
        out.update(parse_audio_payload(payload))
    elif cmd == JyCmd.AUDIO_OFFLINE_EMPTY:
        out["offline_empty"] = True
    elif cmd == JyCmd.AUDIO_OFFLINE_DONE_OR_CLEAR and len(payload) >= 2:
        out["remaining_file_count"] = struct.unpack_from("<H", payload, 0)[0]
    elif cmd == JyCmd.QUERY_DEVICE_FEATURE and len(payload) >= 2:
        out["remote_recording_enabled"] = payload[0] != 0
        out["recording_storage_enabled"] = payload[1] != 0
        if len(payload) >= 3:
            out["classic_bt_supported"] = payload[2] != 0
        if len(payload) >= 4:
            out["alarm_supported"] = payload[3] != 0
    elif cmd in (JyCmd.SET_SHORT_VIDEO_CONTROL, JyCmd.QUERY_SHORT_VIDEO_CONTROL) and len(payload) >= 1:
        val = payload[0]
        out["short_video_value"] = val
        if val in (0, 1):
            out["short_video_enabled"] = val == 1
    elif cmd == JyCmd.QUERY_OFFLINE_AUDIO_COUNT and len(payload) >= 2:
        out["offline_file_count"] = struct.unpack_from("<H", payload, 0)[0]
    elif cmd == JyCmd.CLASSIC_BT_REPORT and len(payload) >= 8:
        out["android_connect_request"] = payload[0] == 1
        out["ios_connect_request"] = payload[1] == 1
        out["classic_bt_address"] = ":".join(f"{b:02X}" for b in payload[2:8])
    elif cmd in (JyCmd.SET_CAMERA_CONTROL, JyCmd.QUERY_CAMERA_CONTROL) and len(payload) >= 1:
        val = payload[0]
        out["camera_control_value"] = val
        if val in (0, 1):
            out["camera_control_enabled"] = val == 1
    return out


def _decode_jt_payload(cmd: int, child_cmd: int, payload: bytes) -> Dict[str, Any]:
    """Decode Type 2 JieTuo-specific payload (wb5.java:501-611)."""
    out: Dict[str, Any] = {"child_cmd": child_cmd}
    if cmd == JtCmd.BATTERY and len(payload) >= 1:
        out["battery_percent"] = payload[0]
    elif cmd == JtCmd.HEART_RATE and child_cmd == 0 and len(payload) >= 8:
        out["timestamp_utc"] = decode_ts4_le(payload, 0)
        out["heart_rate"] = payload[4]
    elif cmd == JtCmd.SPO2 and child_cmd == 0 and len(payload) >= 8:
        out["timestamp_utc"] = decode_ts4_le(payload, 0)
        out["spo2"] = payload[4]
    elif cmd == JtCmd.DAILY_ACTIVITY and child_cmd == 0 and len(payload) >= 12:
        out["timestamp_utc"] = decode_ts4_le(payload, 0)
        steps, cal_raw, dist_raw = struct.unpack_from("<IHH", payload, 4)
        out["steps"] = steps
        out["calories"] = 0 if cal_raw == 0xFFFF else cal_raw // 10
        out["distance"] = 0 if dist_raw == 0xFFFF else dist_raw
    return out


# ---------------------------------------------------------------------------
# Verified safe command builders
# ---------------------------------------------------------------------------
def cmd_set_time(protocol_type: int = 1, device_ts: Optional[int] = None) -> bytes:
    ts = current_device_timestamp() if device_ts is None else device_ts
    if protocol_type == 2:
        tz_min = local_tz_offset_seconds() // 60
        return build_jt_packet(JtCmd.SET_TIME, 0, struct.pack("<Ih", ts & 0xFFFFFFFF, tz_min))
    return build_jy_packet(JyCmd.SET_TIME, encode_ts6_le(ts) + b"\x00")


def cmd_set_app_info(protocol_type: int = 1, app_uuid_str: Optional[str] = None) -> bytes:
    """SimpleDeviceId.get12ByteDeviceId + ue5.setAppInfo / wb5.setAppInfo."""
    if protocol_type == 2:
        # wb5.java:1064-1098 (appId=100 LE + type=0 Android)
        return build_jt_packet(JtCmd.SET_APP_INFO, 0, struct.pack("<HB", 100, 0))
    u = uuid_mod.UUID(app_uuid_str) if app_uuid_str else uuid_mod.uuid4()
    raw16 = u.bytes
    # SimpleDeviceId.java:33-44 takes bytes 0..3 (MSB high 32b) + bytes 8..15 (LSB 64b)
    id12 = raw16[0:4] + raw16[8:16]
    return build_jy_packet(JyCmd.SET_APP_INFO, b"\x00" + id12)


def cmd_get_battery(protocol_type: int = 1) -> bytes:
    if protocol_type == 2:
        return build_jt_packet(JtCmd.BATTERY, 1)
    return build_jy_packet(JyCmd.GET_BATTERY, b"\x00\x00")


def cmd_get_device_info() -> bytes:
    return build_jy_packet(JyCmd.GET_DEVICE_INFO)


def cmd_query_device_feature() -> bytes:
    return build_jy_packet(JyCmd.QUERY_DEVICE_FEATURE, b"\x00\x00")


def cmd_app_heartbeat() -> bytes:
    return build_jy_packet(JyCmd.APP_HEARTBEAT)


def cmd_query_audio_state() -> bytes:
    return build_jy_packet(JyCmd.QUERY_AUDIO_STATE, b"\x00\x00")


def cmd_control_audio_mode(action: int) -> bytes:
    """action: 0=stop, 1=online_recording(0x32), 2=ai_dialog(0x33)."""
    if action not in (0, 1, 2):
        raise ValueError("action must be 0 (stop), 1 (online), or 2 (ai_dialog)")
    return build_jy_packet(JyCmd.CONTROL_AUDIO_MODE, bytes([action, 0]))


def cmd_pause_resume_audio(resume: bool) -> bytes:
    return build_jy_packet(JyCmd.PAUSE_RESUME_AUDIO, bytes([1 if resume else 0, 0]))


def cmd_query_offline_audio_count() -> bytes:
    return build_jy_packet(JyCmd.QUERY_OFFLINE_AUDIO_COUNT)


def cmd_stop_offline_transfer() -> bytes:
    return build_jy_packet(JyCmd.STOP_OFFLINE_TRANSFER)


def cmd_get_offline_audio_data() -> bytes:
    return build_jy_packet(JyCmd.AUDIO_OFFLINE_DATA)


def cmd_clear_offline_audio_data(remaining_file_count: int) -> bytes:
    return build_jy_packet(
        JyCmd.AUDIO_OFFLINE_DONE_OR_CLEAR,
        struct.pack("<H", remaining_file_count & 0xFFFF),
    )


def cmd_stop_offline_record() -> bytes:
    return build_jy_packet(JyCmd.STOP_OFFLINE_RECORD)


def cmd_query_short_video_control() -> bytes:
    return build_jy_packet(JyCmd.QUERY_SHORT_VIDEO_CONTROL)


def cmd_set_short_video_control(enabled: bool) -> bytes:
    return build_jy_packet(JyCmd.SET_SHORT_VIDEO_CONTROL, bytes([1 if enabled else 0]))


def cmd_query_camera_control() -> bytes:
    return build_jy_packet(JyCmd.QUERY_CAMERA_CONTROL)


def cmd_set_camera_control(enabled: bool) -> bytes:
    return build_jy_packet(JyCmd.SET_CAMERA_CONTROL, bytes([1 if enabled else 0]))


def cmd_open_heart_rate(protocol_type: int = 1) -> bytes:
    if protocol_type == 2:
        return build_jt_packet(JtCmd.HEART_RATE, 2, b"\x00")
    return build_jy_packet(JyCmd.OPEN_HEART_RATE)


def cmd_close_heart_rate(protocol_type: int = 1) -> bytes:
    if protocol_type == 2:
        return build_jt_packet(JtCmd.HEART_RATE, 2, b"\x01")
    return build_jy_packet(JyCmd.CLOSE_HEART_RATE)


def cmd_open_close_spo2(open_flag: bool, protocol_type: int = 1) -> bytes:
    if protocol_type == 2:
        return build_jt_packet(JtCmd.SPO2, 2, b"\x00" if open_flag else b"\x01")
    return build_jy_packet(JyCmd.OPEN_CLOSE_SPO2, b"\x01" if open_flag else b"\x00")


def cmd_get_step_info() -> bytes:
    return build_jy_packet(JyCmd.GET_STEP_INFO)
