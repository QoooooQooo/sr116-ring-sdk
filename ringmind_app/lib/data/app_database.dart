import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/calendar_models.dart';
import '../models/habit_models.dart';

class AudioRetentionSweepReport {
  const AudioRetentionSweepReport({
    required this.deletedSegments,
    required this.freedBytes,
    required this.protectedFlaggedSegments,
  });

  final int deletedSegments;
  final int freedBytes;
  final int protectedFlaggedSegments;
}

/// Pure-local SQLite persistence for RingMind (Calendar Entries, Lossless Recording Segments,
/// Extensible Categories, Habit Tasks, Structured Facts, and Health Telemetry).
class AppDatabase {
  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    final docs = await getApplicationDocumentsDirectory();
    final dbPath = p.join(docs.path, 'ringmind_sr116.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: _onCreate,
    );
    return _db!;
  }

  /// Allow unit tests to inject an in-memory or temp database cleanly.
  Future<void> openCustomPath(String path) async {
    _db = await openDatabase(path, version: 1, onCreate: _onCreate);
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  Future<void> _onCreate(Database database, int version) async {
    await database.execute('''
      CREATE TABLE custom_categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        icon_name TEXT NOT NULL,
        color_hex INTEGER NOT NULL,
        keywords_json TEXT NOT NULL,
        is_system INTEGER NOT NULL DEFAULT 0,
        track_as_habit INTEGER NOT NULL DEFAULT 0,
        description TEXT NOT NULL DEFAULT ''
      )
    ''');

    await database.execute('''
      CREATE TABLE calendar_entries (
        id TEXT PRIMARY KEY,
        category_id TEXT NOT NULL,
        title TEXT NOT NULL,
        brief_summary TEXT NOT NULL,
        full_transcript TEXT NOT NULL,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER NOT NULL,
        is_flagged INTEGER NOT NULL DEFAULT 0,
        key_points_json TEXT NOT NULL DEFAULT '[]',
        action_items_json TEXT NOT NULL DEFAULT '[]',
        tags_json TEXT NOT NULL DEFAULT '[]',
        merge_reason TEXT,
        linked_hr_bpm INTEGER,
        linked_spo2 INTEGER
      )
    ''');

    await database.execute('''
      CREATE TABLE recording_segments (
        id TEXT PRIMARY KEY,
        entry_id TEXT NOT NULL,
        start_ts INTEGER NOT NULL,
        end_ts INTEGER NOT NULL,
        duration_sec REAL NOT NULL,
        transcript TEXT NOT NULL,
        source_type TEXT NOT NULL,
        audio_ogg_path TEXT,
        audio_wav_path TEXT,
        audio_size_bytes INTEGER NOT NULL DEFAULT 0,
        audio_deleted INTEGER NOT NULL DEFAULT 0,
        opus_frame_count INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await database.execute('''
      CREATE TABLE habit_tasks (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        category_id TEXT NOT NULL,
        recurrence_type TEXT NOT NULL,
        interval_days INTEGER NOT NULL DEFAULT 1,
        weekdays_json TEXT NOT NULL DEFAULT '[1,2,3,4,5,6,7]',
        reminder_hour INTEGER NOT NULL,
        reminder_minute INTEGER NOT NULL,
        grace_minutes INTEGER NOT NULL DEFAULT 60,
        keywords_json TEXT NOT NULL DEFAULT '[]',
        is_paused INTEGER NOT NULL DEFAULT 0,
        ring_vibrate_on_miss INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      )
    ''');

    await database.execute('''
      CREATE TABLE structured_facts (
        id TEXT PRIMARY KEY,
        category_id TEXT NOT NULL,
        item_name TEXT NOT NULL,
        occurred_ts INTEGER NOT NULL,
        entry_id TEXT,
        habit_task_id TEXT,
        dose_or_detail TEXT NOT NULL DEFAULT '',
        raw_text TEXT NOT NULL DEFAULT ''
      )
    ''');

    await database.execute(
      'CREATE INDEX idx_entries_start ON calendar_entries(start_ts DESC)',
    );
    await database.execute(
      'CREATE INDEX idx_segments_entry ON recording_segments(entry_id)',
    );
    await database.execute(
      'CREATE INDEX idx_facts_cat_ts ON structured_facts(category_id, occurred_ts DESC)',
    );

    // Seed built-in categories
    for (final cat in CalendarCategory.builtInDefaults()) {
      await database.insert('custom_categories', cat.toMap());
    }
  }

  // -------------------------------------------------------------------------
  // Categories
  // -------------------------------------------------------------------------
  Future<List<CalendarCategory>> getCategories() async {
    final d = await db;
    final rows = await d.query('custom_categories', orderBy: 'is_system DESC, name ASC');
    return rows.map(CalendarCategory.fromMap).toList();
  }

  Future<void> upsertCategory(CalendarCategory category) async {
    final d = await db;
    await d.insert(
      'custom_categories',
      category.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCustomCategory(String id) async {
    final d = await db;
    await d.delete(
      'custom_categories',
      where: 'id = ? AND is_system = 0',
      whereArgs: [id],
    );
  }

  // -------------------------------------------------------------------------
  // Calendar Entries & Lossless Segments
  // -------------------------------------------------------------------------
  Future<List<CalendarEntry>> getAllEntries() async {
    final d = await db;
    final entryRows = await d.query('calendar_entries', orderBy: 'start_ts DESC');
    final segRows = await d.query('recording_segments', orderBy: 'start_ts ASC');

    final segByEntry = <String, List<RecordingSegment>>{};
    for (final row in segRows) {
      final seg = RecordingSegment.fromMap(row);
      segByEntry.putIfAbsent(seg.entryId, () => []).add(seg);
    }

    return entryRows
        .map((r) => CalendarEntry.fromMap(
              r,
              segments: segByEntry[r['id'] as String] ?? const [],
            ))
        .toList();
  }

  Future<CalendarEntry?> getLatestEntryOnDay(DateTime day) async {
    final start = DateTime(day.year, day.month, day.day).millisecondsSinceEpoch;
    final end = DateTime(day.year, day.month, day.day, 23, 59, 59, 999).millisecondsSinceEpoch;
    final d = await db;
    final rows = await d.query(
      'calendar_entries',
      where: 'start_ts >= ? AND start_ts <= ?',
      whereArgs: [start, end],
      orderBy: 'end_ts DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final id = rows.first['id'] as String;
    final segs = await d.query(
      'recording_segments',
      where: 'entry_id = ?',
      whereArgs: [id],
      orderBy: 'start_ts ASC',
    );
    return CalendarEntry.fromMap(
      rows.first,
      segments: segs.map(RecordingSegment.fromMap).toList(),
    );
  }

  Future<void> upsertEntry(CalendarEntry entry) async {
    final d = await db;
    await d.insert(
      'calendar_entries',
      entry.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> insertSegment(RecordingSegment segment) async {
    final d = await db;
    await d.insert(
      'recording_segments',
      segment.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> toggleEntryFlag(String entryId, bool isFlagged) async {
    final d = await db;
    await d.update(
      'calendar_entries',
      {'is_flagged': isFlagged ? 1 : 0},
      where: 'id = ?',
      whereArgs: [entryId],
    );
  }

  Future<void> deleteEntry(String entryId) async {
    final d = await db;
    final segs = await d.query(
      'recording_segments',
      where: 'entry_id = ?',
      whereArgs: [entryId],
    );
    for (final s in segs.map(RecordingSegment.fromMap)) {
      await _deleteAudioFiles(s);
    }
    await d.delete('recording_segments', where: 'entry_id = ?', whereArgs: [entryId]);
    await d.delete('structured_facts', where: 'entry_id = ?', whereArgs: [entryId]);
    await d.delete('calendar_entries', where: 'id = ?', whereArgs: [entryId]);
  }

  /// Split a single segment out of a merged calendar entry into its own standalone entry.
  Future<void> splitSegmentToNewEntry({
    required CalendarEntry parentEntry,
    required RecordingSegment segment,
    required String newEntryId,
  }) async {
    final d = await db;
    final remaining = parentEntry.segments.where((s) => s.id != segment.id).toList();
    if (remaining.isEmpty) return;

    final newEntry = CalendarEntry(
      id: newEntryId,
      categoryId: parentEntry.categoryId,
      title: segment.transcript.length <= 18
          ? segment.transcript
          : '${segment.transcript.substring(0, 18)}…',
      briefSummary: segment.transcript.length <= 56
          ? segment.transcript
          : '${segment.transcript.substring(0, 56)}…',
      fullTranscript: segment.transcript,
      startTime: segment.startTime,
      endTime: segment.endTime,
      isFlagged: parentEntry.isFlagged,
      segments: [segment.copyWith(entryId: newEntryId)],
    );

    final updatedParent = parentEntry.copyWith(
      startTime: remaining.first.startTime,
      endTime: remaining.last.endTime,
      fullTranscript: remaining.map((s) => s.transcript).join('\n'),
      segments: remaining,
    );

    await d.transaction((txn) async {
      await txn.insert('calendar_entries', newEntry.toMap());
      await txn.update(
        'recording_segments',
        {'entry_id': newEntryId},
        where: 'id = ?',
        whereArgs: [segment.id],
      );
      await txn.update(
        'calendar_entries',
        updatedParent.toMap(),
        where: 'id = ?',
        whereArgs: [parentEntry.id],
      );
    });
  }

  // -------------------------------------------------------------------------
  // Audio Retention Sweeper (30 days vs Permanent, ALWAYS protecting Flagged entries!)
  // -------------------------------------------------------------------------
  /// Deletes ONLY local audio files older than [retentionDays] whose parent entry is NOT flagged.
  /// Transcript text, summaries, timestamps, and structured stats are NEVER deleted.
  /// Pass `retentionDays <= 0` for permanent retention (no-op).
  Future<AudioRetentionSweepReport> sweepExpiredAudio({
    required int retentionDays,
    DateTime? now,
  }) async {
    if (retentionDays <= 0) {
      return const AudioRetentionSweepReport(
        deletedSegments: 0,
        freedBytes: 0,
        protectedFlaggedSegments: 0,
      );
    }

    final d = await db;
    final cutoffMs =
        (now ?? DateTime.now()).subtract(Duration(days: retentionDays)).millisecondsSinceEpoch;

    final rows = await d.rawQuery('''
      SELECT s.*, e.is_flagged AS parent_flagged
      FROM recording_segments s
      INNER JOIN calendar_entries e ON s.entry_id = e.id
      WHERE s.audio_deleted = 0 AND s.start_ts < ?
    ''', [cutoffMs]);

    var deletedCount = 0;
    var freedBytes = 0;
    var protectedCount = 0;

    for (final row in rows) {
      final flagged = ((row['parent_flagged'] as int?) ?? 0) == 1;
      if (flagged) {
        protectedCount++;
        continue;
      }
      final seg = RecordingSegment.fromMap(row);
      final bytesRemoved = await _deleteAudioFiles(seg);
      freedBytes += bytesRemoved > 0 ? bytesRemoved : seg.audioSizeBytes;
      deletedCount++;
      await d.update(
        'recording_segments',
        {
          'audio_deleted': 1,
          'audio_ogg_path': null,
          'audio_wav_path': null,
          'audio_size_bytes': 0,
        },
        where: 'id = ?',
        whereArgs: [seg.id],
      );
    }

    return AudioRetentionSweepReport(
      deletedSegments: deletedCount,
      freedBytes: freedBytes,
      protectedFlaggedSegments: protectedCount,
    );
  }

  Future<int> _deleteAudioFiles(RecordingSegment seg) async {
    var freed = 0;
    for (final path in [seg.audioOggPath, seg.audioWavPath]) {
      if (path == null || path.isEmpty) continue;
      final f = File(path);
      if (await f.exists()) {
        freed += await f.length();
        await f.delete();
      }
    }
    return freed;
  }

  Future<int> getTotalStoredAudioBytes() async {
    final d = await db;
    final res = await d.rawQuery(
      'SELECT COALESCE(SUM(audio_size_bytes), 0) AS total FROM recording_segments WHERE audio_deleted = 0',
    );
    return (res.first['total'] as int?) ?? 0;
  }

  // -------------------------------------------------------------------------
  // Habit Tasks & Structured Facts (for Charts & Reminders)
  // -------------------------------------------------------------------------
  Future<List<HabitTask>> getHabitTasks() async {
    final d = await db;
    final rows = await d.query('habit_tasks', orderBy: 'is_paused ASC, reminder_hour ASC, reminder_minute ASC');
    return rows.map(HabitTask.fromMap).toList();
  }

  Future<void> upsertHabitTask(HabitTask task) async {
    final d = await db;
    await d.insert('habit_tasks', task.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteHabitTask(String id) async {
    final d = await db;
    await d.delete('habit_tasks', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<StructuredFact>> getStructuredFacts({
    String? categoryId,
    String? itemName,
    DateTime? since,
  }) async {
    final d = await db;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (categoryId != null) {
      whereParts.add('category_id = ?');
      args.add(categoryId);
    }
    if (itemName != null) {
      whereParts.add('item_name = ?');
      args.add(itemName);
    }
    if (since != null) {
      whereParts.add('occurred_ts >= ?');
      args.add(since.millisecondsSinceEpoch);
    }
    final rows = await d.query(
      'structured_facts',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'occurred_ts DESC',
    );
    return rows.map(StructuredFact.fromMap).toList();
  }

  Future<void> insertStructuredFact(StructuredFact fact) async {
    final d = await db;
    await d.insert('structured_facts', fact.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
