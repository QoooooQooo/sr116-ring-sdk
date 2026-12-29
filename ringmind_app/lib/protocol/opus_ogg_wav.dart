import 'dart:convert';
import 'dart:typed_data';

import 'sr116_protocol.dart';

/// Statistics captured while reassembling BLE Opus audio packets.
class AudioReassemblyStats {
  int packetsReceived = 0;
  int packetsDroppedInvalid = 0;
  int sequenceGaps = 0;
  int unalignedPackets = 0;
  int opusFramesExtracted = 0;
  int opusBytesExtracted = 0;
  int firstTimestampUtc = 0;
  int lastTimestampUtc = 0;
  int? lastPacketSeq;
  int expectedTotalPackets = 0;

  double get estimatedDurationSec =>
      (opusFramesExtracted * Sr116AudioSpec.frameDurationMs) / 1000.0;
}

/// Reassembles incoming SR116 BLE audio packets (`0x0032` / `0x0033` / `0x0034`),
/// strips the 10B BLE header + 6B LE timestamp, and slices 40-byte raw Opus frames.
class AudioStreamReassembler {
  AudioStreamReassembler({
    this.expectedCmds = const [
      JyCmd.audioOnlineStream,
      JyCmd.audioAiDialogStream,
      JyCmd.audioOfflineData,
    ],
    this.frameSize = Sr116AudioSpec.opusFrameSize,
    this.onWarning,
  });

  final List<int> expectedCmds;
  final int frameSize;
  final void Function(String message)? onWarning;

  final List<Uint8List> frames = [];
  final AudioReassemblyStats stats = AudioReassemblyStats();

  List<Uint8List> feedParsedFrame(ParsedFrame frame) {
    if (frame.family != 'JIANYUN' || !expectedCmds.contains(frame.cmd)) {
      stats.packetsDroppedInvalid++;
      return const [];
    }

    stats.packetsReceived++;
    if (frame.totalPackets > 0) {
      stats.expectedTotalPackets = frame.totalPackets;
    }

    if (stats.lastPacketSeq != null) {
      final expectedNext = (stats.lastPacketSeq! + 1) & 0xFFFF;
      final wrapped = stats.lastPacketSeq == 0xFFFF && frame.currentPacket == 1;
      if (frame.currentPacket != expectedNext && !wrapped) {
        stats.sequenceGaps++;
        onWarning?.call(
          'BLE audio sequence gap: prev=${stats.lastPacketSeq}, got=${frame.currentPacket}',
        );
      }
    }
    stats.lastPacketSeq = frame.currentPacket;

    final ts = (frame.parsed['timestamp_utc'] as int?) ?? 0;
    if (ts > 0) {
      if (stats.firstTimestampUtc == 0) stats.firstTimestampUtc = ts;
      stats.lastTimestampUtc = ts;
    }

    final remainder = (frame.parsed['remainder_bytes'] as int?) ?? 0;
    if (remainder != 0) {
      stats.unalignedPackets++;
      onWarning?.call('Unaligned Opus payload remainder=$remainder bytes');
    }

    final extracted = (frame.parsed['opus_frames'] as List<Uint8List>?) ?? const [];
    frames.addAll(extracted);
    stats.opusFramesExtracted += extracted.length;
    for (final f in extracted) {
      stats.opusBytesExtracted += f.length;
    }
    return extracted;
  }

  Uint8List toConcatenatedRawOpus() {
    final builder = BytesBuilder(copy: false);
    for (final f in frames) {
      builder.add(f);
    }
    return builder.toBytes();
  }
}

/// Pure-Dart RFC 7845 OggOpus muxer + RIFF 16kHz 16-bit Mono WAV encoder.
///
/// Storing compact RFC 7845 `.ogg` on phone disk takes only ~120 KB/min
/// (16x smaller than 16kHz WAV), while still allowing on-demand PCM/WAV
/// decoding for offline ASR and user export.
class OpusOggWavCodec {
  static final List<int> _oggCrcTable = _buildOggCrcTable();

  static List<int> _buildOggCrcTable() {
    final table = List<int>.filled(256, 0);
    for (var i = 0; i < 256; i++) {
      var r = i << 24;
      for (var j = 0; j < 8; j++) {
        if ((r & 0x80000000) != 0) {
          r = ((r << 1) ^ 0x04C11DB7) & 0xFFFFFFFF;
        } else {
          r = (r << 1) & 0xFFFFFFFF;
        }
      }
      table[i] = r;
    }
    return table;
  }

  static int _oggCrc32(Uint8List data) {
    var crc = 0;
    for (final b in data) {
      crc = ((crc << 8) ^ _oggCrcTable[((crc >> 24) ^ b) & 0xFF]) & 0xFFFFFFFF;
    }
    return crc;
  }

  static Uint8List _makeOggPage({
    required List<Uint8List> packets,
    required int granulePos,
    required int serial,
    required int pageSeq,
    required int headerType,
  }) {
    final lacing = <int>[];
    final body = BytesBuilder(copy: false);
    for (final pkt in packets) {
      var rem = pkt.length;
      while (rem >= 255) {
        lacing.add(255);
        rem -= 255;
      }
      lacing.add(rem);
      body.add(pkt);
    }

    final bodyBytes = body.toBytes();
    final page = Uint8List(27 + lacing.length + bodyBytes.length);
    final bd = ByteData.sublistView(page);
    page.setRange(0, 4, ascii.encode('OggS'));
    page[4] = 0; // version
    page[5] = headerType & 0xFF;
    bd.setInt64(6, granulePos, Endian.little);
    bd.setUint32(14, serial & 0xFFFFFFFF, Endian.little);
    bd.setUint32(18, pageSeq & 0xFFFFFFFF, Endian.little);
    bd.setUint32(22, 0, Endian.little); // CRC placeholder
    page[26] = lacing.length & 0xFF;
    page.setRange(27, 27 + lacing.length, lacing);
    page.setRange(27 + lacing.length, page.length, bodyBytes);

    final crc = _oggCrc32(page);
    bd.setUint32(22, crc, Endian.little);
    return page;
  }

  /// Wrap raw 40B Opus frames into a valid RFC 7845 OggOpus stream.
  static Uint8List muxRawOpusToOgg(
    List<Uint8List> frames, {
    int sampleRate = Sr116AudioSpec.sampleRate,
    int channels = Sr116AudioSpec.channels,
    int frameDurationMs = Sr116AudioSpec.frameDurationMs,
  }) {
    const serial = 0x53523136; // "SR16"
    final opusHead = Uint8List(19);
    final headBd = ByteData.sublistView(opusHead);
    opusHead.setRange(0, 8, ascii.encode('OpusHead'));
    opusHead[8] = 1; // version
    opusHead[9] = channels;
    headBd.setUint16(10, 0, Endian.little); // pre-skip
    headBd.setUint32(12, sampleRate, Endian.little);
    headBd.setInt16(16, 0, Endian.little); // output gain
    opusHead[18] = 0; // mapping family

    final vendor = ascii.encode('ringmind-sr116');
    final opusTags = Uint8List(8 + 4 + vendor.length + 4);
    final tagsBd = ByteData.sublistView(opusTags);
    opusTags.setRange(0, 8, ascii.encode('OpusTags'));
    tagsBd.setUint32(8, vendor.length, Endian.little);
    opusTags.setRange(12, 12 + vendor.length, vendor);
    tagsBd.setUint32(12 + vendor.length, 0, Endian.little);

    final out = BytesBuilder(copy: false);
    out.add(_makeOggPage(
      packets: [opusHead],
      granulePos: 0,
      serial: serial,
      pageSeq: 0,
      headerType: 0x02, // BOS
    ));
    out.add(_makeOggPage(
      packets: [opusTags],
      granulePos: 0,
      serial: serial,
      pageSeq: 1,
      headerType: 0x00,
    ));

    // RFC 7845 granule clock is always 48 kHz (20 ms = 960 ticks).
    final granuleStep = (48000 * frameDurationMs) ~/ 1000;
    var granule = 0;
    var pageSeq = 2;
    const batchSize = 50; // 1 second per page

    if (frames.isEmpty) {
      out.add(_makeOggPage(
        packets: const [],
        granulePos: 0,
        serial: serial,
        pageSeq: pageSeq,
        headerType: 0x04, // EOS
      ));
      return out.toBytes();
    }

    for (var start = 0; start < frames.length; start += batchSize) {
      final end = (start + batchSize < frames.length) ? start + batchSize : frames.length;
      final batch = frames.sublist(start, end);
      granule += granuleStep * batch.length;
      final isLast = end >= frames.length;
      out.add(_makeOggPage(
        packets: batch,
        granulePos: granule,
        serial: serial,
        pageSeq: pageSeq,
        headerType: isLast ? 0x04 : 0x00,
      ));
      pageSeq++;
    }

    return out.toBytes();
  }

  /// Build a standard RIFF 16-bit Signed LE PCM WAV file from raw PCM bytes.
  static Uint8List buildWavFromPcm16(
    Uint8List pcmBytes, {
    int sampleRate = Sr116AudioSpec.sampleRate,
    int channels = Sr116AudioSpec.channels,
  }) {
    const bitsPerSample = 16;
    final byteRate = sampleRate * channels * (bitsPerSample ~/ 8);
    final blockAlign = channels * (bitsPerSample ~/ 8);
    final dataSize = pcmBytes.length;
    final fileSizeMinus8 = 36 + dataSize;

    final out = Uint8List(44 + dataSize);
    final bd = ByteData.sublistView(out);
    out.setRange(0, 4, ascii.encode('RIFF'));
    bd.setUint32(4, fileSizeMinus8, Endian.little);
    out.setRange(8, 12, ascii.encode('WAVE'));
    out.setRange(12, 16, ascii.encode('fmt '));
    bd.setUint32(16, 16, Endian.little); // PCM fmt chunk size
    bd.setUint16(20, 1, Endian.little); // PCM format = 1
    bd.setUint16(22, channels, Endian.little);
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, byteRate, Endian.little);
    bd.setUint16(32, blockAlign, Endian.little);
    bd.setUint16(34, bitsPerSample, Endian.little);
    out.setRange(36, 40, ascii.encode('data'));
    bd.setUint32(40, dataSize, Endian.little);
    out.setRange(44, 44 + dataSize, pcmBytes);
    return out;
  }

  /// Convert signed Int16 PCM samples into little-endian bytes.
  static Uint8List int16ToBytesLe(Int16List samples) {
    final out = Uint8List(samples.length * 2);
    final bd = ByteData.sublistView(out);
    for (var i = 0; i < samples.length; i++) {
      bd.setInt16(i * 2, samples[i], Endian.little);
    }
    return out;
  }
}
