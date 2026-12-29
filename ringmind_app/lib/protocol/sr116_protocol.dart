import 'dart:typed_data';

/// SR116 / LoraFit BLE protocol framing, constants, and verified packet codecs.
///
/// Direct 1:1 Dart port of verified `docs/PROTOCOL.md` and `src/protocol.py`
/// (backed by decompiled `input/LoraFit.apk` v1.1.23).
///
/// SAFETY RED LINE:
/// High-risk commands (Dialog SUOTA `FEF5`, device reboot/factory reset `0x0027`,
/// device unbind `0x0043`) are intentionally NOT implemented here.
class Sr116Uuid {
  static const String jyServiceFrag = '56ff';
  static const String jyWriteFrag = '33f3';
  static const String jyNotifyFrag = '33f4';

  static const String jtServiceFrag = '6800';
  static const String jtWriteFrag = '6801';
  static const String jtNotifyFrag = '6802';

  static const String batteryServiceFrag = '180f';
  static const String batteryCharFrag = '2a19';
  static const String deviceInfoServiceFrag = '180a';
  static const String serialCharFrag = '2a25';
  static const String hidServiceFrag = '1812';

  static const int jyManufacturerId = 0x594A; // 22858
  static const int jtManufacturerId = 0x05D6; // 1494
}

class Sr116AudioSpec {
  static const int opusFrameSize = 40; // 40 bytes raw Opus CBR frame
  static const int sampleRate = 16000; // 16 kHz
  static const int channels = 1; // Mono
  static const int sampleWidthBytes = 2; // 16-bit signed LE PCM
  static const int framePcmSamples = 320; // 20 ms @ 16 kHz
  static const int framePcmBytes = 640;
  static const int frameDurationMs = 20;
}

/// Verified Type 1 JianYun & shared FE FC command opcodes.
/// Evidence: `defpackage/ue5.java`, `work/jadx_ue5/sources/defpackage/ue5.java`.
class JyCmd {
  static const int setTime = 0x0001;
  static const int getMtu = 0x0003;
  static const int vibrateLed = 0x0004;
  static const int getBattery = 0x0006;
  static const int openHeartRate = 0x0007;
  static const int closeHeartRate = 0x0008;
  static const int getSportStatus = 0x0009;
  static const int pauseResumeSport = 0x000A;
  static const int heartRateReport = 0x000B;
  static const int openCloseTemp = 0x0014;
  static const int tempReport = 0x0015;
  static const int openCloseSpo2 = 0x0017;
  static const int spo2Report = 0x0018;
  static const int spo2Finished = 0x0019;
  static const int setAppInfo = 0x001A;
  static const int multiSportRealtime = 0x001B;
  static const int getStepInfo = 0x001D;
  static const int setAutoHeartRate = 0x001E;
  static const int getStepHistory = 0x0021;
  static const int getSleepHistory = 0x0022;
  static const int getHealthHistory = 0x0024;
  static const int getDeviceInfo = 0x0025;
  static const int controlMultiSport = 0x0026;
  // 0x0027 DEVICE_OPERATION intentionally omitted (reboot/factory reset)
  static const int buttonEvent = 0x0028;
  static const int sendPaste = 0x0029;
  static const int stepHistoryEmpty = 0x002A;
  static const int sleepHistoryEmpty = 0x002B;
  static const int healthHistoryEmpty = 0x002D;
  static const int queryAudioState = 0x002F;
  static const int controlAudioMode = 0x0030;
  static const int pauseResumeAudio = 0x0031;
  static const int audioOnlineStream = 0x0032;
  static const int audioAiDialogStream = 0x0033;
  static const int audioOfflineData = 0x0034;
  static const int audioOfflineEmpty = 0x0035;
  static const int audioOfflineDoneOrClear = 0x0036;
  static const int queryDeviceFeature = 0x0037;
  static const int setShortVideoControl = 0x003B;
  static const int queryShortVideoControl = 0x003C;
  static const int queryOfflineAudioCount = 0x003D;
  static const int appHeartbeat = 0x003E;
  static const int stopOfflineRecord = 0x003F;
  static const int stopOfflineTransfer = 0x0040;
  static const int classicBtReport = 0x0042;
  // 0x0043 REQUEST_DEVICE_UNBIND intentionally omitted
  static const int setCameraControl = 0x0046;
  static const int queryCameraControl = 0x0047;
}

/// Verified Type 2 JieTuo command opcodes (`wb5.java:57-76`).
class JtCmd {
  static const int setTime = 0x01; // child 0x00
  static const int battery = 0x05; // child 0x01
  static const int setAppInfo = 0x11; // child 0x00
  static const int heartRate = 0x20; // child 0x02 open(0)/close(1), child 0x00 report
  static const int spo2 = 0x21; // child 0x02 open(0)/close(1), child 0x00 report
  static const int dailyActivity = 0x25;
  static const int sleep = 0x2A;
}

class JyBroadcastInfo {
  const JyBroadcastInfo({
    required this.productType,
    required this.isSupportHid,
    required this.isSupportClassicBt,
  });

  final int productType;
  final bool isSupportHid;
  final bool isSupportClassicBt;
}

class ParsedFrame {
  const ParsedFrame({
    required this.family,
    required this.cmd,
    this.childCmd,
    this.totalPackets = 1,
    this.currentPacket = 1,
    required this.payload,
    required this.parsed,
    required this.raw,
  });

  final String family; // "JIANYUN" or "JIETUO"
  final int cmd;
  final int? childCmd;
  final int totalPackets;
  final int currentPacket;
  final Uint8List payload;
  final Map<String, dynamic> parsed;
  final Uint8List raw;
}

class Sr116Protocol {
  static const int jyHeaderMagicI16 = -770; // 0xFE 0xFC LE

  /// Encode local wall-clock seconds as pseudo-UTC epoch per `BleCommonUtils.java`.
  static int currentDeviceTimestamp([DateTime? now]) {
    final dt = (now ?? DateTime.now()).toLocal();
    final utcSec = dt.millisecondsSinceEpoch ~/ 1000;
    return utcSec + dt.timeZoneOffset.inSeconds;
  }

  /// Convert device pseudo-UTC timestamp back to real UTC Unix seconds.
  static int deviceTimestampToUtc(int deviceTs, {Duration? timeZoneOffset}) {
    if (deviceTs <= 0) return 0;
    final offsetSec = (timeZoneOffset ?? DateTime.now().timeZoneOffset).inSeconds;
    return deviceTs - offsetSec;
  }

  static Uint8List encodeTs6Le(int deviceTs) {
    final out = Uint8List(6);
    var v = deviceTs;
    for (var i = 0; i < 6; i++) {
      out[i] = v & 0xFF;
      v = v >> 8;
    }
    return out;
  }

  static int decodeTs6LeUtc(Uint8List raw, [int offset = 0]) {
    var devTs = 0;
    for (var i = 0; i < 6; i++) {
      devTs |= (raw[offset + i] & 0xFF) << (8 * i);
    }
    return deviceTimestampToUtc(devTs);
  }

  static int decodeTs4LeUtc(Uint8List raw, [int offset = 0]) {
    final bd = ByteData.sublistView(raw, offset, offset + 4);
    return deviceTimestampToUtc(bd.getUint32(0, Endian.little));
  }

  /// Parse JianYun manufacturer data (`0x594A`, `rf0.java:617-623`).
  static JyBroadcastInfo? parseJyBroadcastInfo(List<int> mfrData) {
    if (mfrData.length < 14) return null;
    final flags = mfrData[12];
    final productType = mfrData[13] & 0xFF;
    return JyBroadcastInfo(
      productType: productType,
      isSupportHid: (flags & 0x01) != 0,
      isSupportClassicBt: (flags & 0x02) != 0,
    );
  }

  /// Check JieTuo advertising signature (`0x05D6` ending with `68 00`).
  static bool isJietuoManufacturerData(int mfrId, List<int> mfrData) {
    return mfrId == Sr116Uuid.jtManufacturerId &&
        mfrData.length >= 2 &&
        mfrData[mfrData.length - 2] == 0x68 &&
        mfrData[mfrData.length - 1] == 0x00;
  }

  /// Build Type 1 / shared `FE FC` frame (10B header + payload, no CRC).
  static Uint8List buildJyPacket(
    int cmd, {
    List<int> payload = const [],
    int totalPackets = 1,
    int currentPacket = 1,
  }) {
    final out = Uint8List(10 + payload.length);
    final bd = ByteData.sublistView(out);
    out[0] = 0xFE;
    out[1] = 0xFC;
    bd.setUint16(2, cmd & 0xFFFF, Endian.little);
    bd.setUint16(4, totalPackets & 0xFFFF, Endian.little);
    bd.setUint16(6, currentPacket & 0xFFFF, Endian.little);
    bd.setUint16(8, payload.length & 0xFFFF, Endian.little);
    if (payload.isNotEmpty) {
      out.setRange(10, 10 + payload.length, payload);
    }
    return out;
  }

  /// Build Type 2 JieTuo frame (`[totalLen u16 LE][cmd u8][child u8][payload]`, no CRC).
  static Uint8List buildJtPacket(int cmd, int childCmd, {List<int> payload = const []}) {
    final totalLen = 4 + payload.length;
    final out = Uint8List(totalLen);
    final bd = ByteData.sublistView(out);
    bd.setUint16(0, totalLen & 0xFFFF, Endian.little);
    out[2] = cmd & 0xFF;
    out[3] = childCmd & 0xFF;
    if (payload.isNotEmpty) {
      out.setRange(4, totalLen, payload);
    }
    return out;
  }

  static String describeAudioState(int state) {
    if (state == 0) return '空闲';
    final labels = <String>[];
    if ((state & 0x01) != 0) labels.add('在线录音中');
    if ((state & 0x02) != 0) labels.add('在线录音暂停');
    if ((state & 0x04) != 0) labels.add('AI对话推流');
    if ((state & 0x08) != 0) labels.add('AI对话暂停');
    if ((state & 0x10) != 0) labels.add('离线录音中');
    if ((state & 0x20) != 0) labels.add('离线同步中');
    if ((state & 0x40) != 0) labels.add('离线录音完成');
    return labels.isEmpty ? '未知(0x${state.toRadixString(16).toUpperCase()})' : labels.join(' / ');
  }

  static String toHex(List<int> bytes) => bytes
      .map((b) => (b & 0xFF).toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(' ');

  static Map<String, dynamic> parseAudioPayload(Uint8List payload) {
    final info = <String, dynamic>{
      'packet_data_length': payload.length,
      'opus_frame_size': Sr116AudioSpec.opusFrameSize,
    };
    if (payload.length < 6) {
      info['timestamp_utc'] = 0;
      info['frame_count'] = 0;
      info['opus_frames'] = <Uint8List>[];
      info['remainder_bytes'] = 0;
      return info;
    }
    info['timestamp_utc'] = decodeTs6LeUtc(payload, 0);
    final opusLen = payload.length - 6;
    final frameCount = opusLen ~/ Sr116AudioSpec.opusFrameSize;
    final remainder = opusLen % Sr116AudioSpec.opusFrameSize;
    final frames = <Uint8List>[];
    for (var i = 0; i < frameCount; i++) {
      final start = 6 + i * Sr116AudioSpec.opusFrameSize;
      frames.add(Uint8List.fromList(
        payload.sublist(start, start + Sr116AudioSpec.opusFrameSize),
      ));
    }
    info['opus_payload_length'] = opusLen;
    info['frame_count'] = frameCount;
    info['remainder_bytes'] = remainder;
    info['opus_frames'] = frames;
    return info;
  }

  /// Auto-detect and parse an incoming BLE Notify frame (`FE FC` vs JieTuo).
  static ParsedFrame? parseFrame(List<int> rawList) {
    if (rawList.length < 4) return null;
    final raw = rawList is Uint8List ? rawList : Uint8List.fromList(rawList);
    final bd = ByteData.sublistView(raw);

    if (raw[0] == 0xFE && raw[1] == 0xFC) {
      if (raw.length < 10) return null;
      final cmd = bd.getUint16(2, Endian.little);
      final totalPkts = bd.getUint16(4, Endian.little);
      final curPkt = bd.getUint16(6, Endian.little);
      final dataLen = bd.getUint16(8, Endian.little);
      if (raw.length != 10 + dataLen) return null;
      final payload = Uint8List.sublistView(raw, 10);
      final parsed = _decodeJyPayload(cmd, totalPkts, curPkt, payload);
      return ParsedFrame(
        family: 'JIANYUN',
        cmd: cmd,
        totalPackets: totalPkts,
        currentPacket: curPkt,
        payload: payload,
        parsed: parsed,
        raw: raw,
      );
    }

    final frameLen = bd.getUint16(0, Endian.little);
    if (frameLen == raw.length) {
      final cmd = raw[2];
      final childCmd = raw[3];
      final payload = Uint8List.sublistView(raw, 4);
      final parsed = _decodeJtPayload(cmd, childCmd, payload);
      return ParsedFrame(
        family: 'JIETUO',
        cmd: cmd,
        childCmd: childCmd,
        payload: payload,
        parsed: parsed,
        raw: raw,
      );
    }
    return null;
  }

  static Map<String, dynamic> _decodeJyPayload(
    int cmd,
    int totalPkts,
    int curPkt,
    Uint8List payload,
  ) {
    final out = <String, dynamic>{};
    final bd = payload.isNotEmpty ? ByteData.sublistView(payload) : null;

    if (cmd == JyCmd.setTime && payload.length >= 7 && bd != null) {
      out.addAll({
        'year': bd.getUint16(0, Endian.little),
        'month': payload[2],
        'day': payload[3],
        'hour': payload[4],
        'minute': payload[5],
        'second': payload[6],
      });
    } else if (cmd == JyCmd.getBattery && payload.length >= 2) {
      out['battery_percent'] = payload[0];
      out['charging'] = payload[1] != 0;
    } else if (cmd == JyCmd.heartRateReport && payload.length >= 7) {
      out['timestamp_utc'] = decodeTs6LeUtc(payload, 0);
      out['heart_rate'] = payload[6];
    } else if (cmd == JyCmd.tempReport && payload.length >= 13 && bd != null) {
      out['timestamp_utc'] = decodeTs6LeUtc(payload, 0);
      final rawTemp = bd.getInt16(6, Endian.little);
      out['temperature_raw'] = rawTemp;
      out['temperature_celsius'] = rawTemp / 100.0;
    } else if (cmd == JyCmd.spo2Report && payload.length >= 7) {
      out['timestamp_utc'] = decodeTs6LeUtc(payload, 0);
      out['spo2'] = payload[6];
    } else if (cmd == JyCmd.spo2Finished) {
      out['spo2_finished'] = true;
    } else if (cmd == JyCmd.getStepInfo && payload.length >= 14 && bd != null) {
      out['timestamp_utc'] = decodeTs6LeUtc(payload, 0);
      out['steps'] = bd.getUint32(6, Endian.little);
      out['calories'] = bd.getUint16(10, Endian.little);
      out['distance'] = bd.getUint16(12, Endian.little);
    } else if (cmd == JyCmd.getSleepHistory && payload.length >= 8) {
      final records = <Map<String, dynamic>>[];
      for (var i = 0; i + 8 <= payload.length; i += 8) {
        records.add({
          'timestamp_utc': decodeTs6LeUtc(payload, i),
          'sleep_quality': payload[i + 6],
          'move_intensity': payload[i + 7],
        });
      }
      out['sleep_records'] = records;
    } else if (cmd == JyCmd.getHealthHistory && payload.length >= 14 && bd != null) {
      final records = <Map<String, dynamic>>[];
      for (var i = 0; i + 14 <= payload.length; i += 14) {
        records.add({
          'timestamp_utc': decodeTs6LeUtc(payload, i),
          'heart_rate': payload[i + 6],
          'spo2': payload[i + 7],
          'temp_celsius': bd.getInt16(i + 8, Endian.little) / 10.0,
        });
      }
      out['health_records'] = records;
    } else if (cmd == JyCmd.getDeviceInfo && payload.length >= 12 && bd != null) {
      final fwVer = bd.getUint16(0, Endian.little);
      final mac = payload
          .sublist(2, 8)
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(':');
      final mfrCode = bd.getUint16(8, Endian.little);
      final modelCode = bd.getUint16(10, Endian.little);
      out.addAll({
        'firmware_version': fwVer,
        'mac_address': mac,
        'manufacturer_code': mfrCode.toRadixString(16).padLeft(4, '0').toUpperCase(),
        'product_model': modelCode.toRadixString(16).padLeft(4, '0').toUpperCase(),
      });
    } else if (cmd == JyCmd.buttonEvent && payload.isNotEmpty) {
      final rawBtn = payload[0];
      out['raw_button_value'] = rawBtn;
      out['button_event'] = rawBtn == 1 ? 1 : (rawBtn == 2 ? 0 : -1);
      out['event_name'] = rawBtn == 1
          ? 'PRESS'
          : (rawBtn == 2 ? 'RELEASE' : 'UNKNOWN(0x${rawBtn.toRadixString(16).toUpperCase()})');
    } else if (cmd == JyCmd.queryAudioState && payload.length >= 2) {
      out['audio_state'] = payload[0];
      out['ext_value'] = payload[1];
      out['audio_state_desc'] = describeAudioState(payload[0]);
    } else if ((cmd == JyCmd.controlAudioMode || cmd == JyCmd.pauseResumeAudio) &&
        payload.length >= 2) {
      out['action'] = payload[0];
      out['final_state'] = payload[1];
      out['final_state_desc'] = describeAudioState(payload[1]);
    } else if (cmd == JyCmd.audioOnlineStream ||
        cmd == JyCmd.audioAiDialogStream ||
        cmd == JyCmd.audioOfflineData) {
      out['streaming'] = totalPkts == 0;
      out['audio_source'] = cmd == JyCmd.audioOnlineStream
          ? 'ONLINE_RECORDING'
          : (cmd == JyCmd.audioAiDialogStream ? 'AI_DIALOG' : 'OFFLINE_SYNC');
      out.addAll(parseAudioPayload(payload));
    } else if (cmd == JyCmd.audioOfflineEmpty) {
      out['offline_empty'] = true;
    } else if (cmd == JyCmd.audioOfflineDoneOrClear && payload.length >= 2 && bd != null) {
      out['remaining_file_count'] = bd.getUint16(0, Endian.little);
    } else if (cmd == JyCmd.queryDeviceFeature && payload.length >= 2) {
      out['remote_recording_enabled'] = payload[0] != 0;
      out['recording_storage_enabled'] = payload[1] != 0;
      if (payload.length >= 3) out['classic_bt_supported'] = payload[2] != 0;
      if (payload.length >= 4) out['alarm_supported'] = payload[3] != 0;
    } else if ((cmd == JyCmd.setShortVideoControl || cmd == JyCmd.queryShortVideoControl) &&
        payload.isNotEmpty) {
      final v = payload[0];
      out['short_video_value'] = v;
      if (v == 0 || v == 1) out['short_video_enabled'] = v == 1;
    } else if ((cmd == JyCmd.setCameraControl || cmd == JyCmd.queryCameraControl) &&
        payload.isNotEmpty) {
      final v = payload[0];
      out['camera_control_value'] = v;
      if (v == 0 || v == 1) out['camera_control_enabled'] = v == 1;
    } else if (cmd == JyCmd.queryOfflineAudioCount && payload.length >= 2 && bd != null) {
      out['offline_file_count'] = bd.getUint16(0, Endian.little);
    } else if (cmd == JyCmd.classicBtReport && payload.length >= 8) {
      out['android_connect_request'] = payload[0] == 1;
      out['ios_connect_request'] = payload[1] == 1;
      out['classic_bt_address'] = payload
          .sublist(2, 8)
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(':');
    }

    return out;
  }

  static Map<String, dynamic> _decodeJtPayload(int cmd, int childCmd, Uint8List payload) {
    final out = <String, dynamic>{'child_cmd': childCmd};
    final bd = payload.isNotEmpty ? ByteData.sublistView(payload) : null;
    if (cmd == JtCmd.battery && payload.isNotEmpty) {
      out['battery_percent'] = payload[0];
    } else if (cmd == JtCmd.heartRate && childCmd == 0 && payload.length >= 8) {
      out['timestamp_utc'] = decodeTs4LeUtc(payload, 0);
      out['heart_rate'] = payload[4];
    } else if (cmd == JtCmd.spo2 && childCmd == 0 && payload.length >= 8) {
      out['timestamp_utc'] = decodeTs4LeUtc(payload, 0);
      out['spo2'] = payload[4];
    } else if (cmd == JtCmd.dailyActivity && childCmd == 0 && payload.length >= 12 && bd != null) {
      out['timestamp_utc'] = decodeTs4LeUtc(payload, 0);
      final steps = bd.getUint32(4, Endian.little);
      final calRaw = bd.getUint16(8, Endian.little);
      final distRaw = bd.getUint16(10, Endian.little);
      out['steps'] = steps;
      out['calories'] = calRaw == 0xFFFF ? 0 : calRaw ~/ 10;
      out['distance'] = distRaw == 0xFFFF ? 0 : distRaw;
    }
    return out;
  }

  // -------------------------------------------------------------------------
  // Verified SAFE Command Builders (Zero OTA / Zero Factory Reset / Zero Unbind)
  // -------------------------------------------------------------------------

  static Uint8List cmdSetTime({int protocolType = 1, int? deviceTs}) {
    final ts = deviceTs ?? currentDeviceTimestamp();
    if (protocolType == 2) {
      final tzMin = DateTime.now().timeZoneOffset.inMinutes;
      final payload = Uint8List(6);
      final bd = ByteData.sublistView(payload);
      bd.setUint32(0, ts & 0xFFFFFFFF, Endian.little);
      bd.setInt16(4, tzMin, Endian.little);
      return buildJtPacket(JtCmd.setTime, 0, payload: payload);
    }
    return buildJyPacket(JyCmd.setTime, payload: [...encodeTs6Le(ts), 0x00]);
  }

  static Uint8List cmdSetAppInfo({int protocolType = 1, required List<int> appId12Bytes}) {
    if (protocolType == 2) {
      return buildJtPacket(JtCmd.setAppInfo, 0, payload: const [100, 0, 1]); // iOS=1
    }
    final id12 = appId12Bytes.length >= 12
        ? appId12Bytes.sublist(0, 12)
        : [...appId12Bytes, ...List<int>.filled(12 - appId12Bytes.length, 0)];
    return buildJyPacket(JyCmd.setAppInfo, payload: [0x00, ...id12]);
  }

  static Uint8List cmdVibrateLed({int times = 2}) =>
      buildJyPacket(JyCmd.vibrateLed, payload: [times.clamp(1, 10)]);

  static Uint8List cmdGetBattery({int protocolType = 1}) => protocolType == 2
      ? buildJtPacket(JtCmd.battery, 1)
      : buildJyPacket(JyCmd.getBattery, payload: const [0x00, 0x00]);

  static Uint8List cmdGetDeviceInfo() => buildJyPacket(JyCmd.getDeviceInfo);

  static Uint8List cmdQueryDeviceFeature() =>
      buildJyPacket(JyCmd.queryDeviceFeature, payload: const [0x00, 0x00]);

  static Uint8List cmdAppHeartbeat() => buildJyPacket(JyCmd.appHeartbeat);

  static Uint8List cmdQueryAudioState() =>
      buildJyPacket(JyCmd.queryAudioState, payload: const [0x00, 0x00]);

  /// action: 0=stop, 1=online_recording(0x32), 2=ai_dialog(0x33)
  static Uint8List cmdControlAudioMode(int action) {
    if (action < 0 || action > 2) {
      throw ArgumentError('action must be 0 (stop), 1 (online), or 2 (ai_dialog)');
    }
    return buildJyPacket(JyCmd.controlAudioMode, payload: [action, 0x00]);
  }

  static Uint8List cmdPauseResumeAudio({required bool resume}) =>
      buildJyPacket(JyCmd.pauseResumeAudio, payload: [resume ? 1 : 0, 0x00]);

  static Uint8List cmdQueryOfflineAudioCount() =>
      buildJyPacket(JyCmd.queryOfflineAudioCount);

  static Uint8List cmdStopOfflineTransfer() =>
      buildJyPacket(JyCmd.stopOfflineTransfer);

  static Uint8List cmdGetOfflineAudioData() =>
      buildJyPacket(JyCmd.audioOfflineData);

  /// Only send when user explicitly enabled clearing verified synced files.
  static Uint8List cmdClearOfflineAudioData(int remainingFileCount) {
    final p = Uint8List(2);
    ByteData.sublistView(p).setUint16(0, remainingFileCount & 0xFFFF, Endian.little);
    return buildJyPacket(JyCmd.audioOfflineDoneOrClear, payload: p);
  }

  static Uint8List cmdStopOfflineRecord() =>
      buildJyPacket(JyCmd.stopOfflineRecord);

  static Uint8List cmdQueryShortVideoControl() =>
      buildJyPacket(JyCmd.queryShortVideoControl);

  static Uint8List cmdSetShortVideoControl(bool enabled) =>
      buildJyPacket(JyCmd.setShortVideoControl, payload: [enabled ? 1 : 0]);

  static Uint8List cmdQueryCameraControl() =>
      buildJyPacket(JyCmd.queryCameraControl);

  static Uint8List cmdSetCameraControl(bool enabled) =>
      buildJyPacket(JyCmd.setCameraControl, payload: [enabled ? 1 : 0]);

  static Uint8List cmdSendPaste() =>
      buildJyPacket(JyCmd.sendPaste, payload: const [0x01]);

  static Uint8List cmdOpenHeartRate({int protocolType = 1}) => protocolType == 2
      ? buildJtPacket(JtCmd.heartRate, 2, payload: const [0x00])
      : buildJyPacket(JyCmd.openHeartRate);

  static Uint8List cmdCloseHeartRate({int protocolType = 1}) => protocolType == 2
      ? buildJtPacket(JtCmd.heartRate, 2, payload: const [0x01])
      : buildJyPacket(JyCmd.closeHeartRate);

  static Uint8List cmdOpenCloseSpo2(bool open, {int protocolType = 1}) => protocolType == 2
      ? buildJtPacket(JtCmd.spo2, 2, payload: [open ? 0x00 : 0x01])
      : buildJyPacket(JyCmd.openCloseSpo2, payload: [open ? 0x01 : 0x00]);

  static Uint8List cmdOpenCloseTemp(bool open) =>
      buildJyPacket(JyCmd.openCloseTemp, payload: [open ? 0x01 : 0x00]);

  static Uint8List cmdGetStepInfo() => buildJyPacket(JyCmd.getStepInfo);

  static Uint8List cmdGetStepHistory({int dayOffset = 0}) =>
      buildJyPacket(JyCmd.getStepHistory, payload: [dayOffset & 0xFF]);

  static Uint8List cmdGetSleepHistory({int dayOffset = 0}) =>
      buildJyPacket(JyCmd.getSleepHistory, payload: [dayOffset & 0xFF]);

  static Uint8List cmdGetHealthHistory({int dayOffset = 0}) =>
      buildJyPacket(JyCmd.getHealthHistory, payload: [dayOffset & 0xFF]);

  static Uint8List cmdControlMultiSport(int mode) =>
      buildJyPacket(JyCmd.controlMultiSport, payload: [mode & 0xFF]);
}
