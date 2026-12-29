import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../ble/sr116_ble_service.dart';
import '../data/app_database.dart';
import '../models/calendar_models.dart';
import '../models/habit_models.dart';
import '../protocol/opus_ogg_wav.dart';
import '../protocol/sr116_protocol.dart';
import '../services/t3code_client.dart';
import 'local_asr_service.dart';
import 'local_slm_consolidator.dart';
import 'voice_command_router.dart';

class PipelineOutcome {
  const PipelineOutcome({
    required this.routeResult,
    required this.statusMessage,
    this.affectedEntry,
    this.affectedHabit,
    this.t3Thread,
    this.mergedIntoExisting = false,
  });

  final VoiceRouteResult routeResult;
  final String statusMessage;
  final CalendarEntry? affectedEntry;
  final HabitTask? affectedHabit;
  final T3RemoteThread? t3Thread;
  final bool mergedIntoExisting;
}

/// Complete Pure-Offline Audio-to-Calendar/Habit/T3 Pipeline:
/// Raw Opus -> Compact OggOpus (.ogg, ~120KB/min) -> On-demand WAV ->
/// Local ASR (SenseVoice-Small) -> Layer 1 Fixed Command Router ->
/// Layer 3 SLM Consolidator (Merge vs Split + Classification + Entity Extraction) -> SQLite.
class AudioPipelineService {
  AudioPipelineService({
    required this.database,
    required this.asrService,
    required this.consolidator,
    required this.t3Client,
    required this.bleService,
  });

  final AppDatabase database;
  final LocalAsrService asrService;
  final LocalSlmConsolidator consolidator;
  final T3CodeClient t3Client;
  final Sr116BleService bleService;
  final Uuid _uuid = const Uuid();

  /// Process a raw BLE Opus recording batch from SR116.
  Future<PipelineOutcome> processSyncedOpusBatch(
    SyncedAudioBatch batch, {
    int mergeWindowMinutes = 30,
    int? currentHr,
    int? currentSpo2,
  }) async {
    final docs = await getApplicationDocumentsDirectory();
    final audioDir = Directory(p.join(docs.path, 'audio'));
    if (!await audioDir.exists()) {
      await audioDir.create(recursive: true);
    }

    final segId = _uuid.v4();
    final oggPath = p.join(audioDir.path, 'sr116_$segId.ogg');
    final oggBytes = OpusOggWavCodec.muxRawOpusToOgg(batch.opusFrames);
    await File(oggPath).writeAsBytes(oggBytes, flush: true);

    String? wavPath;
    String? transcript;

    // Decode to temporary 16kHz WAV for local SenseVoice ASR if native libopus is available
    final pcmBytes = await bleService.decodeOpusFramesToPcm16(batch.opusFrames);
    if (pcmBytes != null && pcmBytes.isNotEmpty) {
      wavPath = p.join(audioDir.path, 'sr116_$segId.wav');
      final wavBytes = OpusOggWavCodec.buildWavFromPcm16(pcmBytes);
      await File(wavPath).writeAsBytes(wavBytes, flush: true);
      transcript = await asrService.transcribeWavFile(wavPath);
      // Save 16x storage: delete intermediate WAV after ASR (user can export WAV anytime from OGG)
      if (transcript != null && transcript.isNotEmpty) {
        try {
          await File(wavPath).delete();
          wavPath = null;
        } catch (_) {}
      }
    }

    final durationSec =
        (batch.opusFrames.length * Sr116AudioSpec.frameDurationMs) / 1000.0;
    final resolvedText = (transcript != null && transcript.isNotEmpty)
        ? transcript
        : '【原始 Opus 音频已保存 (${durationSec.toStringAsFixed(1)}秒，导入 SenseVoice 离线模型后可一键重新转写)】';

    return processTranscript(
      transcript: resolvedText,
      startTime: batch.startTime,
      endTime: batch.endTime,
      durationSec: durationSec,
      sourceType: batch.sourceType,
      audioOggPath: oggPath,
      audioWavPath: wavPath,
      audioSizeBytes: oggBytes.length,
      opusFrameCount: batch.opusFrames.length,
      mergeWindowMinutes: mergeWindowMinutes,
      currentHr: currentHr,
      currentSpo2: currentSpo2,
    );
  }

  /// Process any transcribed voice utterance (from ring ASR, demo sync, or voice simulator).
  Future<PipelineOutcome> processTranscript({
    required String transcript,
    required DateTime startTime,
    required DateTime endTime,
    required double durationSec,
    required String sourceType,
    String? audioOggPath,
    String? audioWavPath,
    int audioSizeBytes = 0,
    int opusFrameCount = 0,
    int mergeWindowMinutes = 30,
    int? currentHr,
    int? currentSpo2,
  }) async {
    final habits = await database.getHabitTasks();
    final categories = await database.getCategories();

    // -----------------------------------------------------------------------
    // LAYER 1: Deterministic Fixed-Format Command Router
    // -----------------------------------------------------------------------
    final route = VoiceCommandRouter.route(transcript, activeTasks: habits);

    if (route.layer == VoiceIntentLayer.commandCreateTask) {
      final task = HabitTask(
        id: _uuid.v4(),
        name: route.taskName ?? '语音打卡任务',
        categoryId: route.categoryId ?? CalendarCategory.medicationHealthId,
        recurrenceType: route.recurrenceType ?? RecurrenceType.daily,
        intervalDays: route.intervalDays ?? 1,
        weekdays: route.weekdays ?? const [1, 2, 3, 4, 5, 6, 7],
        reminderHour: route.reminderHour ?? 9,
        reminderMinute: route.reminderMinute ?? 0,
        keywords: [route.taskName ?? ''],
        createdAt: startTime,
      );
      await database.upsertHabitTask(task);
      return PipelineOutcome(
        routeResult: route,
        affectedHabit: task,
        statusMessage: '已通过语音指令创建打卡任务「${task.name}」(${task.recurrenceLabel})',
      );
    }

    if (route.layer == VoiceIntentLayer.commandPauseTask ||
        route.layer == VoiceIntentLayer.commandResumeTask ||
        route.layer == VoiceIntentLayer.commandDeleteTask) {
      final targetName = route.taskName ?? '';
      final matched = habits.where(
        (h) => h.name.contains(targetName) || targetName.contains(h.name),
      );
      if (matched.isEmpty) {
        return PipelineOutcome(
          routeResult: route,
          statusMessage: '未找到名为「$targetName」的打卡任务，请检查任务名称。',
        );
      }
      final task = matched.first;
      if (route.layer == VoiceIntentLayer.commandDeleteTask) {
        await database.deleteHabitTask(task.id);
        return PipelineOutcome(
          routeResult: route,
          affectedHabit: task,
          statusMessage: '已通过语音指令删除打卡任务「${task.name}」',
        );
      }
      final paused = route.layer == VoiceIntentLayer.commandPauseTask;
      final updated = task.copyWith(isPaused: paused);
      await database.upsertHabitTask(updated);
      return PipelineOutcome(
        routeResult: route,
        affectedHabit: updated,
        statusMessage: paused
            ? '已通过语音指令暂停任务「${task.name}」'
            : '已通过语音指令恢复任务「${task.name}」',
      );
    }

    if (route.layer == VoiceIntentLayer.commandT3Remote) {
      final thread = await t3Client.dispatchVoicePrompt(
        prompt: route.t3Prompt ?? transcript,
        provider: route.t3Provider,
      );
      return PipelineOutcome(
        routeResult: route,
        t3Thread: thread,
        statusMessage: '已将语音指令派发至电脑端 T3 Code (${thread.provider})：${thread.title}',
      );
    }

    // -----------------------------------------------------------------------
    // LAYER 3: Offline SLM / Deterministic Consolidation & Calendar Archival
    // -----------------------------------------------------------------------
    final latestSameDay = await database.getLatestEntryOnDay(startTime);
    final result = await consolidator.consolidate(
      newTranscript: transcript,
      recordingStart: startTime,
      categories: categories,
      previousEntry: route.layer == VoiceIntentLayer.habitCheckin ? null : latestSameDay,
      mergeWindowMinutes: mergeWindowMinutes,
      habitTasks: habits,
    );

    final segmentId = _uuid.v4();
    late CalendarEntry savedEntry;

    if (result.mergeWithPrevious && latestSameDay != null) {
      final newSeg = RecordingSegment(
        id: segmentId,
        entryId: latestSameDay.id,
        startTime: startTime,
        endTime: endTime,
        durationSec: durationSec,
        transcript: transcript,
        sourceType: sourceType,
        audioOggPath: audioOggPath,
        audioWavPath: audioWavPath,
        audioSizeBytes: audioSizeBytes,
        opusFrameCount: opusFrameCount,
      );
      await database.insertSegment(newSeg);

      savedEntry = latestSameDay.copyWith(
        categoryId: result.categoryId,
        title: result.shortTitle,
        briefSummary: result.briefSummary,
        fullTranscript: '${latestSameDay.fullTranscript}\n$transcript',
        endTime: endTime.isAfter(latestSameDay.endTime) ? endTime : latestSameDay.endTime,
        keyPoints: result.keyPoints,
        actionItems: result.actionItems.isEmpty ? latestSameDay.actionItems : result.actionItems,
        tags: {...latestSameDay.tags, ...result.tags}.toList(),
        mergeReason: result.mergeReason,
        isFlagged: latestSameDay.isFlagged || result.suggestFlag,
        linkedHrBpm: latestSameDay.linkedHrBpm ?? currentHr,
        linkedSpo2: latestSameDay.linkedSpo2 ?? currentSpo2,
        segments: [...latestSameDay.segments, newSeg],
      );
      await database.upsertEntry(savedEntry);
    } else {
      final entryId = _uuid.v4();
      final newSeg = RecordingSegment(
        id: segmentId,
        entryId: entryId,
        startTime: startTime,
        endTime: endTime,
        durationSec: durationSec,
        transcript: transcript,
        sourceType: sourceType,
        audioOggPath: audioOggPath,
        audioWavPath: audioWavPath,
        audioSizeBytes: audioSizeBytes,
        opusFrameCount: opusFrameCount,
      );
      savedEntry = CalendarEntry(
        id: entryId,
        categoryId: route.categoryId ?? result.categoryId,
        title: route.layer == VoiceIntentLayer.habitCheckin
            ? '打卡：${route.taskName ?? result.shortTitle}'
            : result.shortTitle,
        briefSummary: result.briefSummary,
        fullTranscript: transcript,
        startTime: startTime,
        endTime: endTime,
        isFlagged: result.suggestFlag,
        keyPoints: result.keyPoints,
        actionItems: result.actionItems,
        tags: result.tags,
        linkedHrBpm: currentHr,
        linkedSpo2: currentSpo2,
        segments: [newSeg],
      );
      await database.upsertEntry(savedEntry);
      await database.insertSegment(newSeg);
    }

    // Record structured facts for medication/habit charts & reminder cancellation
    final factsToStore = <ExtractedFactDraft>[...result.extractedFacts];
    if (route.layer == VoiceIntentLayer.habitCheckin &&
        route.taskName != null &&
        !factsToStore.any((f) => f.itemName == route.taskName)) {
      factsToStore.insert(
        0,
        ExtractedFactDraft(
          categoryId: route.categoryId ?? savedEntry.categoryId,
          itemName: route.taskName!,
          doseOrDetail: route.doseOrDetail ?? '',
        ),
      );
    }

    for (final draft in factsToStore) {
      final matchedHabit = habits
          .where((h) => h.name == draft.itemName || h.keywords.contains(draft.itemName))
          .firstOrNull;
      await database.insertStructuredFact(StructuredFact(
        id: _uuid.v4(),
        categoryId: draft.categoryId,
        itemName: draft.itemName,
        occurredAt: startTime,
        entryId: savedEntry.id,
        habitTaskId: matchedHabit?.id,
        doseOrDetail: draft.doseOrDetail,
        rawText: transcript,
      ));
    }

    final mergedHint = result.mergeWithPrevious ? '（已自动合并至相邻连续记录）' : '（已新建独立日历记录）';
    return PipelineOutcome(
      routeResult: route,
      affectedEntry: savedEntry,
      mergedIntoExisting: result.mergeWithPrevious,
      statusMessage: '已归档「${savedEntry.title}」$mergedHint',
    );
  }
}
