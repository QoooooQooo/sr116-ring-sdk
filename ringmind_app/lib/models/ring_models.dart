/// Data models for SR116 Smart Ring hardware state, BLE scan results,
/// health telemetry, and raw protocol debug logs.
class DiscoveredRing {
  const DiscoveredRing({
    required this.id,
    required this.name,
    required this.rssi,
    required this.isCandidateRing,
    required this.protocolHint,
    this.isSupportHid = false,
    this.isSupportClassicBt = false,
    this.productType,
    this.advertisesHidService = false,
  });

  final String id;
  final String name;
  final int rssi;
  final bool isCandidateRing;
  final String protocolHint; // "JIANYUN (Type 1)", "JIETUO (Type 2)", "BLE"
  final bool isSupportHid;
  final bool isSupportClassicBt;
  final int? productType;
  final bool advertisesHidService;
}

class RingDeviceState {
  const RingDeviceState({
    this.connected = false,
    this.connecting = false,
    this.isDemoMode = false,
    this.deviceId,
    this.deviceName = 'SR116 智能戒指',
    this.protocolType = 1,
    this.mtu = 23,
    this.batteryPercent,
    this.isCharging = false,
    this.firmwareVersion,
    this.macAddress,
    this.manufacturerCode,
    this.productModel,
    this.remoteRecordingSupported,
    this.recordingStorageSupported,
    this.shortVideoHidEnabled,
    this.cameraHidEnabled,
    this.audioState = 0,
    this.audioStateDesc = '空闲',
    this.offlineFileCount = 0,
    this.isSyncingOffline = false,
    this.syncProgress = 0.0,
    this.syncStatusText = '待机',
    this.isLiveRecording = false,
    this.liveAudioMode = 0,
    this.liveFramesReceived = 0,
    this.lastButtonEvent = '待机',
    this.lastButtonTime,
  });

  final bool connected;
  final bool connecting;
  final bool isDemoMode;
  final String? deviceId;
  final String deviceName;
  final int protocolType; // 1 = JianYun (56FF), 2 = JieTuo (6800)
  final int mtu;
  final int? batteryPercent;
  final bool isCharging;
  final int? firmwareVersion;
  final String? macAddress;
  final String? manufacturerCode;
  final String? productModel;
  final bool? remoteRecordingSupported;
  final bool? recordingStorageSupported;
  final bool? shortVideoHidEnabled;
  final bool? cameraHidEnabled;
  final int audioState;
  final String audioStateDesc;
  final int offlineFileCount;
  final bool isSyncingOffline;
  final double syncProgress;
  final String syncStatusText;
  final bool isLiveRecording;
  final int liveAudioMode; // 0=idle, 1=online, 2=ai_dialog
  final int liveFramesReceived;
  final String lastButtonEvent;
  final DateTime? lastButtonTime;

  RingDeviceState copyWith({
    bool? connected,
    bool? connecting,
    bool? isDemoMode,
    String? deviceId,
    String? deviceName,
    int? protocolType,
    int? mtu,
    int? batteryPercent,
    bool? isCharging,
    int? firmwareVersion,
    String? macAddress,
    String? manufacturerCode,
    String? productModel,
    bool? remoteRecordingSupported,
    bool? recordingStorageSupported,
    bool? shortVideoHidEnabled,
    bool? cameraHidEnabled,
    int? audioState,
    String? audioStateDesc,
    int? offlineFileCount,
    bool? isSyncingOffline,
    double? syncProgress,
    String? syncStatusText,
    bool? isLiveRecording,
    int? liveAudioMode,
    int? liveFramesReceived,
    String? lastButtonEvent,
    DateTime? lastButtonTime,
  }) {
    return RingDeviceState(
      connected: connected ?? this.connected,
      connecting: connecting ?? this.connecting,
      isDemoMode: isDemoMode ?? this.isDemoMode,
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      protocolType: protocolType ?? this.protocolType,
      mtu: mtu ?? this.mtu,
      batteryPercent: batteryPercent ?? this.batteryPercent,
      isCharging: isCharging ?? this.isCharging,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      macAddress: macAddress ?? this.macAddress,
      manufacturerCode: manufacturerCode ?? this.manufacturerCode,
      productModel: productModel ?? this.productModel,
      remoteRecordingSupported:
          remoteRecordingSupported ?? this.remoteRecordingSupported,
      recordingStorageSupported:
          recordingStorageSupported ?? this.recordingStorageSupported,
      shortVideoHidEnabled: shortVideoHidEnabled ?? this.shortVideoHidEnabled,
      cameraHidEnabled: cameraHidEnabled ?? this.cameraHidEnabled,
      audioState: audioState ?? this.audioState,
      audioStateDesc: audioStateDesc ?? this.audioStateDesc,
      offlineFileCount: offlineFileCount ?? this.offlineFileCount,
      isSyncingOffline: isSyncingOffline ?? this.isSyncingOffline,
      syncProgress: syncProgress ?? this.syncProgress,
      syncStatusText: syncStatusText ?? this.syncStatusText,
      isLiveRecording: isLiveRecording ?? this.isLiveRecording,
      liveAudioMode: liveAudioMode ?? this.liveAudioMode,
      liveFramesReceived: liveFramesReceived ?? this.liveFramesReceived,
      lastButtonEvent: lastButtonEvent ?? this.lastButtonEvent,
      lastButtonTime: lastButtonTime ?? this.lastButtonTime,
    );
  }
}

class HealthPoint {
  const HealthPoint({
    required this.timestamp,
    required this.value,
  });

  final DateTime timestamp;
  final double value;
}

class HealthTelemetryState {
  const HealthTelemetryState({
    this.measuringHr = false,
    this.measuringSpo2 = false,
    this.measuringTemp = false,
    this.activeSportMode = 0,
    this.latestHr,
    this.latestSpo2,
    this.latestTempCelsius,
    this.todaySteps = 0,
    this.todayCalories = 0,
    this.todayDistanceMeters = 0,
    this.sleepMinutes = 0,
    this.deepSleepMinutes = 0,
    this.lightSleepMinutes = 0,
    this.awakeMinutes = 0,
    this.hrHistory = const [],
  });

  final bool measuringHr;
  final bool measuringSpo2;
  final bool measuringTemp;
  final int activeSportMode;
  final int? latestHr;
  final int? latestSpo2;
  final double? latestTempCelsius;
  final int todaySteps;
  final int todayCalories;
  final int todayDistanceMeters;
  final int sleepMinutes;
  final int deepSleepMinutes;
  final int lightSleepMinutes;
  final int awakeMinutes;
  final List<HealthPoint> hrHistory;

  HealthTelemetryState copyWith({
    bool? measuringHr,
    bool? measuringSpo2,
    bool? measuringTemp,
    int? activeSportMode,
    int? latestHr,
    int? latestSpo2,
    double? latestTempCelsius,
    int? todaySteps,
    int? todayCalories,
    int? todayDistanceMeters,
    int? sleepMinutes,
    int? deepSleepMinutes,
    int? lightSleepMinutes,
    int? awakeMinutes,
    List<HealthPoint>? hrHistory,
  }) {
    return HealthTelemetryState(
      measuringHr: measuringHr ?? this.measuringHr,
      measuringSpo2: measuringSpo2 ?? this.measuringSpo2,
      measuringTemp: measuringTemp ?? this.measuringTemp,
      activeSportMode: activeSportMode ?? this.activeSportMode,
      latestHr: latestHr ?? this.latestHr,
      latestSpo2: latestSpo2 ?? this.latestSpo2,
      latestTempCelsius: latestTempCelsius ?? this.latestTempCelsius,
      todaySteps: todaySteps ?? this.todaySteps,
      todayCalories: todayCalories ?? this.todayCalories,
      todayDistanceMeters: todayDistanceMeters ?? this.todayDistanceMeters,
      sleepMinutes: sleepMinutes ?? this.sleepMinutes,
      deepSleepMinutes: deepSleepMinutes ?? this.deepSleepMinutes,
      lightSleepMinutes: lightSleepMinutes ?? this.lightSleepMinutes,
      awakeMinutes: awakeMinutes ?? this.awakeMinutes,
      hrHistory: hrHistory ?? this.hrHistory,
    );
  }
}

class BleLogEntry {
  const BleLogEntry({
    required this.timestamp,
    required this.direction,
    required this.hex,
    required this.summary,
  });

  final DateTime timestamp;
  final String direction; // "TX", "RX", "INFO", "WARN"
  final String hex;
  final String summary;
}
