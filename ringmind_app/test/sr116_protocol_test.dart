import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ringmind_app/protocol/opus_ogg_wav.dart';
import 'package:ringmind_app/protocol/sr116_protocol.dart';

void main() {
  group('SR116 BLE Protocol Framing (verified against docs/PROTOCOL.md)', () {
    test('App heartbeat packet matches exact documented hex', () {
      final pkt = Sr116Protocol.cmdAppHeartbeat();
      expect(
        Sr116Protocol.toHex(pkt),
        equals('FE FC 3E 00 01 00 01 00 00 00'),
      );
    });

    test('Control audio mode packets match exact documented hex', () {
      expect(
        Sr116Protocol.toHex(Sr116Protocol.cmdControlAudioMode(1)),
        equals('FE FC 30 00 01 00 01 00 02 00 01 00'),
      );
      expect(
        Sr116Protocol.toHex(Sr116Protocol.cmdControlAudioMode(2)),
        equals('FE FC 30 00 01 00 01 00 02 00 02 00'),
      );
      expect(
        Sr116Protocol.toHex(Sr116Protocol.cmdControlAudioMode(0)),
        equals('FE FC 30 00 01 00 01 00 02 00 00 00'),
      );
    });

    test('Short-video & camera HID toggle packets match documented hex', () {
      expect(
        Sr116Protocol.toHex(Sr116Protocol.cmdSetShortVideoControl(false)),
        equals('FE FC 3B 00 01 00 01 00 01 00 00'),
      );
      expect(
        Sr116Protocol.toHex(Sr116Protocol.cmdSetCameraControl(false)),
        equals('FE FC 46 00 01 00 01 00 01 00 00'),
      );
    });

    test('Parse button press/release (0x0028), heart rate (0x000B), and battery (0x0006)', () {
      final pressRaw = Sr116Protocol.buildJyPacket(JyCmd.buttonEvent, payload: const [0x01]);
      final press = Sr116Protocol.parseFrame(pressRaw)!;
      expect(press.parsed['event_name'], equals('PRESS'));
      expect(press.parsed['button_event'], equals(1));

      final releaseRaw = Sr116Protocol.buildJyPacket(JyCmd.buttonEvent, payload: const [0x02]);
      final rel = Sr116Protocol.parseFrame(releaseRaw)!;
      expect(rel.parsed['event_name'], equals('RELEASE'));
      expect(rel.parsed['button_event'], equals(0));

      final hrRaw = Sr116Protocol.buildJyPacket(
        JyCmd.heartRateReport,
        payload: [...Sr116Protocol.encodeTs6Le(Sr116Protocol.currentDeviceTimestamp()), 95],
      );
      final hr = Sr116Protocol.parseFrame(hrRaw)!;
      expect(hr.parsed['heart_rate'], equals(95));

      final batRaw = Sr116Protocol.buildJyPacket(JyCmd.getBattery, payload: const [86, 1]);
      final bat = Sr116Protocol.parseFrame(batRaw)!;
      expect(bat.parsed['battery_percent'], equals(86));
      expect(bat.parsed['charging'], isTrue);
    });

    test('Parse Type 2 JieTuo battery & heart rate frames cleanly', () {
      final jtBat = Sr116Protocol.buildJtPacket(JtCmd.battery, 1, payload: const [77]);
      final parsed = Sr116Protocol.parseFrame(jtBat)!;
      expect(parsed.family, equals('JIETUO'));
      expect(parsed.parsed['battery_percent'], equals(77));
    });

    test('Reassemble 40B Raw Opus BLE stream + mux OggOpus + build RIFF WAV', () {
      final reasm = AudioStreamReassembler();
      final ts6 = Sr116Protocol.encodeTs6Le(Sr116Protocol.currentDeviceTimestamp());
      final f1 = Uint8List.fromList(List.filled(40, 0xAA));
      final f2 = Uint8List.fromList(List.filled(40, 0xBB));
      final f3 = Uint8List.fromList(List.filled(40, 0xCC));

      final pkt1 = Sr116Protocol.buildJyPacket(
        JyCmd.audioOnlineStream,
        totalPackets: 0,
        currentPacket: 1,
        payload: [...ts6, ...f1, ...f2],
      );
      final pkt2 = Sr116Protocol.buildJyPacket(
        JyCmd.audioOnlineStream,
        totalPackets: 0,
        currentPacket: 2,
        payload: [...ts6, ...f3],
      );

      reasm.feedParsedFrame(Sr116Protocol.parseFrame(pkt1)!);
      reasm.feedParsedFrame(Sr116Protocol.parseFrame(pkt2)!);

      expect(reasm.stats.packetsReceived, equals(2));
      expect(reasm.stats.sequenceGaps, equals(0));
      expect(reasm.stats.opusFramesExtracted, equals(3));
      expect(reasm.stats.estimatedDurationSec, closeTo(0.06, 0.001));

      final ogg = OpusOggWavCodec.muxRawOpusToOgg(reasm.frames);
      expect(ascii.decode(ogg.sublist(0, 4)), equals('OggS'));
      expect(String.fromCharCodes(ogg).contains('OpusHead'), isTrue);
      expect(String.fromCharCodes(ogg).contains('OpusTags'), isTrue);

      final wav = OpusOggWavCodec.buildWavFromPcm16(Uint8List(640));
      expect(ascii.decode(wav.sublist(0, 4)), equals('RIFF'));
      expect(ascii.decode(wav.sublist(8, 12)), equals('WAVE'));
      expect(wav.length, equals(44 + 640));
    });
  });
}
