#!/usr/bin/env python3
"""Local BLE controller and event listener for SR116 / LoraFit smart rings.

Only verified, non-destructive protocol commands documented in docs/PROTOCOL.md
are implemented. OTA/FOTA, factory reset (0x0027), and unbind (0x0043) are excluded.

Examples:
    python src/ring_controller.py --scan
    python src/ring_controller.py --info --debug
    python src/ring_controller.py --device <ADDR|NAME> --listen-events --debug
    python src/ring_controller.py --device <ADDR|NAME> --record-stream out.wav --duration 10 --debug
    python src/ring_controller.py --device <ADDR|NAME> --toggle-hid off --debug
    python src/ring_controller.py --device <ADDR|NAME> --hr --duration 15 --debug
    python src/ring_controller.py --device <ADDR|NAME> --spo2 --duration 20 --debug
"""

from __future__ import annotations

import argparse
import asyncio
import sys
import time
from datetime import datetime
from pathlib import Path
from typing import Any, Callable, List, Optional, Tuple

from bleak import BleakClient
from bleak.backends.characteristic import BleakGATTCharacteristic
from bleak.backends.device import BLEDevice

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

from src.audio_decoder import AudioStreamReassembler  # noqa: E402
from src.protocol import (  # noqa: E402
    BATTERY_CHAR_FRAG,
    BATTERY_SERVICE_FRAG,
    JT_NOTIFY_FRAG,
    JT_SERVICE_FRAG,
    JT_WRITE_FRAG,
    JY_NOTIFY_FRAG,
    JY_SERVICE_FRAG,
    JY_WRITE_FRAG,
    JyCmd,
    OPUS_CHANNELS,
    OPUS_SAMPLE_RATE,
    OPUS_SAMPLE_WIDTH,
    ParsedFrame,
    cmd_app_heartbeat,
    cmd_clear_offline_audio_data,
    cmd_close_heart_rate,
    cmd_control_audio_mode,
    cmd_get_battery,
    cmd_get_device_info,
    cmd_get_offline_audio_data,
    cmd_get_step_info,
    cmd_open_close_spo2,
    cmd_open_heart_rate,
    cmd_query_audio_state,
    cmd_query_camera_control,
    cmd_query_device_feature,
    cmd_query_offline_audio_count,
    cmd_query_short_video_control,
    cmd_set_app_info,
    cmd_set_camera_control,
    cmd_set_short_video_control,
    cmd_set_time,
    cmd_stop_offline_transfer,
    parse_frame,
)
from src.scan_ring import print_scan_table, resolve_target_device, scan_devices  # noqa: E402


def _ts() -> str:
    return datetime.now().strftime("%H:%M:%S.%f")[:-3]


def _fmt_hex(data: bytes) -> str:
    return " ".join(f"{b:02X}" for b in data)


class RingController:
    """Async BLE client supporting both Type 1 (JianYun 56FF) and Type 2 (JieTuo 6800)."""

    def __init__(
        self,
        device: BLEDevice,
        debug: bool = False,
        enable_heartbeat: bool = True,
    ):
        self.device = device
        self.debug = debug
        self.enable_heartbeat = enable_heartbeat

        self.client: Optional[BleakClient] = None
        self.protocol_type: int = 0  # 1 = JIANYUN (56FF), 2 = JIETUO (6800)
        self.write_char: Optional[BleakGATTCharacteristic] = None
        self.notify_char: Optional[BleakGATTCharacteristic] = None
        self.battery_char: Optional[BleakGATTCharacteristic] = None
        self.write_without_response: bool = False

        self._tx_lock = asyncio.Lock()
        self._last_tx_time: float = 0.0
        self._min_tx_interval: float = 0.15
        self._heartbeat_task: Optional[asyncio.Task[None]] = None
        self._frame_callbacks: List[Callable[[ParsedFrame], None]] = []

    def add_frame_callback(self, cb: Callable[[ParsedFrame], None]) -> None:
        self._frame_callbacks.append(cb)

    def remove_frame_callback(self, cb: Callable[[ParsedFrame], None]) -> None:
        if cb in self._frame_callbacks:
            self._frame_callbacks.remove(cb)

    async def connect(self) -> None:
        print(f"[*] Connecting to {self.device.name or '(unnamed)'} ({self.device.address}) ...")
        self.client = BleakClient(self.device, timeout=20.0)
        await self.client.connect()
        mtu = getattr(self.client, "mtu_size", None)
        print(f"[+] Connected! MTU={mtu}")

        # Detect Type 1 (56FF) or Type 2 (6800) — mirrors gf0.java:638-656
        for svc in self.client.services:
            svc_u = str(svc.uuid).lower()
            if JY_SERVICE_FRAG in svc_u:
                self.protocol_type = 1
                for ch in svc.characteristics:
                    cu = str(ch.uuid).lower()
                    if JY_WRITE_FRAG in cu:
                        self.write_char = ch
                    elif JY_NOTIFY_FRAG in cu:
                        self.notify_char = ch
            elif JT_SERVICE_FRAG in svc_u and self.protocol_type == 0:
                self.protocol_type = 2
                for ch in svc.characteristics:
                    cu = str(ch.uuid).lower()
                    if JT_WRITE_FRAG in cu:
                        self.write_char = ch
                    elif JT_NOTIFY_FRAG in cu:
                        self.notify_char = ch
            elif BATTERY_SERVICE_FRAG in svc_u:
                for ch in svc.characteristics:
                    if BATTERY_CHAR_FRAG in str(ch.uuid).lower():
                        self.battery_char = ch

        if self.protocol_type == 0 or self.write_char is None or self.notify_char is None:
            await self.disconnect()
            raise RuntimeError(
                "Unsupported device: neither 56FF(33F3/33F4) nor 6800(6801/6802) service found. "
                "Run `python src/scan_ring.py --connect <addr>` to inspect GATT services."
            )

        # jb5.java:1378-1380: prefer write-without-response when supported
        self.write_without_response = "write-without-response" in self.write_char.properties
        proto_name = "TYPE_1_JIANYUN (56FF)" if self.protocol_type == 1 else "TYPE_2_JIETUO (6800)"
        print(
            f"[+] Protocol: {proto_name} | "
            f"Write={self.write_char.uuid} (no_resp={self.write_without_response}) | "
            f"Notify={self.notify_char.uuid}"
        )

        # Enable notifications on primary Rx characteristic (jb5.java / ic5.java)
        await self.client.start_notify(self.notify_char, self._on_notify)
        await asyncio.sleep(0.5)  # jb5.d.invokeSuspend waits 500ms after notify enable

        if self.enable_heartbeat:
            self._heartbeat_task = asyncio.create_task(self._heartbeat_loop())

    async def disconnect(self) -> None:
        if self._heartbeat_task:
            self._heartbeat_task.cancel()
            try:
                await self._heartbeat_task
            except asyncio.CancelledError:
                pass
            self._heartbeat_task = None

        if self.client and self.client.is_connected:
            if self.notify_char is not None:
                try:
                    await self.client.stop_notify(self.notify_char)
                except Exception:
                    pass
            await self.client.disconnect()
            print("[*] Disconnected.")

    async def _heartbeat_loop(self) -> None:
        """Send 0x003E heartbeat every 2000ms (jb5.java:123, 1201-1210)."""
        hb_pkt = cmd_app_heartbeat()
        while self.client and self.client.is_connected:
            try:
                await self.send_raw(hb_pkt, quiet_heartbeat=True)
            except Exception as exc:
                if self.debug:
                    print(f"[{_ts()}] [WARN] heartbeat tx error: {exc}")
                break
            await asyncio.sleep(2.0)

    async def send_raw(self, data: bytes, quiet_heartbeat: bool = False) -> None:
        if not self.client or not self.client.is_connected or self.write_char is None:
            raise RuntimeError("Not connected")
        async with self._tx_lock:
            now = time.monotonic()
            wait = self._min_tx_interval - (now - self._last_tx_time)
            if wait > 0:
                await asyncio.sleep(wait)
            if self.debug and not (quiet_heartbeat and data == cmd_app_heartbeat()):
                print(f"[{_ts()}] [TX -> {self.write_char.uuid[-8:]}] ({len(data):3d}B) {_fmt_hex(data)}")
            await self.client.write_gatt_char(
                self.write_char,
                data,
                response=not self.write_without_response,
            )
            self._last_tx_time = time.monotonic()

    def _on_notify(self, char: BleakGATTCharacteristic, data: bytearray) -> None:
        raw = bytes(data)
        frame = parse_frame(raw)

        if self.debug:
            is_audio = (
                frame is not None
                and frame.family == "JIANYUN"
                and frame.cmd
                in (JyCmd.AUDIO_ONLINE_STREAM, JyCmd.AUDIO_AI_DIALOG_STREAM, JyCmd.AUDIO_OFFLINE_DATA)
            )
            if is_audio and frame is not None:
                # Print compact hex preview for high-rate audio packets
                preview = _fmt_hex(raw[:24]) + (" ..." if len(raw) > 24 else "")
                print(
                    f"[{_ts()}] [RX <- {char.uuid[-8:]}] ({len(raw):3d}B) "
                    f"AUDIO cmd=0x{frame.cmd:04X} pkt={frame.current_packet}/{frame.total_packets} "
                    f"frames={frame.parsed.get('frame_count')} rem={frame.parsed.get('remainder_bytes')} "
                    f"head=[{preview}]"
                )
            else:
                summary = frame.parsed if frame else "UNPARSED"
                cmd_str = (
                    f"{frame.family} cmd=0x{frame.cmd:04X}"
                    + (f"/0x{frame.child_cmd:02X}" if frame.child_cmd is not None else "")
                    if frame
                    else "UNKNOWN"
                )
                print(
                    f"[{_ts()}] [RX <- {char.uuid[-8:]}] ({len(raw):3d}B) "
                    f"{_fmt_hex(raw)} | {cmd_str} {summary}"
                )

        if frame is not None:
            for cb in list(self._frame_callbacks):
                try:
                    cb(frame)
                except Exception as exc:
                    print(f"[{_ts()}] [ERROR] callback failed: {exc}")

    async def read_standard_battery(self) -> Optional[int]:
        if not self.client or self.battery_char is None:
            return None
        try:
            val = bytes(await self.client.read_gatt_char(self.battery_char))
            if val:
                return val[0]
        except Exception as exc:
            if self.debug:
                print(f"[{_ts()}] [WARN] read 2A19 failed: {exc}")
        return None

    async def send_and_wait(
        self,
        packet: bytes,
        expect_cmd: int,
        timeout: float = 3.0,
        expect_family: Optional[str] = None,
    ) -> Optional[ParsedFrame]:
        loop = asyncio.get_running_loop()
        fut: asyncio.Future[ParsedFrame] = loop.create_future()

        def _match(f: ParsedFrame) -> None:
            if fut.done():
                return
            if expect_family and f.family != expect_family:
                return
            if f.cmd == expect_cmd:
                fut.set_result(f)

        self.add_frame_callback(_match)
        try:
            await self.send_raw(packet)
            return await asyncio.wait_for(fut, timeout=timeout)
        except asyncio.TimeoutError:
            return None
        finally:
            self.remove_frame_callback(_match)

    # ------------------------------------------------------------------
    # High-level verified operations
    # ------------------------------------------------------------------
    async def handshake_and_info(self) -> None:
        print("\n=== Device Handshake & Info ===")
        std_bat = await self.read_standard_battery()
        if std_bat is not None:
            print(f"  Standard Battery (2A19): {std_bat}%")

        await self.send_raw(cmd_set_time(self.protocol_type))
        await self.send_raw(cmd_set_app_info(self.protocol_type))

        dev_info = await self.send_and_wait(cmd_get_device_info(), JyCmd.GET_DEVICE_INFO)
        if dev_info:
            print(f"  Device Info (0x0025)   : {dev_info.parsed}")
        else:
            print("  Device Info (0x0025)   : (no response)")

        feat = await self.send_and_wait(cmd_query_device_feature(), JyCmd.QUERY_DEVICE_FEATURE)
        if feat:
            print(f"  Features (0x0037)      : {feat.parsed}")
        else:
            print("  Features (0x0037)      : (no response)")

        bat_expect = 5 if self.protocol_type == 2 else JyCmd.GET_BATTERY
        bat_fam = "JIETUO" if self.protocol_type == 2 else "JIANYUN"
        bat = await self.send_and_wait(
            cmd_get_battery(self.protocol_type), bat_expect, expect_family=bat_fam
        )
        if bat:
            print(f"  Protocol Battery       : {bat.parsed}")

        audio_st = await self.send_and_wait(cmd_query_audio_state(), JyCmd.QUERY_AUDIO_STATE)
        if audio_st:
            print(f"  Audio State (0x002F)   : {audio_st.parsed}")

        off_cnt = await self.send_and_wait(
            cmd_query_offline_audio_count(), JyCmd.QUERY_OFFLINE_AUDIO_COUNT
        )
        if off_cnt:
            print(f"  Offline Audio Count    : {off_cnt.parsed}")

        if self.protocol_type == 1:
            sv = await self.send_and_wait(
                cmd_query_short_video_control(), JyCmd.QUERY_SHORT_VIDEO_CONTROL
            )
            if sv:
                print(f"  Short Video HID (0x3C) : {sv.parsed}")
            cam = await self.send_and_wait(
                cmd_query_camera_control(), JyCmd.QUERY_CAMERA_CONTROL
            )
            if cam:
                print(f"  Camera HID (0x47)      : {cam.parsed}")

    async def toggle_hid(self, target: str, enabled: bool) -> None:
        if self.protocol_type != 1:
            print("[!] Short-video / Camera HID toggle is only verified for Type 1 (JianYun 56FF) devices.")
            return
        if target == "short-video":
            resp = await self.send_and_wait(
                cmd_set_short_video_control(enabled), JyCmd.SET_SHORT_VIDEO_CONTROL
            )
            q = await self.send_and_wait(
                cmd_query_short_video_control(), JyCmd.QUERY_SHORT_VIDEO_CONTROL
            )
            print(f"[+] Set Short-Video HID -> {enabled} | reply={resp.parsed if resp else None} | query={q.parsed if q else None}")
        elif target == "camera":
            resp = await self.send_and_wait(
                cmd_set_camera_control(enabled), JyCmd.SET_CAMERA_CONTROL
            )
            q = await self.send_and_wait(
                cmd_query_camera_control(), JyCmd.QUERY_CAMERA_CONTROL
            )
            print(f"[+] Set Camera HID -> {enabled} | reply={resp.parsed if resp else None} | query={q.parsed if q else None}")

    async def record_realtime_stream(
        self,
        out_wav: Path,
        duration: Optional[float] = None,
        audio_mode: str = "online",
    ) -> None:
        action = 1 if audio_mode == "online" else 2
        expected_cmd = JyCmd.AUDIO_ONLINE_STREAM if action == 1 else JyCmd.AUDIO_AI_DIALOG_STREAM
        reasm = AudioStreamReassembler(
            expected_cmds=(JyCmd.AUDIO_ONLINE_STREAM, JyCmd.AUDIO_AI_DIALOG_STREAM),
            on_warning=lambda m: print(f"[{_ts()}] [AUDIO WARN] {m}"),
        )

        def _on_frame(frame: ParsedFrame) -> None:
            if frame.family == "JIANYUN" and frame.cmd in (
                JyCmd.AUDIO_ONLINE_STREAM,
                JyCmd.AUDIO_AI_DIALOG_STREAM,
            ):
                reasm.feed_parsed_frame(frame)
                if not self.debug and reasm.stats.packets_received % 25 == 0:
                    est_sec = reasm.stats.opus_frames_extracted * 0.02
                    print(
                        f"[{_ts()}] [REC] pkts={reasm.stats.packets_received} "
                        f"frames={reasm.stats.opus_frames_extracted} (~{est_sec:.1f}s) "
                        f"gaps={reasm.stats.sequence_gaps}"
                    )
            elif frame.family == "JIANYUN" and frame.cmd in (
                JyCmd.QUERY_AUDIO_STATE,
                JyCmd.CONTROL_AUDIO_MODE,
                JyCmd.BUTTON_EVENT,
            ):
                print(f"[{_ts()}] [STATE] cmd=0x{frame.cmd:04X} {frame.parsed}")

        self.add_frame_callback(_on_frame)
        print(
            f"[*] Starting realtime audio stream (mode={audio_mode}, action={action}, "
            f"expect=0x{expected_cmd:04X}). Press Ctrl+C to stop."
        )
        await self.send_raw(cmd_query_audio_state())
        await self.send_raw(cmd_control_audio_mode(action))

        try:
            if duration is not None and duration > 0:
                await asyncio.sleep(duration)
            else:
                while self.client and self.client.is_connected:
                    await asyncio.sleep(0.25)
        except (KeyboardInterrupt, asyncio.CancelledError):
            pass
        finally:
            print(f"\n[*] Stopping audio stream (sending 0x0030 action=0) ...")
            try:
                await self.send_raw(cmd_control_audio_mode(0))
                await asyncio.sleep(0.4)
            except Exception:
                pass
            self.remove_frame_callback(_on_frame)

        # Always save raw opus dump alongside WAV for lossless inspection
        raw_path = out_wav.with_suffix(".opusraw")
        raw_path.parent.mkdir(parents=True, exist_ok=True)
        raw_blob = reasm.raw_opus_bytes()
        raw_path.write_bytes(raw_blob)
        print(
            f"[+] Captured {reasm.stats.packets_received} BLE packets, "
            f"{reasm.stats.opus_frames_extracted} Opus frames ({len(raw_blob)}B), "
            f"gaps={reasm.stats.sequence_gaps}, unaligned={reasm.stats.unaligned_packets}"
        )
        print(f"[+] Saved raw Opus stream: {raw_path}")

        if reasm.stats.opus_frames_extracted > 0:
            wav_file, pcm_len, backend = reasm.decode_to_wav(out_wav)
            dur_s = pcm_len / (OPUS_SAMPLE_RATE * OPUS_CHANNELS * OPUS_SAMPLE_WIDTH)
            print(f"[+] Decoded WAV: {wav_file} ({pcm_len}B PCM, {dur_s:.2f}s, backend={backend})")
        else:
            print("[!] No Opus frames received — WAV not written. Inspect --debug logs.")

    async def sync_offline_audio(self, out_dir: Path, clear_after_sync: bool = False) -> None:
        """Pull offline recordings stored in ring SPI Flash (0x3D -> 0x40 -> 0x34 -> 0x36)."""
        out_dir.mkdir(parents=True, exist_ok=True)
        cnt_frame = await self.send_and_wait(
            cmd_query_offline_audio_count(), JyCmd.QUERY_OFFLINE_AUDIO_COUNT
        )
        total_files = cnt_frame.parsed.get("offline_file_count", 0) if cnt_frame else 0
        print(f"[*] Offline audio file count (0x003D): {total_files}")
        if total_files <= 0:
            return

        # jb5.java:1738-1745: send 0x0040 first, wait 1s, then send 0x0034
        print("[*] Sending 0x0040 (stop residual transfer) and waiting 1.0s ...")
        await self.send_raw(cmd_stop_offline_transfer())
        await asyncio.sleep(1.0)

        file_idx = 0
        while True:
            file_idx += 1
            reasm = AudioStreamReassembler(
                expected_cmds=(JyCmd.AUDIO_OFFLINE_DATA,),
                on_warning=lambda m: print(f"[{_ts()}] [OFFLINE WARN] {m}"),
            )
            done_event = asyncio.Event()
            empty_flag = False
            remaining_count: Optional[int] = None

            def _on_frame(frame: ParsedFrame) -> None:
                nonlocal empty_flag, remaining_count
                if frame.family != "JIANYUN":
                    return
                if frame.cmd == JyCmd.AUDIO_OFFLINE_DATA:
                    reasm.feed_parsed_frame(frame)
                    if (
                        reasm.stats.packets_received == 1
                        or reasm.stats.packets_received % 50 == 0
                        or (frame.total_packets > 0 and frame.current_packet == frame.total_packets)
                    ):
                        print(
                            f"[{_ts()}] [OFFLINE #{file_idx}] pkt {frame.current_packet}/{frame.total_packets} "
                            f"frames={reasm.stats.opus_frames_extracted}"
                        )
                elif frame.cmd == JyCmd.AUDIO_OFFLINE_EMPTY:
                    empty_flag = True
                    done_event.set()
                elif frame.cmd == JyCmd.AUDIO_OFFLINE_DONE_OR_CLEAR:
                    remaining_count = frame.parsed.get("remaining_file_count", 0)
                    done_event.set()

            self.add_frame_callback(_on_frame)
            try:
                print(f"[*] Requesting offline file #{file_idx} (sending 0x0034) ...")
                await self.send_raw(cmd_get_offline_audio_data())
                await asyncio.wait_for(done_event.wait(), timeout=120.0)
            except asyncio.TimeoutError:
                print(f"[!] Timed out waiting for offline file #{file_idx} completion.")
            finally:
                self.remove_frame_callback(_on_frame)

            if empty_flag:
                print("[*] Device reported offline audio empty (0x0035).")
                break

            if reasm.stats.opus_frames_extracted > 0:
                ts_tag = reasm.stats.first_timestamp_utc or int(time.time())
                raw_path = out_dir / f"offline_{file_idx:02d}_{ts_tag}.opusraw"
                wav_path = out_dir / f"offline_{file_idx:02d}_{ts_tag}.wav"
                raw_path.write_bytes(reasm.raw_opus_bytes())
                _, pcm_len, backend = reasm.decode_to_wav(wav_path)
                dur_s = pcm_len / (OPUS_SAMPLE_RATE * OPUS_CHANNELS * OPUS_SAMPLE_WIDTH)
                print(f"[+] Saved offline file #{file_idx}: {wav_path} ({dur_s:.2f}s, {backend})")

            if not clear_after_sync:
                print(
                    "[!] --clear-after-sync NOT set: skipping 0x0036 delete-ack so ring Flash stays untouched. "
                    "(Stopping after 1 file because ring advances to next file only after 0x0036 ack.)"
                )
                break

            if remaining_count is None:
                break
            print(f"[*] Sending 0x0036 clear ack (remaining_file_count={remaining_count}) ...")
            await self.send_raw(cmd_clear_offline_audio_data(remaining_count))
            if remaining_count - 1 <= 0:
                print("[+] All offline files synced.")
                break
            await asyncio.sleep(0.5)

    async def listen_events(self, ptt_wav: Optional[Path] = None, audio_mode: str = "online") -> None:
        """Listen to touch/button events (0x0028), audio states (0x002F), and all incoming frames."""
        ptt_action = 1 if audio_mode == "online" else 2
        ptt_reasm: Optional[AudioStreamReassembler] = None
        ptt_active = False
        ptt_count = 0
        loop = asyncio.get_running_loop()

        async def _start_ptt() -> None:
            nonlocal ptt_reasm, ptt_active
            if ptt_active:
                return
            ptt_active = True
            ptt_reasm = AudioStreamReassembler(
                expected_cmds=(JyCmd.AUDIO_ONLINE_STREAM, JyCmd.AUDIO_AI_DIALOG_STREAM)
            )
            print(f"[{_ts()}] [PTT] Touch PRESS detected -> starting ring mic stream (0x0030 action={ptt_action})")
            await self.send_raw(cmd_control_audio_mode(ptt_action))

        async def _stop_ptt() -> None:
            nonlocal ptt_reasm, ptt_active, ptt_count
            if not ptt_active:
                return
            ptt_active = False
            print(f"[{_ts()}] [PTT] Touch RELEASE detected -> stopping ring mic stream (0x0030 action=0)")
            await self.send_raw(cmd_control_audio_mode(0))
            await asyncio.sleep(0.3)
            if ptt_reasm and ptt_wav and ptt_reasm.stats.opus_frames_extracted > 0:
                ptt_count += 1
                out_file = (
                    ptt_wav
                    if ptt_count == 1
                    else ptt_wav.with_name(f"{ptt_wav.stem}_{ptt_count}{ptt_wav.suffix}")
                )
                out_file.with_suffix(".opusraw").write_bytes(ptt_reasm.raw_opus_bytes())
                _, pcm_len, backend = ptt_reasm.decode_to_wav(out_file)
                dur_s = pcm_len / (OPUS_SAMPLE_RATE * OPUS_CHANNELS * OPUS_SAMPLE_WIDTH)
                print(f"[{_ts()}] [PTT] Saved {out_file} ({dur_s:.2f}s, {backend})")
            ptt_reasm = None

        def _on_frame(frame: ParsedFrame) -> None:
            if frame.family == "JIANYUN" and frame.cmd == JyCmd.BUTTON_EVENT:
                ev = frame.parsed.get("event_name")
                raw_v = frame.parsed.get("raw_button_value")
                print(f"[{_ts()}] [TOUCH EVENT 0x0028] {ev} (raw=0x{raw_v:02X}, mapped={frame.parsed.get('button_event')})")
                if ptt_wav is not None:
                    if raw_v == 1:
                        loop.create_task(_start_ptt())
                    elif raw_v == 2:
                        loop.create_task(_stop_ptt())
            elif frame.family == "JIANYUN" and frame.cmd in (
                JyCmd.AUDIO_ONLINE_STREAM,
                JyCmd.AUDIO_AI_DIALOG_STREAM,
            ):
                if ptt_reasm is not None:
                    ptt_reasm.feed_parsed_frame(frame)
            elif not self.debug:
                print(f"[{_ts()}] [EVENT] {frame.family} cmd=0x{frame.cmd:04X} {frame.parsed}")

        self.add_frame_callback(_on_frame)
        print("[*] Listening for ring events (touch, audio state, sensors). Press Ctrl+C to stop.")
        if ptt_wav is not None:
            print(f"[*] Push-To-Talk recording enabled -> {ptt_wav}")
        try:
            while self.client and self.client.is_connected:
                await asyncio.sleep(0.25)
        except (KeyboardInterrupt, asyncio.CancelledError):
            pass
        finally:
            if ptt_active:
                await _stop_ptt()
            self.remove_frame_callback(_on_frame)

    async def monitor_heart_rate(self, duration: float = 20.0) -> None:
        def _on_frame(frame: ParsedFrame) -> None:
            if (frame.family == "JIANYUN" and frame.cmd == JyCmd.HEART_RATE_REPORT) or (
                frame.family == "JIETUO" and frame.cmd == 0x20 and frame.child_cmd == 0
            ):
                print(f"[{_ts()}] [HR] {frame.parsed.get('heart_rate')} bpm (ts={frame.parsed.get('timestamp_utc')})")

        self.add_frame_callback(_on_frame)
        print(f"[*] Enabling real-time Heart Rate sensor for {duration:.0f}s (Ctrl+C to stop) ...")
        await self.send_raw(cmd_open_heart_rate(self.protocol_type))
        try:
            await asyncio.sleep(duration)
        except (KeyboardInterrupt, asyncio.CancelledError):
            pass
        finally:
            print("[*] Closing Heart Rate sensor ...")
            try:
                await self.send_raw(cmd_close_heart_rate(self.protocol_type))
            except Exception:
                pass
            self.remove_frame_callback(_on_frame)

    async def monitor_spo2(self, duration: float = 30.0) -> None:
        done = asyncio.Event()

        def _on_frame(frame: ParsedFrame) -> None:
            if (frame.family == "JIANYUN" and frame.cmd == JyCmd.SPO2_REPORT) or (
                frame.family == "JIETUO" and frame.cmd == 0x21 and frame.child_cmd == 0
            ):
                print(f"[{_ts()}] [SpO2] {frame.parsed.get('spo2')}% (ts={frame.parsed.get('timestamp_utc')})")
            elif frame.family == "JIANYUN" and frame.cmd == JyCmd.SPO2_FINISHED:
                print(f"[{_ts()}] [SpO2] Measurement finished (0x0019).")
                done.set()

        self.add_frame_callback(_on_frame)
        print(f"[*] Enabling real-time SpO2 sensor for up to {duration:.0f}s (Ctrl+C to stop) ...")
        await self.send_raw(cmd_open_close_spo2(True, self.protocol_type))
        try:
            await asyncio.wait_for(done.wait(), timeout=duration)
        except (asyncio.TimeoutError, KeyboardInterrupt, asyncio.CancelledError):
            pass
        finally:
            print("[*] Closing SpO2 sensor ...")
            try:
                await self.send_raw(cmd_open_close_spo2(False, self.protocol_type))
            except Exception:
                pass
            self.remove_frame_callback(_on_frame)

    async def query_steps(self) -> None:
        if self.protocol_type != 1:
            print("[!] Real-time step query 0x001D is only verified on Type 1 (JianYun 56FF).")
            return
        resp = await self.send_and_wait(cmd_get_step_info(), JyCmd.GET_STEP_INFO)
        print(f"[+] Steps (0x001D): {resp.parsed if resp else '(no response)'}")


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description="SR116 / LoraFit Smart Ring local BLE controller.")
    p.add_argument("--device", type=str, default=None, help="Target BLE address/UUID or name substring (auto-detects if omitted)")
    p.add_argument("--scan-timeout", type=float, default=8.0, help="Scan timeout in seconds (default: 8)")
    p.add_argument("--debug", action="store_true", help="Print verbose hex Tx/Rx BLE logs")
    p.add_argument("--no-heartbeat", action="store_true", help="Disable 2s 0x003E keepalive heartbeat")

    # Actions
    p.add_argument("--scan", action="store_true", help="Scan nearby SR116 / LoraFit rings and exit")
    p.add_argument("--info", action="store_true", help="Run handshake and query device info, battery, features, audio & HID status")
    p.add_argument("--listen-events", action="store_true", help="Listen to touch events (0x0028) and incoming notifications")
    p.add_argument("--ptt-record", type=Path, default=None, help="With --listen-events: trigger ring mic stream on touch press/release and save WAV")
    p.add_argument("--record-stream", type=Path, default=None, metavar="OUT.WAV", help="Start real-time ring mic BLE Opus stream and decode to 16kHz Mono WAV")
    p.add_argument("--audio-mode", choices=("online", "ai"), default="online", help="Audio stream mode: online (0x30 action=1 -> 0x32) or ai (0x30 action=2 -> 0x33)")
    p.add_argument("--duration", type=float, default=None, help="Duration in seconds for --record-stream / --hr / --spo2")
    p.add_argument("--sync-offline", type=Path, default=None, metavar="OUT_DIR", help="Pull offline recordings from ring SPI Flash")
    p.add_argument("--clear-after-sync", action="store_true", help="Send 0x0036 clear-ack after saving each offline file (deletes from ring Flash!)")
    p.add_argument("--toggle-hid", choices=("on", "off"), default=None, help="Enable or disable Short-Video HID gesture control (0x003B)")
    p.add_argument("--toggle-camera", choices=("on", "off"), default=None, help="Enable or disable Camera Selfie HID control (0x0046)")
    p.add_argument("--hr", action="store_true", help="Start real-time heart rate monitoring (HRS3918H)")
    p.add_argument("--spo2", action="store_true", help="Start real-time SpO2 blood oxygen monitoring")
    p.add_argument("--steps", action="store_true", help="Query real-time step count (0x001D)")
    return p.parse_args()


async def main_async() -> int:
    args = parse_args()

    if args.scan:
        rows = await scan_devices(timeout=args.scan_timeout)
        print_scan_table(rows, show_all=False)
        return 0

    has_action = any(
        [
            args.info,
            args.listen_events,
            args.record_stream is not None,
            args.sync_offline is not None,
            args.toggle_hid is not None,
            args.toggle_camera is not None,
            args.hr,
            args.spo2,
            args.steps,
        ]
    )
    if not has_action:
        print("[!] Specify at least one action (e.g. --scan, --info, --listen-events, --record-stream out.wav, --toggle-hid off, --hr).")
        return 2

    dev = await resolve_target_device(args.device, timeout=args.scan_timeout)
    if dev is None:
        return 1

    ctrl = RingController(dev, debug=args.debug, enable_heartbeat=not args.no_heartbeat)
    await ctrl.connect()
    try:
        if args.info:
            await ctrl.handshake_and_info()
        if args.toggle_hid is not None:
            await ctrl.toggle_hid("short-video", args.toggle_hid == "on")
        if args.toggle_camera is not None:
            await ctrl.toggle_hid("camera", args.toggle_camera == "on")
        if args.steps:
            await ctrl.query_steps()
        if args.hr:
            await ctrl.monitor_heart_rate(duration=args.duration or 20.0)
        if args.spo2:
            await ctrl.monitor_spo2(duration=args.duration or 30.0)
        if args.sync_offline is not None:
            await ctrl.sync_offline_audio(args.sync_offline, clear_after_sync=args.clear_after_sync)
        if args.record_stream is not None:
            await ctrl.record_realtime_stream(
                args.record_stream,
                duration=args.duration,
                audio_mode=args.audio_mode,
            )
        if args.listen_events:
            await ctrl.listen_events(ptt_wav=args.ptt_record, audio_mode=args.audio_mode)
    finally:
        await ctrl.disconnect()
    return 0


def main() -> None:
    try:
        raise SystemExit(asyncio.run(main_async()))
    except KeyboardInterrupt:
        print("\n[!] Interrupted by user.")
        raise SystemExit(130)


if __name__ == "__main__":
    main()
