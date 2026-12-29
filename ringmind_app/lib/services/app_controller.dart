import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../ai/audio_pipeline_service.dart';
import '../ai/local_asr_service.dart';
import '../ai/local_slm_consolidator.dart';
import '../ble/sr116_ble_service.dart';
import '../data/app_database.dart';
import '../models/calendar_models.dart';
import '../models/habit_models.dart';
import 'accessibility_tts_service.dart';
import 'habit_reminder_service.dart';
import 't3code_client.dart';

/// Central application controller uniting SR116 BLE, SQLite, Offline AI Pipeline,
/// Audio Retention Policy, Habit Reminders, Accessibility Care Mode, and T3 Code Remote.
class AppController extends ChangeNotifier {
  AppController({
    AppDatabase? database,
    Sr116BleService? bleService,
    LocalAsrService? asrService,
    LocalSlmConsolidator? consolidator,
    T3CodeClient? t3Client,
    HabitReminderService? reminderService,
    AccessibilityTtsService? ttsService,
  })  : database = database ?? AppDatabase(),
        bleService = bleService ?? Sr116BleService(),
        asrService = asrService ?? LocalAsrService(),
        consolidator = consolidator ?? LocalSlmConsolidator(),
        t3Client = t3Client ?? T3CodeClient(),
        reminderService = reminderService ?? HabitReminderService(),
        ttsService = ttsService ?? AccessibilityTtsService() {
    pipeline = AudioPipelineService(
      database: this.database,
      asrService: this.asrService,
      consolidator: this.consolidator,
      t3Client: this.t3Client,
      bleService: this.bleService,
    );
    this.bleService.addListener(notifyListeners);
    this.t3Client.addListener(notifyListeners);
    this.bleService.onAudioBatchReady = _handleBleAudioBatch;
  }

  final AppDatabase database;
  final Sr116BleService bleService;
  final LocalAsrService asrService;
  final LocalSlmConsolidator consolidator;
  final T3CodeClient t3Client;
  final HabitReminderService reminderService;
  final AccessibilityTtsService ttsService;
  late final AudioPipelineService pipeline;

  final Uuid _uuid = const Uuid();

  bool initialized = false;
  bool careModeEnabled = false; // Elderly / Children / Visually-Impaired Care Mode
  bool ttsAutoReadEnabled = false;
  int audioRetentionDays = 30; // 30 = 30天自动清理未标记音频, 0 = 永久保留
  int mergeWindowMinutes = 30; // 15 / 30 / 60 min continuous recording merge window
  int totalAudioBytes = 0;

  String? lastBannerMessage;
  List<CalendarCategory> categories = CalendarCategory.builtInDefaults();
  List<CalendarEntry> entries = [];
  List<HabitTask> habitTasks = [];
  List<StructuredFact> structuredFacts = [];
  List<MissedHabitAlert> missedAlerts = [];

  Future<void> initialize() async {
    if (initialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      careModeEnabled = prefs.getBool('care_mode') ?? false;
      ttsAutoReadEnabled = prefs.getBool('tts_auto_read') ?? false;
      audioRetentionDays = prefs.getInt('audio_retention_days') ?? 30;
      mergeWindowMinutes = prefs.getInt('merge_window_minutes') ?? 30;
      bleService.autoClearRingFlashAfterSync = prefs.getBool('auto_clear_flash') ?? false;
      ttsService.enabled = ttsAutoReadEnabled;

      await _scanLocalModelDirectories();
      await reminderService.init();
      await reloadAllData();

      // Run daily retention sweeper cleanly on startup (Flagged entries are ALWAYS protected!)
      final sweep = await database.sweepExpiredAudio(retentionDays: audioRetentionDays);
      if (sweep.deletedSegments > 0) {
        lastBannerMessage =
            '已按 $audioRetentionDays 天策略清理 ${sweep.deletedSegments} 条未标记过期音频（保护 ${sweep.protectedFlaggedSegments} 条 Flag 录音，文字记录已完整保留）';
      }

      // If brand new installation, seed a realistic demo sample day + medication habits so user sees value immediately
      if (entries.isEmpty && habitTasks.isEmpty) {
        await _seedWelcomeSampleData();
        await reloadAllData();
      }
    } catch (e) {
      lastBannerMessage = '初始化提示：$e';
    }
    initialized = true;
    notifyListeners();
  }

  Future<void> _scanLocalModelDirectories() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final asrDir = Directory(p.join(docs.path, 'models', 'asr'));
      final slmDir = Directory(p.join(docs.path, 'models', 'slm'));
      if (!await asrDir.exists()) await asrDir.create(recursive: true);
      if (!await slmDir.exists()) await slmDir.create(recursive: true);
      await asrService.scanLocalModelDirectory(asrDir);
      await consolidator.scanLocalModelDirectory(slmDir);
    } catch (_) {}
  }

  Future<void> reloadAllData() async {
    categories = await database.getCategories();
    entries = await database.getAllEntries();
    habitTasks = await database.getHabitTasks();
    structuredFacts = await database.getStructuredFacts();
    totalAudioBytes = await database.getTotalStoredAudioBytes();
    missedAlerts = reminderService.evaluateMissedHabits(
      tasks: habitTasks,
      todayFacts: structuredFacts,
    );
    notifyListeners();
  }

  CalendarCategory categoryById(String id) {
    return categories.firstWhere(
      (c) => c.id == id,
      orElse: () => CalendarCategory.builtInDefaults().last,
    );
  }

  Future<void> _handleBleAudioBatch(SyncedAudioBatch batch) async {
    final outcome = await pipeline.processSyncedOpusBatch(
      batch,
      mergeWindowMinutes: mergeWindowMinutes,
      currentHr: bleService.healthState.latestHr,
      currentSpo2: bleService.healthState.latestSpo2,
    );
    lastBannerMessage = outcome.statusMessage;
    await reloadAllData();
    if (ttsAutoReadEnabled || careModeEnabled) {
      await ttsService.speak(outcome.statusMessage, force: careModeEnabled);
    }
  }

  /// Submit a voice transcript manually or via Demo Ring Simulator through the exact real pipeline.
  Future<PipelineOutcome> submitVoiceUtterance(
    String transcript, {
    DateTime? timestamp,
    double durationSec = 18.0,
    String sourceType = 'DEMO',
  }) async {
    final start = timestamp ?? DateTime.now();
    final end = start.add(Duration(seconds: durationSec.round()));
    final outcome = await pipeline.processTranscript(
      transcript: transcript,
      startTime: start,
      endTime: end,
      durationSec: durationSec,
      sourceType: sourceType,
      currentHr: bleService.healthState.latestHr,
      currentSpo2: bleService.healthState.latestSpo2,
    );
    lastBannerMessage = outcome.statusMessage;
    await reloadAllData();
    if (ttsAutoReadEnabled || careModeEnabled) {
      await ttsService.speak(outcome.statusMessage, force: careModeEnabled);
    }
    return outcome;
  }

  /// One-tap demo simulating SR116 reconnecting and syncing 3 offline recordings:
  /// 2 sequential work meeting clips (auto-merged!) + 1 independent medication check-in (kept separate!).
  Future<void> runDemoOfflineSyncBatch() async {
    if (!bleService.deviceState.connected) {
      bleService.enableDemoRing();
    }
    final now = DateTime.now();
    await submitVoiceUtterance(
      '今天评审一下 SR116 离线录音同步方案，第一版优先用白底极简风，把内建日历和本地 SenseVoice 转写跑通。',
      timestamp: now.subtract(const Duration(minutes: 12)),
      durationSec: 28,
      sourceType: 'OFFLINE_SYNC',
    );
    await submitVoiceUtterance(
      '再补充一下刚才那个方案，周四前需要完成 iPhone 17 Pro 真机联调，并且重要会议录音打上 Flag 永久保留音频。',
      timestamp: now.subtract(const Duration(minutes: 6)),
      durationSec: 22,
      sourceType: 'OFFLINE_SYNC',
    );
    await submitVoiceUtterance(
      '中午刚吃了降压药1片和维生素D3两粒，今天感觉精神不错。',
      timestamp: now.subtract(const Duration(minutes: 2)),
      durationSec: 12,
      sourceType: 'OFFLINE_SYNC',
    );
    lastBannerMessage = '演示同步完成：2 段连续会议已自动合并，1 段吃药记录独立建卡并更新统计！';
    notifyListeners();
  }

  /// Trigger missed-habit check right now (shows local notification + TTS + ring 0x0004 vibration!).
  Future<void> checkAndNotifyMissedHabits() async {
    await reloadAllData();
    if (missedAlerts.isEmpty) {
      lastBannerMessage = '太棒了，当前时段所有计划打卡均已完成！';
      notifyListeners();
      return;
    }
    for (var i = 0; i < missedAlerts.length; i++) {
      final alert = missedAlerts[i];
      await reminderService.showLocalNotification(
        id: 2000 + i,
        title: '💊 习惯打卡提醒：${alert.task.name}',
        body: alert.message,
      );
      if (alert.task.ringVibrateOnMiss && bleService.deviceState.connected) {
        await bleService.vibrateRing(times: 2, reason: '漏打卡震动提醒：${alert.task.name}');
      }
      if (careModeEnabled || ttsAutoReadEnabled) {
        await ttsService.speak(alert.message, force: true);
      }
    }
    lastBannerMessage = '已向手机与戒指推送 ${missedAlerts.length} 条漏打卡提醒';
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Entry, Category, Habit & Settings Mutations
  // -------------------------------------------------------------------------
  Future<void> toggleEntryFlag(CalendarEntry entry) async {
    await database.toggleEntryFlag(entry.id, !entry.isFlagged);
    await reloadAllData();
  }

  Future<void> updateEntry(CalendarEntry updated) async {
    await database.upsertEntry(updated);
    await reloadAllData();
  }

  Future<void> deleteEntry(String entryId) async {
    await database.deleteEntry(entryId);
    await reloadAllData();
  }

  Future<void> splitSegment(CalendarEntry parent, RecordingSegment segment) async {
    await database.splitSegmentToNewEntry(
      parentEntry: parent,
      segment: segment,
      newEntryId: _uuid.v4(),
    );
    lastBannerMessage = '已将分段拆分为独立日历记录';
    await reloadAllData();
  }

  Future<void> addCustomCategory({
    required String name,
    required List<String> keywords,
    required int colorHex,
    bool trackAsHabit = true,
    String description = '',
  }) async {
    final cat = CalendarCategory(
      id: 'custom_${_uuid.v4().substring(0, 8)}',
      name: name.trim(),
      iconName: 'label',
      colorHex: colorHex,
      keywords: keywords,
      isSystem: false,
      trackAsHabit: trackAsHabit,
      description: description.trim(),
    );
    await database.upsertCategory(cat);
    await reloadAllData();
  }

  Future<void> saveHabitTask(HabitTask task) async {
    await database.upsertHabitTask(task);
    await reloadAllData();
  }

  Future<void> deleteHabitTask(String id) async {
    await database.deleteHabitTask(id);
    await reloadAllData();
  }

  Future<void> setCareMode(bool enabled) async {
    careModeEnabled = enabled;
    if (enabled) {
      ttsAutoReadEnabled = true;
      ttsService.enabled = true;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('care_mode', enabled);
    await prefs.setBool('tts_auto_read', ttsAutoReadEnabled);
    notifyListeners();
    if (enabled) {
      await ttsService.speak('已开启大字关怀与语音播报模式，抬手摸戒指说话即可自动记录。', force: true);
    }
  }

  Future<void> setTtsAutoRead(bool enabled) async {
    ttsAutoReadEnabled = enabled;
    ttsService.enabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('tts_auto_read', enabled);
    notifyListeners();
  }

  Future<void> setAudioRetentionDays(int days) async {
    audioRetentionDays = days;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('audio_retention_days', days);
    notifyListeners();
  }

  Future<void> setMergeWindowMinutes(int minutes) async {
    mergeWindowMinutes = minutes;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('merge_window_minutes', minutes);
    notifyListeners();
  }

  Future<void> setAutoClearRingFlash(bool enabled) async {
    bleService.autoClearRingFlashAfterSync = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('auto_clear_flash', enabled);
    notifyListeners();
  }

  Future<AudioRetentionSweepReport> runManualAudioRetentionSweep() async {
    final report = await database.sweepExpiredAudio(retentionDays: audioRetentionDays);
    await reloadAllData();
    lastBannerMessage = report.deletedSegments > 0
        ? '已清理 ${report.deletedSegments} 段超期未标记音频，${report.protectedFlaggedSegments} 段 Flag 录音已永久保护'
        : '暂无超期未标记音频可清理（当前策略：${audioRetentionDays == 0 ? "永久保留" : "$audioRetentionDays 天"}）';
    notifyListeners();
    return report;
  }

  Future<void> importOfflineModelFile(String sourcePath, {required bool isAsr}) async {
    final docs = await getApplicationDocumentsDirectory();
    final targetDir = Directory(p.join(docs.path, 'models', isAsr ? 'asr' : 'slm'));
    if (!await targetDir.exists()) await targetDir.create(recursive: true);
    final fileName = p.basename(sourcePath);
    final dest = p.join(targetDir.path, fileName);
    await File(sourcePath).copy(dest);
    await _scanLocalModelDirectories();
    lastBannerMessage = '已导入本地离线模型文件：$fileName';
    notifyListeners();
  }

  Future<void> _seedWelcomeSampleData() async {
    final now = DateTime.now();
    // Seed 2 recurring habits (daily & every-2-days) + 7 days of historical medication facts for charts
    final bpTask = HabitTask(
      id: 'habit-bp-med',
      name: '降压药',
      categoryId: CalendarCategory.medicationHealthId,
      recurrenceType: RecurrenceType.daily,
      intervalDays: 1,
      reminderHour: 8,
      reminderMinute: 30,
      keywords: const ['降压药', '吃药'],
      createdAt: now.subtract(const Duration(days: 14)),
    );
    final vitTask = HabitTask(
      id: 'habit-vit-d3',
      name: '维生素D3',
      categoryId: CalendarCategory.medicationHealthId,
      recurrenceType: RecurrenceType.everyNDays,
      intervalDays: 2,
      reminderHour: 12,
      reminderMinute: 30,
      keywords: const ['维生素D3', '维生素', '鱼油'],
      createdAt: now.subtract(const Duration(days: 14)),
    );
    await database.upsertHabitTask(bpTask);
    await database.upsertHabitTask(vitTask);

    // Historical medication check-ins across past 10 days (skip 2 days ago to demonstrate missed-day chart)
    for (var d = 10; d >= 1; d--) {
      if (d == 3) continue; // simulated missed day
      final dt = DateTime(now.year, now.month, now.day - d, 8, 25 + (d % 4) * 5);
      await database.insertStructuredFact(StructuredFact(
        id: 'seed-bp-$d',
        categoryId: CalendarCategory.medicationHealthId,
        itemName: '降压药',
        occurredAt: dt,
        habitTaskId: bpTask.id,
        doseOrDetail: '1片',
        rawText: '早上吃了1片降压药',
      ));
      if (d % 2 == 0) {
        final vdt = DateTime(now.year, now.month, now.day - d, 12, 20 + (d % 3) * 8);
        await database.insertStructuredFact(StructuredFact(
          id: 'seed-vit-$d',
          categoryId: CalendarCategory.medicationHealthId,
          itemName: '维生素D3',
          occurredAt: vdt,
          habitTaskId: vitTask.id,
          doseOrDetail: '2粒',
          rawText: '午饭后吃了2粒维生素D3',
        ));
      }
    }

    // Seed 2 realistic entries on today's calendar so first launch immediately mirrors the approved white-light mockup
    final meetingId = 'seed-entry-meeting';
    final seg1Start = DateTime(now.year, now.month, now.day, 11, 40);
    final seg2Start = DateTime(now.year, now.month, now.day, 11, 48);
    await database.upsertEntry(CalendarEntry(
      id: meetingId,
      categoryId: CalendarCategory.workMeetingId,
      title: '离线同步与日历方案评审',
      briefSummary: '确定首版优先打通蓝牙离线自动同步与端侧转写，重要会议打 Flag 永久保留原始音频。',
      fullTranscript:
          '今天评审一下 SR116 离线录音同步方案，第一版用白底极简苹果风，先跑通自动重连与本地转写。\n再补充一下，重要会议录音需要打上 Flag 永久保留，未标记录音 30 天后自动清理音频但保留全部文字。',
      startTime: seg1Start,
      endTime: seg2Start.add(const Duration(minutes: 2)),
      isFlagged: true,
      keyPoints: const ['白底极简苹果风首版落地', '离线音频 30 天清理 + Flag 永久保护', '支持语音固定指令创建每两天打卡任务'],
      actionItems: const [
        ActionItem(text: '完成离线音频保留策略配置', done: true),
        ActionItem(text: '真机连接 SR116 验证蓝牙回连速度', done: false),
      ],
      tags: const ['会议', 'SR116', '离线AI'],
      mergeReason: '同类别连续会议补充（间隔 5 分钟）',
      linkedHrBpm: 74,
      linkedSpo2: 99,
    ));
    await database.insertSegment(RecordingSegment(
      id: 'seed-seg-1',
      entryId: meetingId,
      startTime: seg1Start,
      endTime: seg1Start.add(const Duration(minutes: 3, seconds: 24)),
      durationSec: 204,
      transcript: '今天评审一下 SR116 离线录音同步方案，第一版用白底极简苹果风，先跑通自动重连与本地转写。',
      sourceType: 'OFFLINE_SYNC',
      audioSizeBytes: 408000,
      opusFrameCount: 10200,
    ));
    await database.insertSegment(RecordingSegment(
      id: 'seed-seg-2',
      entryId: meetingId,
      startTime: seg2Start,
      endTime: seg2Start.add(const Duration(minutes: 2, seconds: 18)),
      durationSec: 138,
      transcript: '再补充一下，重要会议录音需要打上 Flag 永久保留，未标记录音 30 天后自动清理音频但保留全部文字。',
      sourceType: 'OFFLINE_SYNC',
      audioSizeBytes: 276000,
      opusFrameCount: 6900,
    ));

    final ideaId = 'seed-entry-idea';
    final ideaStart = DateTime(now.year, now.month, now.day, 15, 15);
    await database.upsertEntry(CalendarEntry(
      id: ideaId,
      categoryId: CalendarCategory.ideaCreativeId,
      title: '摸戒指联动 ESP32 桌面机器人',
      briefSummary: '把单点触摸事件通过手机 Wi-Fi 桥接给桌面机器人，同时预留语音遥控 T3 Code 接口。',
      fullTranscript: '突然有个想法，可以把摸戒指的单点触摸通过手机桥接给 ESP32 桌面机器人做表情反馈，还能用语音直接控制电脑上的 T3 Code。',
      startTime: ideaStart,
      endTime: ideaStart.add(const Duration(seconds: 26)),
      isFlagged: false,
      keyPoints: const ['戒指触摸 → 桌面机器人互动', '语音固定口令 → T3 Code Server'],
      tags: const ['灵感', 'ESP32', 'T3Code'],
    ));
    await database.insertSegment(RecordingSegment(
      id: 'seed-seg-3',
      entryId: ideaId,
      startTime: ideaStart,
      endTime: ideaStart.add(const Duration(seconds: 26)),
      durationSec: 26,
      transcript: '突然有个想法，可以把摸戒指的单点触摸通过手机桥接给 ESP32 桌面机器人做表情反馈，还能用语音直接控制电脑上的 T3 Code。',
      sourceType: 'OFFLINE_SYNC',
      audioSizeBytes: 52000,
      opusFrameCount: 1300,
    ));
  }

  @override
  void dispose() {
    bleService.removeListener(notifyListeners);
    t3Client.removeListener(notifyListeners);
    bleService.dispose();
    t3Client.dispose();
    database.close();
    super.dispose();
  }
}
