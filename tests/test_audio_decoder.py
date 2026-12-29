"""Unit tests for SR116 BLE protocol framing, audio reassembly, and Opus-to-WAV decoding."""

from __future__ import annotations

import math
import shutil
import struct
import subprocess
import wave
from pathlib import Path

import pytest

from src.audio_decoder import (
    AudioStreamReassembler,
    decode_raw_opus_frames,
    mux_raw_opus_to_ogg,
)
from src.protocol import (
    JyCmd,
    OPUS_CHANNELS,
    OPUS_FRAME_PCM_BYTES,
    OPUS_FRAME_PCM_SAMPLES,
    OPUS_FRAME_SIZE,
    OPUS_SAMPLE_RATE,
    OPUS_SAMPLE_WIDTH,
    build_jt_packet,
    build_jy_packet,
    cmd_app_heartbeat,
    cmd_control_audio_mode,
    cmd_set_camera_control,
    cmd_set_short_video_control,
    encode_ts6_le,
    parse_frame,
    parse_jy_broadcast_info,
)


def _generate_valid_40b_opus_frames(num_frames: int = 10) -> list[bytes]:
    """Generate genuine 40-byte CBR 16kbps 16kHz Mono 20ms raw Opus frames using ffmpeg."""
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        pytest.skip("ffmpeg not available to synthesize valid Opus test frames")

    # Synthesize 440Hz sine wave PCM (16kHz, mono, 16-bit LE)
    total_samples = num_frames * OPUS_FRAME_PCM_SAMPLES
    pcm = bytearray()
    for i in range(total_samples):
        val = int(12000 * math.sin(2.0 * math.pi * 440.0 * i / OPUS_SAMPLE_RATE))
        pcm.extend(struct.pack("<h", val))

    # Encode to OggOpus CBR 16000bps, frame_duration=20ms -> 40-byte Opus packets
    proc = subprocess.run(
        [
            ffmpeg,
            "-hide_banner",
            "-loglevel",
            "error",
            "-f",
            "s16le",
            "-ar",
            str(OPUS_SAMPLE_RATE),
            "-ac",
            str(OPUS_CHANNELS),
            "-i",
            "pipe:0",
            "-c:a",
            "libopus",
            "-b:a",
            "16000",
            "-vbr",
            "off",
            "-frame_duration",
            "20",
            "-f",
            "ogg",
            "pipe:1",
        ],
        input=bytes(pcm),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=True,
    )

    # Extract raw Opus packets from Ogg pages (skip OpusHead & OpusTags)
    ogg = proc.stdout
    pos = 0
    packets: list[bytes] = []
    current_pkt = bytearray()
    while pos < len(ogg):
        assert ogg[pos : pos + 4] == b"OggS"
        n_segs = ogg[pos + 26]
        lacing = ogg[pos + 27 : pos + 27 + n_segs]
        body_start = pos + 27 + n_segs
        body_end = body_start + sum(lacing)
        body = ogg[body_start:body_end]
        bpos = 0
        for seg_len in lacing:
            current_pkt.extend(body[bpos : bpos + seg_len])
            bpos += seg_len
            if seg_len < 255:
                pkt = bytes(current_pkt)
                current_pkt.clear()
                if not pkt.startswith((b"OpusHead", b"OpusTags")):
                    packets.append(pkt)
        pos = body_end

    assert len(packets) >= num_frames
    assert all(len(p) == OPUS_FRAME_SIZE for p in packets[:num_frames])
    return packets[:num_frames]


def test_verified_command_hex_vectors():
    # Verified directly against jb5.java:1928
    assert cmd_app_heartbeat().hex().upper() == "FEFC3E00010001000000"
    assert cmd_control_audio_mode(1).hex().upper() == "FEFC30000100010002000100"
    assert cmd_control_audio_mode(2).hex().upper() == "FEFC30000100010002000200"
    assert cmd_control_audio_mode(0).hex().upper() == "FEFC30000100010002000000"
    assert cmd_set_short_video_control(False).hex().upper() == "FEFC3B0001000100010000"
    assert cmd_set_camera_control(False).hex().upper() == "FEFC460001000100010000"


def test_apk_sample_packets_from_heartrate_test_activity():
    # HeartRateBleTestActivity.java:93-112 -> heart rate = 95 bpm
    hr_raw = bytes([0xFE, 0xFC, 11, 0, 1, 0, 1, 0, 7, 0, 41, 0xFA, 101, 105, 0, 0, 95])
    parsed = parse_frame(hr_raw)
    assert parsed is not None
    assert parsed.family == "JIANYUN"
    assert parsed.cmd == JyCmd.HEART_RATE_REPORT
    assert parsed.parsed["heart_rate"] == 95

    # Button press / release (ue5.java bytecode L53f)
    press = parse_frame(build_jy_packet(JyCmd.BUTTON_EVENT, b"\x01"))
    release = parse_frame(build_jy_packet(JyCmd.BUTTON_EVENT, b"\x02"))
    assert press is not None and press.parsed["button_event"] == 1
    assert release is not None and release.parsed["button_event"] == 0

    # JieTuo battery packet (wb5.java:511-518)
    jt_bat = parse_frame(build_jt_packet(5, 1, b"\x58"))
    assert jt_bat is not None and jt_bat.family == "JIETUO" and jt_bat.parsed["battery_percent"] == 88


def test_broadcast_info_parser():
    # rf0.java:617-623
    data = bytes([0] * 12 + [0x03, 0x07])
    info = parse_jy_broadcast_info(data)
    assert info is not None
    assert info.is_support_hid is True
    assert info.is_support_classic_bt is True
    assert info.product_type == 7
    assert parse_jy_broadcast_info(b"\x00" * 13) is None


def test_reassembler_handles_corrupt_truncated_and_unaligned_packets():
    warnings: list[str] = []
    reasm = AudioStreamReassembler(on_warning=warnings.append)

    # Empty, short, wrong header, length mismatch -> safely ignored
    for bad in (b"", b"\xfe\xfc", b"\x00" * 12, b"\xfe\xfc\x32\x00\x00\x00\x01\x00\x50\x00\x01"):
        assert reasm.feed_raw_ble_packet(bad) == []
    assert reasm.stats.packets_dropped_invalid == 4

    # Payload shorter than 6-byte timestamp -> 0 frames, no crash
    short_audio = build_jy_packet(JyCmd.AUDIO_ONLINE_STREAM, b"\x01\x02\x03", total_packets=0, current_packet=1)
    assert reasm.feed_raw_ble_packet(short_audio) == []

    # Payload with 6B timestamp + 1 full 40B frame + 7 trailing unaligned bytes -> 1 frame + warning
    ts6 = encode_ts6_le(1798512000)
    unaligned_audio = build_jy_packet(
        JyCmd.AUDIO_ONLINE_STREAM,
        ts6 + (b"\xAA" * OPUS_FRAME_SIZE) + b"\xBB" * 7,
        total_packets=0,
        current_packet=3,  # intentional gap from 1 -> 3
    )
    frames = reasm.feed_raw_ble_packet(unaligned_audio)
    assert len(frames) == 1
    assert frames[0] == b"\xAA" * OPUS_FRAME_SIZE
    assert reasm.stats.unaligned_packets == 1
    assert reasm.stats.sequence_gaps == 1
    assert len(warnings) >= 2


def test_full_ble_audio_packet_to_wav_roundtrip(tmp_path: Path):
    opus_frames = _generate_valid_40b_opus_frames(num_frames=12)
    ts6 = encode_ts6_le(1798512000)

    # Pack 4 frames per BLE Notify packet (3 packets = 12 frames = 240ms)
    reasm = AudioStreamReassembler()
    for pkt_idx in range(3):
        chunk = b"".join(opus_frames[pkt_idx * 4 : (pkt_idx + 1) * 4])
        ble_pkt = build_jy_packet(
            JyCmd.AUDIO_ONLINE_STREAM,
            ts6 + chunk,
            total_packets=0,
            current_packet=pkt_idx + 1,
        )
        extracted = reasm.feed_raw_ble_packet(ble_pkt)
        assert len(extracted) == 4

    assert reasm.stats.packets_received == 3
    assert reasm.stats.opus_frames_extracted == 12
    assert reasm.stats.sequence_gaps == 0

    # Verify OggOpus mux output has valid headers
    ogg = mux_raw_opus_to_ogg(reasm.frames)
    assert ogg.startswith(b"OggS")
    assert b"OpusHead" in ogg and b"OpusTags" in ogg

    # Decode to WAV and verify format + expected PCM size (12 * 640 = 7680 bytes)
    out_wav = tmp_path / "decoded_test.wav"
    wav_path, pcm_len, backend = reasm.decode_to_wav(out_wav)
    assert wav_path.exists()
    assert backend in ("libopus-ctypes", "opuslib", "ffmpeg-oggopus")
    # ffmpeg-oggopus may trim Opus encoder pre-skip slightly, while libopus-ctypes is exact 12*640
    assert pcm_len > 0
    if backend in ("libopus-ctypes", "opuslib"):
        assert pcm_len == 12 * OPUS_FRAME_PCM_BYTES

    with wave.open(str(wav_path), "rb") as wf:
        assert wf.getnchannels() == OPUS_CHANNELS
        assert wf.getsampwidth() == OPUS_SAMPLE_WIDTH
        assert wf.getframerate() == OPUS_SAMPLE_RATE
        assert wf.getnframes() * OPUS_SAMPLE_WIDTH == pcm_len
