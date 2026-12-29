#!/usr/bin/env python3
"""SR116 / LoraFit BLE audio stream reassembler and Opus-to-WAV decoder.

Verified audio specification (docs/PROTOCOL.md):
  - BLE audio commands: 0x0032 (ONLINE_RECORDING), 0x0033 (AI_DIALOG), 0x0034 (OFFLINE_SYNC)
  - Payload layout: 6-byte LE device timestamp + N * 40-byte raw Opus frames
  - Opus parameters: 16000 Hz, 1 channel (Mono), 16-bit signed LE PCM
  - Each 40-byte raw Opus frame decodes to 320 samples (640 PCM bytes, 20 ms)

Evidence:
  - defpackage/ue5.java:20, 144-175
  - defpackage/z00.java:22, 55-92, 119
  - defpackage/fg2.java:58, 122, 201
  - com/book/studio/opus/OpusBridge.java:12-16

Decoding backends (auto-selected):
  1. Direct ctypes binding to system libopus (zero subprocess overhead, 1:1 with OpusBridge).
  2. opuslib Python package (if installed and libopus is discoverable).
  3. Pure-Python RFC 7845 OggOpus container muxer piped into local `ffmpeg` (fallback).
"""

from __future__ import annotations

import argparse
import ctypes
import ctypes.util
import shutil
import struct
import subprocess
import sys
import wave
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, List, Optional, Sequence, Tuple

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

from src.protocol import (  # noqa: E402
    JyCmd,
    OPUS_CHANNELS,
    OPUS_FRAME_PCM_BYTES,
    OPUS_FRAME_PCM_SAMPLES,
    OPUS_FRAME_SIZE,
    OPUS_SAMPLE_RATE,
    OPUS_SAMPLE_WIDTH,
    ParsedFrame,
    parse_frame,
)

AUDIO_CMDS = (
    JyCmd.AUDIO_ONLINE_STREAM,
    JyCmd.AUDIO_AI_DIALOG_STREAM,
    JyCmd.AUDIO_OFFLINE_DATA,
)

# Standard libopus search paths on macOS (Intel & Apple Silicon) and Linux
_LIBOPUS_CANDIDATES = (
    "/usr/local/lib/libopus.dylib",
    "/usr/local/opt/opus/lib/libopus.dylib",
    "/opt/homebrew/lib/libopus.dylib",
    "/opt/homebrew/opt/opus/lib/libopus.dylib",
    "libopus.dylib",
    "libopus.so.0",
    "libopus.so",
)


def _find_libopus() -> Optional[ctypes.CDLL]:
    """Attempt to load native libopus shared library via ctypes."""
    found = ctypes.util.find_library("opus")
    candidates: List[str] = []
    if found:
        candidates.append(found)
    candidates.extend(_LIBOPUS_CANDIDATES)
    for path in candidates:
        try:
            lib = ctypes.CDLL(path)
            # Verify required symbols exist
            _ = lib.opus_decoder_create
            _ = lib.opus_decode
            _ = lib.opus_decoder_destroy
            return lib
        except OSError:
            continue
    return None


class CtypesOpusDecoder:
    """Direct 1:1 ctypes wrapper around libopus (matches OpusBridge.createDecoder(16000, 1))."""

    def __init__(self, sample_rate: int = OPUS_SAMPLE_RATE, channels: int = OPUS_CHANNELS):
        lib = _find_libopus()
        if lib is None:
            raise RuntimeError("Native libopus shared library not found")
        self._lib = lib
        self.sample_rate = sample_rate
        self.channels = channels

        lib.opus_decoder_create.argtypes = [ctypes.c_int32, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
        lib.opus_decoder_create.restype = ctypes.c_void_p

        lib.opus_decode.argtypes = [
            ctypes.c_void_p,
            ctypes.c_char_p,
            ctypes.c_int32,
            ctypes.POINTER(ctypes.c_int16),
            ctypes.c_int,
            ctypes.c_int,
        ]
        lib.opus_decode.restype = ctypes.c_int

        lib.opus_decoder_destroy.argtypes = [ctypes.c_void_p]
        lib.opus_decoder_destroy.restype = None

        err = ctypes.c_int(0)
        handle = lib.opus_decoder_create(sample_rate, channels, ctypes.byref(err))
        if not handle or err.value != 0:
            raise RuntimeError(f"opus_decoder_create failed with error code {err.value}")
        self._handle = handle
        # Match z00.java / fg2.n = 1920 shorts (up to 120ms @ 16kHz)
        self._pcm_buf = (ctypes.c_int16 * (1920 * channels))()

    def decode_frame(self, opus_frame: bytes) -> bytes:
        if not opus_frame or not self._handle:
            return b""
        n_samples = self._lib.opus_decode(
            self._handle,
            opus_frame,
            len(opus_frame),
            self._pcm_buf,
            1920,
            0,
        )
        if n_samples <= 0:
            return b""
        return ctypes.string_at(
            ctypes.addressof(self._pcm_buf),
            n_samples * self.channels * OPUS_SAMPLE_WIDTH,
        )

    def close(self) -> None:
        if getattr(self, "_handle", None):
            self._lib.opus_decoder_destroy(self._handle)
            self._handle = None

    def __enter__(self) -> "CtypesOpusDecoder":
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def __del__(self) -> None:
        self.close()


# ---------------------------------------------------------------------------
# Pure-Python RFC 7845 OggOpus muxer + ffmpeg fallback decoder
# ---------------------------------------------------------------------------
def _build_ogg_crc_table() -> List[int]:
    table = []
    for i in range(256):
        r = i << 24
        for _ in range(8):
            if r & 0x80000000:
                r = ((r << 1) ^ 0x04C11DB7) & 0xFFFFFFFF
            else:
                r = (r << 1) & 0xFFFFFFFF
        table.append(r)
    return table


_OGG_CRC_TABLE = _build_ogg_crc_table()


def _ogg_crc32(data: bytes) -> int:
    crc = 0
    for b in data:
        crc = ((crc << 8) ^ _OGG_CRC_TABLE[((crc >> 24) ^ b) & 0xFF]) & 0xFFFFFFFF
    return crc


def _make_ogg_page(
    packets: Sequence[bytes],
    granule_pos: int,
    serial: int,
    page_seq: int,
    header_type: int,
) -> bytes:
    lacing: List[int] = []
    body = bytearray()
    for pkt in packets:
        rem = len(pkt)
        while rem >= 255:
            lacing.append(255)
            rem -= 255
        lacing.append(rem)
        body.extend(pkt)

    header_no_crc = struct.pack(
        "<4sBBqIIIB",
        b"OggS",
        0,  # stream_structure_version
        header_type,
        granule_pos,
        serial,
        page_seq,
        0,  # CRC placeholder
        len(lacing),
    )
    page_wo_crc = header_no_crc + bytes(lacing) + bytes(body)
    crc = _ogg_crc32(page_wo_crc)
    return page_wo_crc[:22] + struct.pack("<I", crc) + page_wo_crc[26:]


def mux_raw_opus_to_ogg(
    frames: Sequence[bytes],
    sample_rate: int = OPUS_SAMPLE_RATE,
    channels: int = OPUS_CHANNELS,
    frame_duration_ms: int = 20,
) -> bytes:
    """Wrap raw Opus frames into a valid RFC 7845 OggOpus byte stream.

    Note: OggOpus granule positions always use a 48kHz clock per RFC 7845
    (20ms = 960 granule ticks), while input_sample_rate is stored in OpusHead.
    """
    serial = 0x53523136  # "SR16"
    # OpusHead (19 bytes): magic, version=1, ch, pre_skip=0, input_sr, gain=0, mapping=0
    opus_head = struct.pack("<8sBBHIhB", b"OpusHead", 1, channels, 0, sample_rate, 0, 0)
    vendor = b"sr116-ring-sdk"
    opus_tags = struct.pack("<8sI", b"OpusTags", len(vendor)) + vendor + struct.pack("<I", 0)

    out = bytearray()
    out.extend(_make_ogg_page([opus_head], granule_pos=0, serial=serial, page_seq=0, header_type=0x02))
    out.extend(_make_ogg_page([opus_tags], granule_pos=0, serial=serial, page_seq=1, header_type=0x00))

    granule_step = int(48000 * frame_duration_ms // 1000)  # 960 for 20ms
    granule = 0
    page_seq = 2
    batch_size = 50  # 1 second per Ogg page
    total = len(frames)

    if total == 0:
        out.extend(_make_ogg_page([], granule_pos=0, serial=serial, page_seq=page_seq, header_type=0x04))
        return bytes(out)

    for start in range(0, total, batch_size):
        batch = frames[start : start + batch_size]
        granule += granule_step * len(batch)
        is_last = (start + batch_size) >= total
        out.extend(
            _make_ogg_page(
                batch,
                granule_pos=granule,
                serial=serial,
                page_seq=page_seq,
                header_type=0x04 if is_last else 0x00,
            )
        )
        page_seq += 1

    return bytes(out)


def decode_frames_via_ffmpeg(
    frames: Sequence[bytes],
    sample_rate: int = OPUS_SAMPLE_RATE,
    channels: int = OPUS_CHANNELS,
) -> bytes:
    """Decode raw Opus frames to 16-bit LE PCM via OggOpus mux + ffmpeg."""
    if not frames:
        return b""
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise RuntimeError("Neither libopus nor ffmpeg is available for Opus decoding")
    ogg_bytes = mux_raw_opus_to_ogg(frames, sample_rate=sample_rate, channels=channels)
    proc = subprocess.run(
        [
            ffmpeg,
            "-hide_banner",
            "-loglevel",
            "error",
            "-f",
            "ogg",
            "-i",
            "pipe:0",
            "-ar",
            str(sample_rate),
            "-ac",
            str(channels),
            "-f",
            "s16le",
            "pipe:1",
        ],
        input=ogg_bytes,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"ffmpeg Opus decode failed: {proc.stderr.decode('utf-8', 'replace')}")
    return proc.stdout


def decode_raw_opus_frames(
    frames: Sequence[bytes],
    sample_rate: int = OPUS_SAMPLE_RATE,
    channels: int = OPUS_CHANNELS,
    prefer_backend: Optional[str] = None,
) -> Tuple[bytes, str]:
    """Decode a sequence of 40-byte raw Opus frames into 16-bit LE PCM bytes.

    Returns (pcm_bytes, backend_name).
    """
    valid_frames = [f for f in frames if f]
    if not valid_frames:
        return b"", "none"

    if prefer_backend in (None, "ctypes", "libopus"):
        try:
            with CtypesOpusDecoder(sample_rate=sample_rate, channels=channels) as dec:
                pcm_chunks = [dec.decode_frame(f) for f in valid_frames]
            return b"".join(pcm_chunks), "libopus-ctypes"
        except Exception:
            if prefer_backend in ("ctypes", "libopus"):
                raise

    if prefer_backend in (None, "opuslib"):
        try:
            import opuslib  # type: ignore

            dec = opuslib.Decoder(sample_rate, channels)
            pcm_chunks = [dec.decode(f, OPUS_FRAME_PCM_SAMPLES) for f in valid_frames]
            return b"".join(pcm_chunks), "opuslib"
        except Exception:
            if prefer_backend == "opuslib":
                raise

    pcm = decode_frames_via_ffmpeg(valid_frames, sample_rate=sample_rate, channels=channels)
    return pcm, "ffmpeg-oggopus"


def write_wav_16k_mono(
    wav_path: Path,
    pcm_bytes: bytes,
    sample_rate: int = OPUS_SAMPLE_RATE,
    channels: int = OPUS_CHANNELS,
) -> Path:
    """Write 16-bit signed LE PCM bytes to a standard RIFF WAV file."""
    wav_path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(channels)
        wf.setsampwidth(OPUS_SAMPLE_WIDTH)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm_bytes)
    return wav_path


# ---------------------------------------------------------------------------
# BLE audio packet reassembler
# ---------------------------------------------------------------------------
@dataclass
class AudioReassemblyStats:
    packets_received: int = 0
    packets_dropped_invalid: int = 0
    sequence_gaps: int = 0
    unaligned_packets: int = 0
    opus_frames_extracted: int = 0
    opus_bytes_extracted: int = 0
    first_timestamp_utc: int = 0
    last_timestamp_utc: int = 0
    last_packet_seq: Optional[int] = None
    expected_total_packets: int = 0


class AudioStreamReassembler:
    """Collects BLE Notify audio frames (0x0032/0x0033/0x0034), strips the 10B BLE
    header + 6B LE timestamp, and slices 40-byte raw Opus frames.
    """

    def __init__(
        self,
        expected_cmds: Sequence[int] = AUDIO_CMDS,
        frame_size: int = OPUS_FRAME_SIZE,
        on_warning: Optional[Callable[[str], None]] = None,
    ):
        self.expected_cmds = tuple(expected_cmds)
        self.frame_size = frame_size
        self.on_warning = on_warning
        self.frames: List[bytes] = []
        self.stats = AudioReassemblyStats()

    def _warn(self, msg: str) -> None:
        if self.on_warning:
            self.on_warning(msg)

    def feed_raw_ble_packet(self, raw: bytes) -> List[bytes]:
        """Parse a raw BLE notification payload and extract its 40B Opus frames."""
        parsed = parse_frame(raw)
        if parsed is None or parsed.family != "JIANYUN" or parsed.cmd not in self.expected_cmds:
            self.stats.packets_dropped_invalid += 1
            return []
        return self.feed_parsed_frame(parsed)

    def feed_parsed_frame(self, frame: ParsedFrame) -> List[bytes]:
        if frame.family != "JIANYUN" or frame.cmd not in self.expected_cmds:
            self.stats.packets_dropped_invalid += 1
            return []

        self.stats.packets_received += 1
        if frame.total_packets > 0:
            self.stats.expected_total_packets = frame.total_packets

        # Detect sequence gaps (accounting for uint16 wraparound in long realtime streams)
        if self.stats.last_packet_seq is not None:
            expected_next = (self.stats.last_packet_seq + 1) & 0xFFFF
            if frame.current_packet != expected_next and not (
                self.stats.last_packet_seq == 0xFFFF and frame.current_packet == 1
            ):
                self.stats.sequence_gaps += 1
                self._warn(
                    f"Sequence gap: prev={self.stats.last_packet_seq}, got={frame.current_packet}"
                )
        self.stats.last_packet_seq = frame.current_packet

        ts = int(frame.parsed.get("timestamp_utc", 0))
        if ts > 0:
            if self.stats.first_timestamp_utc == 0:
                self.stats.first_timestamp_utc = ts
            self.stats.last_timestamp_utc = ts

        remainder = int(frame.parsed.get("remainder_bytes", 0))
        if remainder != 0:
            self.stats.unaligned_packets += 1
            self._warn(
                f"Audio payload not aligned to {self.frame_size}B: "
                f"payload_len={frame.parsed.get('opus_payload_length')}, remainder={remainder}"
            )

        extracted: List[bytes] = list(frame.parsed.get("opus_frames", []))
        if self.frame_size != OPUS_FRAME_SIZE and len(frame.payload) > 6:
            blob = frame.payload[6:]
            count = len(blob) // self.frame_size
            extracted = [
                blob[i * self.frame_size : (i + 1) * self.frame_size]
                for i in range(count)
            ]

        self.frames.extend(extracted)
        self.stats.opus_frames_extracted += len(extracted)
        self.stats.opus_bytes_extracted += sum(len(f) for f in extracted)
        return extracted

    def feed_raw_opus_bytes(self, blob: bytes) -> List[bytes]:
        """Slice concatenated raw 40-byte Opus frames (e.g. from a .opusraw dump)."""
        if len(blob) < self.frame_size:
            return []
        count = len(blob) // self.frame_size
        rem = len(blob) % self.frame_size
        if rem != 0:
            self.stats.unaligned_packets += 1
            self._warn(f"Raw opus blob trailing {rem} unaligned bytes ignored")
        extracted = [
            blob[i * self.frame_size : (i + 1) * self.frame_size] for i in range(count)
        ]
        self.frames.extend(extracted)
        self.stats.opus_frames_extracted += len(extracted)
        self.stats.opus_bytes_extracted += count * self.frame_size
        return extracted

    def raw_opus_bytes(self) -> bytes:
        return b"".join(self.frames)

    def decode_to_wav(
        self,
        wav_path: Path,
        prefer_backend: Optional[str] = None,
    ) -> Tuple[Path, int, str]:
        """Decode all collected Opus frames and write 16kHz 16-bit Mono WAV.

        Returns (wav_path, pcm_byte_count, backend_name).
        """
        pcm, backend = decode_raw_opus_frames(
            self.frames,
            sample_rate=OPUS_SAMPLE_RATE,
            channels=OPUS_CHANNELS,
            prefer_backend=prefer_backend,
        )
        write_wav_16k_mono(wav_path, pcm, sample_rate=OPUS_SAMPLE_RATE, channels=OPUS_CHANNELS)
        return wav_path, len(pcm), backend


def main() -> None:
    p = argparse.ArgumentParser(
        description="Decode SR116 raw 40B-frame Opus dump (.opusraw) into 16kHz 16-bit Mono WAV."
    )
    p.add_argument("input", type=Path, help="Path to concatenated 40-byte raw Opus file (.opusraw)")
    p.add_argument("output", type=Path, help="Output .wav file path")
    p.add_argument("--frame-size", type=int, default=OPUS_FRAME_SIZE, help="Opus frame size in bytes (default: 40)")
    p.add_argument(
        "--backend",
        choices=("auto", "ctypes", "opuslib", "ffmpeg"),
        default="auto",
        help="Force a specific Opus decoding backend",
    )
    args = p.parse_args()

    raw_bytes = args.input.read_bytes()
    reasm = AudioStreamReassembler(frame_size=args.frame_size, on_warning=lambda m: print(f"[WARN] {m}"))
    reasm.feed_raw_opus_bytes(raw_bytes)
    prefer = None if args.backend == "auto" else args.backend
    out_wav, pcm_len, backend = reasm.decode_to_wav(args.output, prefer_backend=prefer)
    duration_sec = pcm_len / (OPUS_SAMPLE_RATE * OPUS_CHANNELS * OPUS_SAMPLE_WIDTH)
    print(
        f"[+] Decoded {reasm.stats.opus_frames_extracted} frames ({len(raw_bytes)}B) "
        f"-> {out_wav} ({pcm_len}B PCM, {duration_sec:.2f}s) via {backend}"
    )


if __name__ == "__main__":
    main()
