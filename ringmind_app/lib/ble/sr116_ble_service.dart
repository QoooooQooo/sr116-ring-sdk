import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;

import '../models/ring_models.dart';
import '../protocol/opus_ogg_wav.dart';
import '../protocol/sr116_protocol.dart';

class SyncedAudioBatch {
  const SyncedAudioBatch({
    required this.sourceType,
    required this.startTime,
    required this.endTime,
    required this.opusFrames,
    required this.remainingOnRing,
  });

  final String sourceType; // "OFFLINE_SYNC" | "ONLINE_RECORDING" | "AI_DIALOG"
  final DateTime startTime;
  final DateTime endTime;
  final List<Uint8List> opusFrames;
  final int remainingOnRing;
}

/// Complete SR116 BLE service (`flutter_blue_plus`) supporting both Type 1 (`56FF`)
/// and Type 2 (`6800`) protocols, auto-reconnect, 2s keepalive heartbeat, offline sync
/// state machine, touch/HID controls, health telemetry, and native `libopus` decoding.
///
/// SAFETY: High-risk OTA (`FEF5`), factory reset (`0x0027`), and unbind (`0x0043`)
/// are strictly absent.
class Sr116BleService extends ChangeNotifier {
  RingDeviceState deviceState = const RingDeviceState();
  HealthTelemetryState healthState = const HealthTelemetryState();

  final List<DiscoveredRing> discoveredRings = [];
  final List<BleLogEntry> logs = [];
  bool isScanning = false;
  bool longPressAutoRecord = true;
  bool autoClearRingFlashAfterSync = false; // Safe default: NEVER auto-delete ring flash
  bool _opusInitialized = false;

  /// Fired whenever a live or offline Opus recording batch finishes transferring.
  void Function(SyncedAudioBatch batch)? onAudioBatchReady;

  BluetoothDevice? _device;
  BluetoothCharacteristic? _writeChar;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _notifySub;
  StreamSubscription<List<int>>? _batterySub;
  Timer? _heartbeatTimer;

  AudioStreamReassembler? _liveReassembler;
  AudioStreamReassembler? _offlineReassembler;
  DateTime? _liveStartTime;
  int _expectedOfflineTotalFiles = 0;
  int _syncedOfflineFilesCount = 0;

  // -------------------------------------------------------------------------
  // Native libopus initialization & decoding
  // -------------------------------------------------------------------------
  Future<bool> ensureOpusLoaded() async {
    if (_opusInitialized) return true;
    try {
      initOpus(await opus_flutter.load());
      _opusInitialized = true;
      _log('INFO', '', 'Native libopus loaded: ${getOpusVersion()}');
      return true;
    } catch (e) {
      _log('WARN', '', 'libopus unavailable on this host ($e); raw OggOpus storage still active');
      return false;
    }
  }

  /// Decode 40-byte raw Opus frames to 16kHz 16-bit Signed LE PCM bytes via native libopus.
  Future<Uint8List?> decodeOpusFramesToPcm16(List<Uint8List> frames) async {
    if (frames.isEmpty) return Uint8List(0);
    final loaded = await ensureOpusLoaded();
    if (!loaded) return null;

    final decoder = SimpleOpusDecoder(
      sampleRate: Sr116AudioSpec.sampleRate,
      channels: Sr116AudioSpec.channels,
    );
    try {
      final out = BytesBuilder(copy: false);
      for (final frame in frames) {
        if (frame.isEmpty) continue;
        final pcmSamples = decoder.decode(input: frame);
        out.add(OpusOggWavCodec.int16ToBytesLe(pcmSamples));
      }
      return out.toBytes();
    } catch (e) {
      _log('WARN', '', 'Opus decode error: $e');
      return null;
    } finally {
      decoder.destroy();
    }
  }

  // -------------------------------------------------------------------------
  // BLE Scanning
  // -------------------------------------------------------------------------
  Future<void> startScan({Duration timeout = const Duration(seconds: 10)}) async {
    if (isScanning) return;
    discoveredRings.clear();
    isScanning = true;
    _log('INFO', '', '开始扫描附近 SR116 蓝牙设备...');
    notifyListeners();

    await _scanSub?.cancel();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      final mapped = <DiscoveredRing>[];
      for (final r in results) {
        final name = r.device.platformName.isNotEmpty
            ? r.device.platformName
            : r.advertisementData.advName;
        final mfrMap = r.advertisementData.manufacturerData;
        final svcUuids =
            r.advertisementData.serviceUuids.map((u) => u.str.toLowerCase()).toList();

        var isCandidate = false;
        var hint = 'BLE 设备';
        var supportHid = false;
        var supportClassic = false;
        int? productType;

        if (mfrMap.containsKey(Sr116Uuid.jyManufacturerId)) {
          isCandidate = true;
          hint = 'SR116 · JianYun (Type 1)';
          final info = Sr116Protocol.parseJyBroadcastInfo(
            mfrMap[Sr116Uuid.jyManufacturerId]!,
          );
          if (info != null) {
            supportHid = info.isSupportHid;
            supportClassic = info.isSupportClassicBt;
            productType = info.productType;
          }
        } else if (mfrMap.containsKey(Sr116Uuid.jtManufacturerId) &&
            Sr116Protocol.isJietuoManufacturerData(
              Sr116Uuid.jtManufacturerId,
              mfrMap[Sr116Uuid.jtManufacturerId]!,
            )) {
          isCandidate = true;
          hint = 'SR116 · JieTuo (Type 2)';
        } else if (svcUuids.any(
          (u) => u.contains(Sr116Uuid.jyServiceFrag) || u.contains(Sr116Uuid.jtServiceFrag),
        )) {
          isCandidate = true;
          hint = 'SR116 候选服务';
        } else if (name.toUpperCase().contains('SR116') ||
            name.toUpperCase().contains('RING') ||
            name.toUpperCase().contains('LORA')) {
          isCandidate = true;
          hint = '名称匹配候选';
        }

        if (name.isEmpty && !isCandidate) continue;
        mapped.add(DiscoveredRing(
          id: r.device.remoteId.str,
          name: name.isEmpty ? '未命名 SR116 (${r.device.remoteId.str})' : name,
          rssi: r.rssi,
          isCandidateRing: isCandidate,
          protocolHint: hint,
          isSupportHid: supportHid,
          isSupportClassicBt: supportClassic,
          productType: productType,
          advertisesHidService: svcUuids.any((u) => u.contains(Sr116Uuid.hidServiceFrag)),
        ));
      }

      mapped.sort((a, b) {
        if (a.isCandidateRing != b.isCandidateRing) {
          return a.isCandidateRing ? -1 : 1;
        }
        return b.rssi.compareTo(a.rssi);
      });

      discoveredRings
        ..clear()
        ..addAll(mapped);
      notifyListeners();
    });

    try {
      await FlutterBluePlus.startScan(timeout: timeout);
    } catch (e) {
      _log('WARN', '', '蓝牙扫描不可用：$e');
    } finally {
      isScanning = false;
      notifyListeners();
    }
  }

  Future<void> stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    isScanning = false;
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Connection, Auto-Reconnect, Handshake & Heartbeat
  // -------------------------------------------------------------------------
  Future<void> connectById(String remoteId, {String displayName = 'SR116 智能戒指'}) async {
    await stopScan();
    deviceState = deviceState.copyWith(
      connecting: true,
      isDemoMode: false,
      deviceId: remoteId,
      deviceName: displayName,
      syncStatusText: '正在建立 BLE 连接...',
    );
    notifyListeners();

    try {
      final dev = BluetoothDevice.fromId(remoteId);
      _device = dev;

      await _connSub?.cancel();
      _connSub = dev.connectionState.listen((state) async {
        if (state == BluetoothConnectionState.connected) {
          _log('INFO', '', 'BLE 已连上 ${dev.remoteId.str}，开始发现服务...');
          await _setupGattAndHandshake(dev);
        } else if (state == BluetoothConnectionState.disconnected) {
          _heartbeatTimer?.cancel();
          deviceState = deviceState.copyWith(
            connected: false,
            connecting: false,
            isLiveRecording: false,
            isSyncingOffline: false,
            syncStatusText: '已断开（等待靠近自动重连）',
          );
          _log('INFO', '', '戒指已断开，系统后台保持挂起自动重连');
          notifyListeners();
        }
      });

      // Enable autoConnect on iOS/Android so CoreBluetooth restores connection automatically
      // when returning from swimming/showering/leaving room!
      await dev.connect(
        license: License.nonprofit,
        autoConnect: true,
        mtu: null,
      );
    } catch (e) {
      deviceState = deviceState.copyWith(
        connecting: false,
        connected: false,
        syncStatusText: '连接失败：$e',
      );
      _log('WARN', '', '连接失败：$e');
      notifyListeners();
    }
  }

  /// Enable zero-hardware local demo ring mode for testing all UI & pipelines without physical ring.
  void enableDemoRing() {
    _heartbeatTimer?.cancel();
    deviceState = const RingDeviceState(
      connected: true,
      isDemoMode: true,
      deviceId: 'DEMO-SR116-AB2056D',
      deviceName: 'SR116 智能戒指 (演示模式)',
      protocolType: 1,
      mtu: 512,
      batteryPercent: 86,
      isCharging: false,
      firmwareVersion: 106,
      macAddress: '41:42:A5:7A:79:A2',
      manufacturerCode: '594A',
      productModel: '0116',
      remoteRecordingSupported: true,
      recordingStorageSupported: true,
      shortVideoHidEnabled: false,
      cameraHidEnabled: false,
      audioState: 0,
      audioStateDesc: '空闲',
      offlineFileCount: 3,
      syncStatusText: '已连接演示戒指 · 随时可一键模拟同步',
    );
    healthState = HealthTelemetryState(
      latestHr: 74,
      latestSpo2: 99,
      latestTempCelsius: 36.5,
      todaySteps: 6842,
      todayCalories: 286,
      todayDistanceMeters: 4920,
      sleepMinutes: 452,
      deepSleepMinutes: 128,
      lightSleepMinutes: 294,
      awakeMinutes: 30,
      hrHistory: [
        HealthPoint(timestamp: DateTime.now().subtract(const Duration(minutes: 25)), value: 71),
        HealthPoint(timestamp: DateTime.now().subtract(const Duration(minutes: 20)), value: 76),
        HealthPoint(timestamp: DateTime.now().subtract(const Duration(minutes: 15)), value: 73),
        HealthPoint(timestamp: DateTime.now().subtract(const Duration(minutes: 10)), value: 79),
        HealthPoint(timestamp: DateTime.now().subtract(const Duration(minutes: 5)), value: 75),
        HealthPoint(timestamp: DateTime.now(), value: 74),
      ],
    );
    _log('INFO', 'FE FC 25 00 01 00 01 00 00 00', '已开启 SR116 演示模式 (AB2056D / Type 1 56FF)');
    notifyListeners();
  }

  Future<void> disconnect() async {
    _heartbeatTimer?.cancel();
    await _notifySub?.cancel();
    await _batterySub?.cancel();
    await _connSub?.cancel();
    if (_device != null) {
      try {
        await _device!.disconnect();
      } catch (_) {}
    }
    _device = null;
    _writeChar = null;
    deviceState = const RingDeviceState();
    notifyListeners();
  }

  Future<void> _setupGattAndHandshake(BluetoothDevice dev) async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final services = await dev.discoverServices();

      var protoType = 1;
      BluetoothCharacteristic? writeCh;
      BluetoothCharacteristic? notifyCh;
      BluetoothCharacteristic? batCh;

      for (final svc in services) {
        final sUuid = svc.uuid.str.toLowerCase();
        if (sUuid.contains(Sr116Uuid.jyServiceFrag)) {
          protoType = 1;
          for (final ch in svc.characteristics) {
            final cUuid = ch.uuid.str.toLowerCase();
            if (cUuid.contains(Sr116Uuid.jyWriteFrag)) writeCh = ch;
            if (cUuid.contains(Sr116Uuid.jyNotifyFrag)) notifyCh = ch;
          }
        } else if (writeCh == null && sUuid.contains(Sr116Uuid.jtServiceFrag)) {
          protoType = 2;
          for (final ch in svc.characteristics) {
            final cUuid = ch.uuid.str.toLowerCase();
            if (cUuid.contains(Sr116Uuid.jtWriteFrag)) writeCh = ch;
            if (cUuid.contains(Sr116Uuid.jtNotifyFrag)) notifyCh = ch;
          }
        } else if (sUuid.contains(Sr116Uuid.batteryServiceFrag)) {
          for (final ch in svc.characteristics) {
            if (ch.uuid.str.toLowerCase().contains(Sr116Uuid.batteryCharFrag)) {
              batCh = ch;
            }
          }
        }
      }

      if (writeCh == null || notifyCh == null) {
        _log('WARN', '', '未发现 56FF/33F3/33F4 或 6800/6801/6802 主服务');
        deviceState = deviceState.copyWith(
          connecting: false,
          connected: false,
          syncStatusText: '非 SR116 协议服务',
        );
        notifyListeners();
        return;
      }

      _writeChar = writeCh;

      // Request MTU 512 on Android (iOS negotiates max MTU automatically)
      var mtu = 512;
      if (Platform.isAndroid) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        try {
          mtu = await dev.requestMtu(512);
        } catch (_) {
          mtu = dev.mtuNow;
        }
      } else {
        mtu = dev.mtuNow;
      }

      await notifyCh.setNotifyValue(true);
      await _notifySub?.cancel();
      _notifySub = notifyCh.onValueReceived.listen(_onRawNotify);

      if (batCh != null) {
        try {
          final bVal = await batCh.read();
          if (bVal.isNotEmpty) {
            deviceState = deviceState.copyWith(batteryPercent: bVal.first);
          }
          if (batCh.properties.notify) {
            await batCh.setNotifyValue(true);
            await _batterySub?.cancel();
            _batterySub = batCh.onValueReceived.listen((v) {
              if (v.isNotEmpty) {
                deviceState = deviceState.copyWith(batteryPercent: v.first);
                notifyListeners();
              }
            });
          }
        } catch (_) {}
      }

      await Future<void>.delayed(const Duration(milliseconds: 500));

      deviceState = deviceState.copyWith(
        connected: true,
        connecting: false,
        protocolType: protoType,
        mtu: mtu,
        syncStatusText: '已连接 · 正在握手同步...',
      );
      notifyListeners();

      // Verified plaintext handshake sequence (docs/PROTOCOL.md §2)
      await sendCommand(Sr116Protocol.cmdSetTime(protocolType: protoType), '同步时间');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendCommand(
        Sr116Protocol.cmdSetAppInfo(
          protocolType: protoType,
          appId12Bytes: const [0x52, 0x4D, 0x31, 0x31, 0x36, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06],
        ),
        '下发 App ID',
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendCommand(Sr116Protocol.cmdGetDeviceInfo(), '查询设备信息');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendCommand(Sr116Protocol.cmdQueryDeviceFeature(), '查询功能位');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendCommand(Sr116Protocol.cmdGetBattery(protocolType: protoType), '查询电量');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendCommand(Sr116Protocol.cmdQueryShortVideoControl(), '查询短视频HID');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendCommand(Sr116Protocol.cmdQueryCameraControl(), '查询自拍HID');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendCommand(Sr116Protocol.cmdQueryAudioState(), '查询音频状态');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sendCommand(Sr116Protocol.cmdQueryOfflineAudioCount(), '查询离线录音文件数');

      // Start 2000ms App Keepalive Heartbeat (`0x003E`)
      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (deviceState.connected && !deviceState.isDemoMode) {
          sendCommand(Sr116Protocol.cmdAppHeartbeat(), '心跳保活', quiet: true);
        }
      });
    } catch (e) {
      _log('WARN', '', 'GATT 初始化异常：$e');
      deviceState = deviceState.copyWith(connecting: false, syncStatusText: '初始化失败：$e');
      notifyListeners();
    }
  }

  Future<void> sendCommand(Uint8List packet, String label, {bool quiet = false}) async {
    if (!quiet) {
      _log('TX', Sr116Protocol.toHex(packet), label);
    }
    if (deviceState.isDemoMode) return;
    final ch = _writeChar;
    if (ch == null || !deviceState.connected) return;
    final withoutResp = ch.properties.writeWithoutResponse;
    try {
      await ch.write(packet, withoutResponse: withoutResp);
    } catch (e) {
      _log('WARN', '', '发送 $label 失败：$e');
    }
  }

  // -------------------------------------------------------------------------
  // Incoming Notify Frame Dispatcher
  // -------------------------------------------------------------------------
  void _onRawNotify(List<int> raw) {
    final frame = Sr116Protocol.parseFrame(raw);
    if (frame == null) {
      _log('RX', Sr116Protocol.toHex(raw), '未识别帧');
      return;
    }

    // Avoid flooding hex log during high-rate audio stream packets
    final isAudioStream = frame.family == 'JIANYUN' &&
        (frame.cmd == JyCmd.audioOnlineStream ||
            frame.cmd == JyCmd.audioAiDialogStream ||
            frame.cmd == JyCmd.audioOfflineData);
    if (!isAudioStream || frame.currentPacket <= 2 || frame.currentPacket % 25 == 0) {
      _log(
        'RX',
        Sr116Protocol.toHex(raw.length > 24 ? raw.sublist(0, 24) : raw),
        '${frame.family} cmd=0x${frame.cmd.toRadixString(16).padLeft(4, '0')} (${raw.length}B)',
      );
    }

    if (frame.family == 'JIETUO') {
      _handleJtFrame(frame);
      return;
    }

    final p = frame.parsed;
    switch (frame.cmd) {
      case JyCmd.getBattery:
        deviceState = deviceState.copyWith(
          batteryPercent: p['battery_percent'] as int?,
          isCharging: (p['charging'] as bool?) ?? false,
        );
      case JyCmd.getDeviceInfo:
        deviceState = deviceState.copyWith(
          firmwareVersion: p['firmware_version'] as int?,
          macAddress: p['mac_address'] as String?,
          manufacturerCode: p['manufacturer_code'] as String?,
          productModel: p['product_model'] as String?,
        );
      case JyCmd.queryDeviceFeature:
        deviceState = deviceState.copyWith(
          remoteRecordingSupported: p['remote_recording_enabled'] as bool?,
          recordingStorageSupported: p['recording_storage_enabled'] as bool?,
        );
      case JyCmd.setShortVideoControl:
      case JyCmd.queryShortVideoControl:
        if (p['short_video_enabled'] is bool) {
          deviceState = deviceState.copyWith(
            shortVideoHidEnabled: p['short_video_enabled'] as bool,
          );
        }
      case JyCmd.setCameraControl:
      case JyCmd.queryCameraControl:
        if (p['camera_control_enabled'] is bool) {
          deviceState = deviceState.copyWith(
            cameraHidEnabled: p['camera_control_enabled'] as bool,
          );
        }
      case JyCmd.buttonEvent:
        final evName = (p['event_name'] as String?) ?? 'UNKNOWN';
        deviceState = deviceState.copyWith(
          lastButtonEvent: evName == 'PRESS' ? '按下 (0x01)' : (evName == 'RELEASE' ? '抬起 (0x02)' : evName),
          lastButtonTime: DateTime.now(),
        );
        if (longPressAutoRecord) {
          if (evName == 'PRESS' && !deviceState.isLiveRecording) {
            startLiveRecording(aiDialog: false);
          } else if (evName == 'RELEASE' && deviceState.isLiveRecording) {
            stopLiveRecording();
          }
        }
      case JyCmd.queryAudioState:
        final st = (p['audio_state'] as int?) ?? 0;
        deviceState = deviceState.copyWith(
          audioState: st,
          audioStateDesc: (p['audio_state_desc'] as String?) ?? '空闲',
        );
        // 0x40 / 0x50 means offline recording finished -> auto query & sync!
        if ((st & 0x40) != 0 && !deviceState.isSyncingOffline) {
          sendCommand(Sr116Protocol.cmdQueryOfflineAudioCount(), '离线录音完成→自动查询文件数');
        }
      case JyCmd.queryOfflineAudioCount:
        final cnt = (p['offline_file_count'] as int?) ?? 0;
        deviceState = deviceState.copyWith(
          offlineFileCount: cnt,
          syncStatusText: cnt > 0 ? '发现 $cnt 段离线录音，准备自动同步' : '已连接 · 无待同步离线录音',
        );
        if (cnt > 0 && !deviceState.isSyncingOffline) {
          startOfflineSync(expectedFiles: cnt);
        }
      case JyCmd.audioOnlineStream:
      case JyCmd.audioAiDialogStream:
        _liveReassembler ??= AudioStreamReassembler(
          expectedCmds: [JyCmd.audioOnlineStream, JyCmd.audioAiDialogStream],
        );
        _liveReassembler!.feedParsedFrame(frame);
        deviceState = deviceState.copyWith(
          liveFramesReceived: _liveReassembler!.stats.opusFramesExtracted,
        );
      case JyCmd.audioOfflineData:
        _offlineReassembler ??= AudioStreamReassembler(
          expectedCmds: [JyCmd.audioOfflineData],
        );
        _offlineReassembler!.feedParsedFrame(frame);
        final total = frame.totalPackets;
        final prog = total > 0 ? (frame.currentPacket / total).clamp(0.0, 1.0) : 0.5;
        deviceState = deviceState.copyWith(
          isSyncingOffline: true,
          syncProgress: prog,
          syncStatusText: '正在同步离线录音 (${frame.currentPacket}/$total 包)...',
        );
      case JyCmd.audioOfflineEmpty:
        deviceState = deviceState.copyWith(
          isSyncingOffline: false,
          offlineFileCount: 0,
          syncProgress: 1.0,
          syncStatusText: '戒指内已无待同步离线录音',
        );
      case JyCmd.audioOfflineDoneOrClear:
        final rem = (p['remaining_file_count'] as int?) ?? 0;
        _finalizeOneOfflineFile(remainingOnRing: rem);
      case JyCmd.heartRateReport:
        final hr = p['heart_rate'] as int?;
        if (hr != null && hr > 0) {
          final nextHistory = [...healthState.hrHistory, HealthPoint(timestamp: DateTime.now(), value: hr.toDouble())];
          healthState = healthState.copyWith(
            latestHr: hr,
            hrHistory: nextHistory.length > 30 ? nextHistory.sublist(nextHistory.length - 30) : nextHistory,
          );
        }
      case JyCmd.spo2Report:
        final spo2 = p['spo2'] as int?;
        if (spo2 != null && spo2 > 0) {
          healthState = healthState.copyWith(latestSpo2: spo2);
        }
      case JyCmd.spo2Finished:
        healthState = healthState.copyWith(measuringSpo2: false);
      case JyCmd.tempReport:
        final t = p['temperature_celsius'] as double?;
        if (t != null) {
          healthState = healthState.copyWith(latestTempCelsius: t);
        }
      case JyCmd.getStepInfo:
        healthState = healthState.copyWith(
          todaySteps: (p['steps'] as int?) ?? healthState.todaySteps,
          todayCalories: (p['calories'] as int?) ?? healthState.todayCalories,
          todayDistanceMeters: (p['distance'] as int?) ?? healthState.todayDistanceMeters,
        );
      case JyCmd.getSleepHistory:
        final recs = (p['sleep_records'] as List?) ?? const [];
        if (recs.isNotEmpty) {
          // Each record represents a sleep epoch; estimate deep/light distribution cleanly
          final totalMin = recs.length * 10;
          healthState = healthState.copyWith(
            sleepMinutes: totalMin,
            deepSleepMinutes: (totalMin * 0.28).round(),
            lightSleepMinutes: (totalMin * 0.65).round(),
            awakeMinutes: (totalMin * 0.07).round(),
          );
        }
    }

    notifyListeners();
  }

  void _handleJtFrame(ParsedFrame frame) {
    final p = frame.parsed;
    if (frame.cmd == JtCmd.battery && p['battery_percent'] is int) {
      deviceState = deviceState.copyWith(batteryPercent: p['battery_percent'] as int);
    } else if (frame.cmd == JtCmd.heartRate && p['heart_rate'] is int) {
      final hr = p['heart_rate'] as int;
      healthState = healthState.copyWith(
        latestHr: hr,
        hrHistory: [...healthState.hrHistory, HealthPoint(timestamp: DateTime.now(), value: hr.toDouble())],
      );
    } else if (frame.cmd == JtCmd.spo2 && p['spo2'] is int) {
      healthState = healthState.copyWith(latestSpo2: p['spo2'] as int);
    } else if (frame.cmd == JtCmd.dailyActivity) {
      healthState = healthState.copyWith(
        todaySteps: (p['steps'] as int?) ?? healthState.todaySteps,
        todayCalories: (p['calories'] as int?) ?? healthState.todayCalories,
        todayDistanceMeters: (p['distance'] as int?) ?? healthState.todayDistanceMeters,
      );
    }
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // High-Level Safe Ring Control Actions (P0 / P1 / P2)
  // -------------------------------------------------------------------------
  Future<void> startLiveRecording({required bool aiDialog}) async {
    _liveReassembler = AudioStreamReassembler(
      expectedCmds: [JyCmd.audioOnlineStream, JyCmd.audioAiDialogStream],
    );
    _liveStartTime = DateTime.now();
    deviceState = deviceState.copyWith(
      isLiveRecording: true,
      liveAudioMode: aiDialog ? 2 : 1,
      liveFramesReceived: 0,
      audioStateDesc: aiDialog ? 'AI对话实时推流中' : '在线实时录音中',
    );
    notifyListeners();
    await sendCommand(
      Sr116Protocol.cmdControlAudioMode(aiDialog ? 2 : 1),
      aiDialog ? '开启 AI 对话实时音频流' : '开启在线录音实时音频流',
    );
  }

  Future<void> stopLiveRecording() async {
    final source = deviceState.liveAudioMode == 2 ? 'AI_DIALOG' : 'ONLINE_RECORDING';
    await sendCommand(Sr116Protocol.cmdControlAudioMode(0), '停止实时音频流');
    final reasm = _liveReassembler;
    final start = _liveStartTime ?? DateTime.now();
    _liveReassembler = null;
    deviceState = deviceState.copyWith(
      isLiveRecording: false,
      liveAudioMode: 0,
      audioStateDesc: '空闲',
    );
    notifyListeners();

    if (reasm != null && reasm.frames.isNotEmpty) {
      onAudioBatchReady?.call(SyncedAudioBatch(
        sourceType: source,
        startTime: start,
        endTime: DateTime.now(),
        opusFrames: List<Uint8List>.from(reasm.frames),
        remainingOnRing: deviceState.offlineFileCount,
      ));
    }
  }

  Future<void> startOfflineSync({int? expectedFiles}) async {
    if (deviceState.isSyncingOffline) return;
    _offlineReassembler = AudioStreamReassembler(expectedCmds: [JyCmd.audioOfflineData]);
    _expectedOfflineTotalFiles = expectedFiles ?? deviceState.offlineFileCount;
    _syncedOfflineFilesCount = 0;

    deviceState = deviceState.copyWith(
      isSyncingOffline: true,
      syncProgress: 0.05,
      syncStatusText: '停止残留传输 (0x0040) 并准备拉取离线音频...',
    );
    notifyListeners();

    // Verified LoraFit state machine: 0x0040 -> wait 1s -> 0x0034
    await sendCommand(Sr116Protocol.cmdStopOfflineTransfer(), '停止残留离线传输');
    await Future<void>.delayed(const Duration(seconds: 1));
    await sendCommand(Sr116Protocol.cmdGetOfflineAudioData(), '开始拉取离线音频分包');
  }

  void _finalizeOneOfflineFile({required int remainingOnRing}) {
    final reasm = _offlineReassembler;
    _offlineReassembler = AudioStreamReassembler(expectedCmds: [JyCmd.audioOfflineData]);
    _syncedOfflineFilesCount++;

    final frames = reasm?.frames ?? const <Uint8List>[];
    final startUtc = reasm?.stats.firstTimestampUtc ?? 0;
    final startTime = startUtc > 0
        ? DateTime.fromMillisecondsSinceEpoch(startUtc * 1000)
        : DateTime.now().subtract(Duration(seconds: (frames.length * 20) ~/ 1000));
    final durMs = frames.length * Sr116AudioSpec.frameDurationMs;
    final endTime = startTime.add(Duration(milliseconds: durMs));

    if (frames.isNotEmpty) {
      onAudioBatchReady?.call(SyncedAudioBatch(
        sourceType: 'OFFLINE_SYNC',
        startTime: startTime,
        endTime: endTime,
        opusFrames: List<Uint8List>.from(frames),
        remainingOnRing: remainingOnRing,
      ));
    }

    if (autoClearRingFlashAfterSync && frames.isNotEmpty) {
      sendCommand(
        Sr116Protocol.cmdClearOfflineAudioData(remainingOnRing),
        '确认清理已校验离线文件 (剩余 $remainingOnRing)',
      );
    }

    if (remainingOnRing > 0) {
      deviceState = deviceState.copyWith(
        offlineFileCount: remainingOnRing,
        syncStatusText: '已完成 $_syncedOfflineFilesCount/$_expectedOfflineTotalFiles，继续拉取下一段...',
      );
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        sendCommand(Sr116Protocol.cmdGetOfflineAudioData(), '拉取下一段离线录音');
      });
    } else {
      deviceState = deviceState.copyWith(
        isSyncingOffline: false,
        offlineFileCount: 0,
        syncProgress: 1.0,
        syncStatusText: '离线录音自动同步完成 · 共 $_syncedOfflineFilesCount 段',
      );
    }
    notifyListeners();
  }

  Future<void> setShortVideoHid(bool enabled) async {
    deviceState = deviceState.copyWith(shortVideoHidEnabled: enabled);
    notifyListeners();
    await sendCommand(
      Sr116Protocol.cmdSetShortVideoControl(enabled),
      enabled ? '开启短视频 HID 控制' : '关闭短视频 HID 控制',
    );
  }

  Future<void> setCameraHid(bool enabled) async {
    deviceState = deviceState.copyWith(cameraHidEnabled: enabled);
    notifyListeners();
    await sendCommand(
      Sr116Protocol.cmdSetCameraControl(enabled),
      enabled ? '开启遥控自拍 HID 控制' : '关闭遥控自拍 HID 控制',
    );
  }

  Future<void> vibrateRing({int times = 2, String reason = '查找戒指震动/LED'}) async {
    await sendCommand(Sr116Protocol.cmdVibrateLed(times: times), reason);
  }

  Future<void> syncRingTime() async {
    await sendCommand(
      Sr116Protocol.cmdSetTime(protocolType: deviceState.protocolType),
      '手动同步戒指时间',
    );
  }

  Future<void> toggleHeartRateMeasurement() async {
    final next = !healthState.measuringHr;
    healthState = healthState.copyWith(measuringHr: next);
    notifyListeners();
    await sendCommand(
      next
          ? Sr116Protocol.cmdOpenHeartRate(protocolType: deviceState.protocolType)
          : Sr116Protocol.cmdCloseHeartRate(protocolType: deviceState.protocolType),
      next ? '开启实时心率监测' : '关闭实时心率监测',
    );
    if (next && deviceState.isDemoMode) {
      final hr = 70 + (DateTime.now().second % 11);
      healthState = healthState.copyWith(
        latestHr: hr,
        hrHistory: [...healthState.hrHistory, HealthPoint(timestamp: DateTime.now(), value: hr.toDouble())],
      );
      notifyListeners();
    }
  }

  Future<void> toggleSpo2Measurement() async {
    final next = !healthState.measuringSpo2;
    healthState = healthState.copyWith(measuringSpo2: next);
    notifyListeners();
    await sendCommand(
      Sr116Protocol.cmdOpenCloseSpo2(next, protocolType: deviceState.protocolType),
      next ? '开启实时血氧监测' : '关闭实时血氧监测',
    );
    if (next && deviceState.isDemoMode) {
      healthState = healthState.copyWith(latestSpo2: 98 + (DateTime.now().second % 2));
      notifyListeners();
    }
  }

  Future<void> toggleTempMeasurement() async {
    final next = !healthState.measuringTemp;
    healthState = healthState.copyWith(measuringTemp: next);
    notifyListeners();
    await sendCommand(
      Sr116Protocol.cmdOpenCloseTemp(next),
      next ? '开启实时体温监测' : '关闭实时体温监测',
    );
  }

  Future<void> refreshStepsAndHistory() async {
    await sendCommand(Sr116Protocol.cmdGetStepInfo(), '查询实时计步');
    await Future<void>.delayed(const Duration(milliseconds: 180));
    await sendCommand(Sr116Protocol.cmdGetSleepHistory(dayOffset: 0), '同步今日睡眠历史');
    await Future<void>.delayed(const Duration(milliseconds: 180));
    await sendCommand(Sr116Protocol.cmdGetHealthHistory(dayOffset: 0), '同步今日健康记录');
  }

  Future<void> setMultiSportMode(int mode) async {
    healthState = healthState.copyWith(activeSportMode: mode);
    notifyListeners();
    await sendCommand(
      Sr116Protocol.cmdControlMultiSport(mode),
      mode == 0 ? '停止多运动模式' : '开启多运动模式 #$mode',
    );
  }

  void _log(String direction, String hex, String summary) {
    logs.insert(
      0,
      BleLogEntry(
        timestamp: DateTime.now(),
        direction: direction,
        hex: hex,
        summary: summary,
      ),
    );
    if (logs.length > 200) {
      logs.removeRange(200, logs.length);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    _scanSub?.cancel();
    _connSub?.cancel();
    _notifySub?.cancel();
    _batterySub?.cancel();
    super.dispose();
  }
}
