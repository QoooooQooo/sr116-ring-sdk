import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:ringmind_app/ai/local_slm_consolidator.dart';
import 'package:ringmind_app/data/app_database.dart';
import 'package:ringmind_app/models/calendar_models.dart';
import 'package:ringmind_app/models/habit_models.dart';
import 'package:ringmind_app/services/habit_reminder_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Offline Consolidator, Flag Retention Sweeper & Flexible Habit Reminders', () {
    test('Merges continuous meeting segments but splits independent medication recording', () async {
      final consolidator = LocalSlmConsolidator();
      final cats = CalendarCategory.builtInDefaults();
      final t1 = DateTime(2026, 12, 29, 11, 40);

      final firstRes = await consolidator.consolidate(
        newTranscript: '今天评审 SR116 离线录音同步方案，第一版优先用白底极简风。',
        recordingStart: t1,
        categories: cats,
      );
      expect(firstRes.categoryId, equals(CalendarCategory.workMeetingId));

      final prevEntry = CalendarEntry(
        id: 'e1',
        categoryId: firstRes.categoryId,
        title: firstRes.shortTitle,
        briefSummary: firstRes.briefSummary,
        fullTranscript: '今天评审 SR116 离线录音同步方案，第一版优先用白底极简风。',
        startTime: t1,
        endTime: t1.add(const Duration(minutes: 2)),
      );

      // 5 minutes later: continuation of same meeting -> MUST MERGE
      final secondRes = await consolidator.consolidate(
        newTranscript: '再补充一下刚才那个方案，周四前需要完成真机联调。',
        recordingStart: t1.add(const Duration(minutes: 7)),
        categories: cats,
        previousEntry: prevEntry,
        mergeWindowMinutes: 30,
      );
      expect(secondRes.mergeWithPrevious, isTrue);

      // 3 minutes later: totally independent medication check-in -> MUST NOT MERGE
      final thirdRes = await consolidator.consolidate(
        newTranscript: '刚吃了降压药1片和维生素D3两粒。',
        recordingStart: t1.add(const Duration(minutes: 10)),
        categories: cats,
        previousEntry: prevEntry,
        mergeWindowMinutes: 30,
      );
      expect(thirdRes.mergeWithPrevious, isFalse);
      expect(thirdRes.categoryId, equals(CalendarCategory.medicationHealthId));
      expect(
        thirdRes.extractedFacts.map((f) => f.itemName),
        containsAll(['降压药', '维生素D3']),
      );
    });

    test('30-day audio retention deletes unflagged expired audio while protecting Flagged audio and preserving all text', () async {
      final tempDir = await Directory.systemTemp.createTemp('ringmind_retention_test_');
      try {
        final db = AppDatabase();
        await db.openCustomPath(p.join(tempDir.path, 'test.db'));

        final oldAudio1 = File(p.join(tempDir.path, 'unflagged.ogg'));
        final oldAudio2 = File(p.join(tempDir.path, 'flagged.ogg'));
        await oldAudio1.writeAsBytes(List.filled(2048, 1));
        await oldAudio2.writeAsBytes(List.filled(4096, 2));

        final fortyDaysAgo = DateTime.now().subtract(const Duration(days: 40));

        await db.upsertEntry(CalendarEntry(
          id: 'e-unflagged',
          categoryId: CalendarCategory.generalNoteId,
          title: '普通旧随手记',
          briefSummary: '40天前普通语音',
          fullTranscript: '40天前的一句普通语音，音频可清理但文字必须永久保留。',
          startTime: fortyDaysAgo,
          endTime: fortyDaysAgo.add(const Duration(seconds: 10)),
          isFlagged: false,
        ));
        await db.insertSegment(RecordingSegment(
          id: 's-unflagged',
          entryId: 'e-unflagged',
          startTime: fortyDaysAgo,
          endTime: fortyDaysAgo.add(const Duration(seconds: 10)),
          durationSec: 10,
          transcript: '40天前的一句普通语音，音频可清理但文字必须永久保留。',
          sourceType: 'OFFLINE_SYNC',
          audioOggPath: oldAudio1.path,
          audioSizeBytes: 2048,
        ));

        await db.upsertEntry(CalendarEntry(
          id: 'e-flagged',
          categoryId: CalendarCategory.workMeetingId,
          title: '重要会议 Flag 归档',
          briefSummary: '40天前重要会议',
          fullTranscript: '重要合同决策会议，必须永久保留原始音频。',
          startTime: fortyDaysAgo,
          endTime: fortyDaysAgo.add(const Duration(minutes: 5)),
          isFlagged: true,
        ));
        await db.insertSegment(RecordingSegment(
          id: 's-flagged',
          entryId: 'e-flagged',
          startTime: fortyDaysAgo,
          endTime: fortyDaysAgo.add(const Duration(minutes: 5)),
          durationSec: 300,
          transcript: '重要合同决策会议，必须永久保留原始音频。',
          sourceType: 'OFFLINE_SYNC',
          audioOggPath: oldAudio2.path,
          audioSizeBytes: 4096,
        ));

        final report = await db.sweepExpiredAudio(retentionDays: 30);
        expect(report.deletedSegments, equals(1));
        expect(report.protectedFlaggedSegments, equals(1));
        expect(await oldAudio1.exists(), isFalse);
        expect(await oldAudio2.exists(), isTrue);

        // Verify text of unflagged entry is STILL intact in calendar DB!
        final entries = await db.getAllEntries();
        final unflagged = entries.firstWhere((e) => e.id == 'e-unflagged');
        expect(unflagged.fullTranscript, contains('文字必须永久保留'));
        expect(unflagged.segments.single.audioDeleted, isTrue);

        await db.close();
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('Every-2-days flexible habit schedule & missed check-in detection', () {
      final anchor = DateTime(2026, 12, 20, 8, 0);
      final task = HabitTask(
        id: 'h-every2',
        name: '维生素D3',
        categoryId: CalendarCategory.medicationHealthId,
        recurrenceType: RecurrenceType.everyNDays,
        intervalDays: 2,
        reminderHour: 12,
        reminderMinute: 0,
        graceMinutes: 60,
        keywords: const ['维生素D3'],
        createdAt: anchor,
      );

      expect(task.isScheduledOn(DateTime(2026, 12, 20)), isTrue);
      expect(task.isScheduledOn(DateTime(2026, 12, 21)), isFalse);
      expect(task.isScheduledOn(DateTime(2026, 12, 22)), isTrue);

      final svc = HabitReminderService();
      // At 13:30 on scheduled day (2026-12-22) with no check-in -> triggers alert
      final alertsBefore = svc.evaluateMissedHabits(
        tasks: [task],
        todayFacts: const [],
        now: DateTime(2026, 12, 22, 13, 30),
      );
      expect(alertsBefore, hasLength(1));

      // Once user says "打卡，维生素D3" -> alert clears cleanly
      final alertsAfter = svc.evaluateMissedHabits(
        tasks: [task],
        todayFacts: [
          StructuredFact(
            id: 'f1',
            categoryId: CalendarCategory.medicationHealthId,
            itemName: '维生素D3',
            occurredAt: DateTime(2026, 12, 22, 12, 15),
            habitTaskId: task.id,
          ),
        ],
        now: DateTime(2026, 12, 22, 13, 30),
      );
      expect(alertsAfter, isEmpty);
    });
  });
}
