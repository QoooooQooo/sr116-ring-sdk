import 'dart:convert';

/// Flexible recurrence patterns for voice-managed habit / check-in tasks.
enum RecurrenceType {
  daily,       // 每天
  everyNDays,  // 每 N 天（如每两天一次）
  weekdays,    // 指定周几（1=周一 .. 7=周日）
}

/// User-defined or voice-created recurring habit / check-in task (e.g., 降压药, 维生素D3, 喝水).
class HabitTask {
  const HabitTask({
    required this.id,
    required this.name,
    required this.categoryId,
    required this.recurrenceType,
    this.intervalDays = 1,
    this.weekdays = const [1, 2, 3, 4, 5, 6, 7],
    required this.reminderHour,
    required this.reminderMinute,
    this.graceMinutes = 60,
    this.keywords = const [],
    this.isPaused = false,
    this.ringVibrateOnMiss = true,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String categoryId;
  final RecurrenceType recurrenceType;
  final int intervalDays; // Used when recurrenceType == everyNDays
  final List<int> weekdays; // 1=Mon .. 7=Sun
  final int reminderHour;
  final int reminderMinute;
  final int graceMinutes; // Notify if no check-in within graceMinutes after reminder time
  final List<String> keywords;
  final bool isPaused;
  final bool ringVibrateOnMiss; // Trigger SR116 0x0004 vibrate/LED if connected
  final DateTime createdAt;

  String get reminderTimeLabel =>
      '${reminderHour.toString().padLeft(2, '0')}:${reminderMinute.toString().padLeft(2, '0')}';

  String get recurrenceLabel {
    switch (recurrenceType) {
      case RecurrenceType.daily:
        return '每天 $reminderTimeLabel';
      case RecurrenceType.everyNDays:
        return '每 $intervalDays 天 $reminderTimeLabel';
      case RecurrenceType.weekdays:
        const names = {1: '一', 2: '二', 3: '三', 4: '四', 5: '五', 6: '六', 7: '日'};
        final text = weekdays.map((d) => '周${names[d] ?? d}').join('/');
        return '$text $reminderTimeLabel';
    }
  }

  /// Whether this habit is scheduled to occur on [day].
  bool isScheduledOn(DateTime day) {
    if (isPaused) return false;
    final dayOnly = DateTime(day.year, day.month, day.day);
    final anchorOnly = DateTime(createdAt.year, createdAt.month, createdAt.day);
    switch (recurrenceType) {
      case RecurrenceType.daily:
        return true;
      case RecurrenceType.everyNDays:
        final step = intervalDays < 1 ? 1 : intervalDays;
        final diff = dayOnly.difference(anchorOnly).inDays;
        return diff % step == 0;
      case RecurrenceType.weekdays:
        return weekdays.contains(dayOnly.weekday);
    }
  }

  HabitTask copyWith({
    String? id,
    String? name,
    String? categoryId,
    RecurrenceType? recurrenceType,
    int? intervalDays,
    List<int>? weekdays,
    int? reminderHour,
    int? reminderMinute,
    int? graceMinutes,
    List<String>? keywords,
    bool? isPaused,
    bool? ringVibrateOnMiss,
    DateTime? createdAt,
  }) {
    return HabitTask(
      id: id ?? this.id,
      name: name ?? this.name,
      categoryId: categoryId ?? this.categoryId,
      recurrenceType: recurrenceType ?? this.recurrenceType,
      intervalDays: intervalDays ?? this.intervalDays,
      weekdays: weekdays ?? this.weekdays,
      reminderHour: reminderHour ?? this.reminderHour,
      reminderMinute: reminderMinute ?? this.reminderMinute,
      graceMinutes: graceMinutes ?? this.graceMinutes,
      keywords: keywords ?? this.keywords,
      isPaused: isPaused ?? this.isPaused,
      ringVibrateOnMiss: ringVibrateOnMiss ?? this.ringVibrateOnMiss,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'category_id': categoryId,
        'recurrence_type': recurrenceType.name,
        'interval_days': intervalDays,
        'weekdays_json': jsonEncode(weekdays),
        'reminder_hour': reminderHour,
        'reminder_minute': reminderMinute,
        'grace_minutes': graceMinutes,
        'keywords_json': jsonEncode(keywords),
        'is_paused': isPaused ? 1 : 0,
        'ring_vibrate_on_miss': ringVibrateOnMiss ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory HabitTask.fromMap(Map<String, Object?> map) {
    final recStr = (map['recurrence_type'] as String?) ?? 'daily';
    final rec = RecurrenceType.values.firstWhere(
      (e) => e.name == recStr,
      orElse: () => RecurrenceType.daily,
    );
    return HabitTask(
      id: map['id'] as String,
      name: map['name'] as String,
      categoryId: map['category_id'] as String,
      recurrenceType: rec,
      intervalDays: (map['interval_days'] as int?) ?? 1,
      weekdays: ((jsonDecode((map['weekdays_json'] as String?) ?? '[1,2,3,4,5,6,7]')) as List)
          .cast<int>(),
      reminderHour: (map['reminder_hour'] as int?) ?? 8,
      reminderMinute: (map['reminder_minute'] as int?) ?? 0,
      graceMinutes: (map['grace_minutes'] as int?) ?? 60,
      keywords: ((jsonDecode((map['keywords_json'] as String?) ?? '[]')) as List)
          .cast<String>(),
      isPaused: ((map['is_paused'] as int?) ?? 0) == 1,
      ringVibrateOnMiss: ((map['ring_vibrate_on_miss'] as int?) ?? 1) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
    );
  }
}

/// Structured extracted fact / habit check-in event (e.g., exact medication kind + dose + time).
class StructuredFact {
  const StructuredFact({
    required this.id,
    required this.categoryId,
    required this.itemName,
    required this.occurredAt,
    this.entryId,
    this.habitTaskId,
    this.doseOrDetail = '',
    this.rawText = '',
  });

  final String id;
  final String categoryId;
  final String itemName; // e.g., "降压药", "维生素D3", "鱼油"
  final DateTime occurredAt;
  final String? entryId;
  final String? habitTaskId;
  final String doseOrDetail; // e.g., "1片", "2粒"
  final String rawText;

  Map<String, Object?> toMap() => {
        'id': id,
        'category_id': categoryId,
        'item_name': itemName,
        'occurred_ts': occurredAt.millisecondsSinceEpoch,
        'entry_id': entryId,
        'habit_task_id': habitTaskId,
        'dose_or_detail': doseOrDetail,
        'raw_text': rawText,
      };

  factory StructuredFact.fromMap(Map<String, Object?> map) => StructuredFact(
        id: map['id'] as String,
        categoryId: map['category_id'] as String,
        itemName: map['item_name'] as String,
        occurredAt: DateTime.fromMillisecondsSinceEpoch(map['occurred_ts'] as int),
        entryId: map['entry_id'] as String?,
        habitTaskId: map['habit_task_id'] as String?,
        doseOrDetail: (map['dose_or_detail'] as String?) ?? '',
        rawText: (map['raw_text'] as String?) ?? '',
      );
}

/// Deterministic layer-1 voice routing classification before entering LLM summarization.
enum VoiceIntentLayer {
  commandCreateTask,
  commandPauseTask,
  commandResumeTask,
  commandDeleteTask,
  commandT3Remote, // 语音遥控电脑端 T3 Code Server (Claude Code / Codex / Antigravity)
  habitCheckin,
  journalOrMeeting,
}

class VoiceRouteResult {
  const VoiceRouteResult({
    required this.layer,
    required this.originalText,
    this.taskName,
    this.categoryId,
    this.recurrenceType,
    this.intervalDays,
    this.weekdays,
    this.reminderHour,
    this.reminderMinute,
    this.doseOrDetail,
    this.t3Provider,
    this.t3Prompt,
    this.matchedRuleLabel,
  });

  final VoiceIntentLayer layer;
  final String originalText;
  final String? taskName;
  final String? categoryId;
  final RecurrenceType? recurrenceType;
  final int? intervalDays;
  final List<int>? weekdays;
  final int? reminderHour;
  final int? reminderMinute;
  final String? doseOrDetail;
  final String? t3Provider; // "claude-code", "codex", "antigravity"
  final String? t3Prompt;
  final String? matchedRuleLabel;

  bool get isControlCommand =>
      layer == VoiceIntentLayer.commandCreateTask ||
      layer == VoiceIntentLayer.commandPauseTask ||
      layer == VoiceIntentLayer.commandResumeTask ||
      layer == VoiceIntentLayer.commandDeleteTask ||
      layer == VoiceIntentLayer.commandT3Remote;
}
