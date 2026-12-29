import 'dart:convert';

/// Extensible category definition (built-in 5 + unlimited user-defined categories).
class CalendarCategory {
  const CalendarCategory({
    required this.id,
    required this.name,
    required this.iconName,
    required this.colorHex,
    required this.keywords,
    this.isSystem = false,
    this.trackAsHabit = false,
    this.description = '',
  });

  final String id;
  final String name;
  final String iconName;
  final int colorHex;
  final List<String> keywords;
  final bool isSystem;
  final bool trackAsHabit;
  final String description;

  static const String workMeetingId = 'work_meeting';
  static const String dailyReminderId = 'daily_reminder';
  static const String ideaCreativeId = 'idea_creative';
  static const String medicationHealthId = 'medication_health';
  static const String generalNoteId = 'general_note';

  static List<CalendarCategory> builtInDefaults() => const [
        CalendarCategory(
          id: workMeetingId,
          name: '工作/会议',
          iconName: 'work',
          colorHex: 0xFF4F46E5,
          keywords: ['会议', '评审', '项目', '客户', '方案', '排期', '上线', '需求', '汇报', '同事', '老板', '纪要', '开发', '测试', '联调'],
          isSystem: true,
          description: '会议纪要、项目同步、客户沟通与工作排期',
        ),
        CalendarCategory(
          id: dailyReminderId,
          name: '日常提醒',
          iconName: 'event',
          colorHex: 0xFFD97706,
          keywords: ['提醒', '记得', '别忘', '明天', '下午', '晚上', '买', '缴费', '快递', '预约', '接人', '复查', '取件', '出门'],
          isSystem: true,
          description: '生活备忘、购物清单、日程提醒与待办琐事',
        ),
        CalendarCategory(
          id: ideaCreativeId,
          name: '创意灵感',
          iconName: 'lightbulb',
          colorHex: 0xFF7C3AED,
          keywords: ['灵感', '想法', '创意', '点子', '设计', '可以做', '试试', '脑洞', '架构', '产品', '机器人', '宠物'],
          isSystem: true,
          description: '随时捕捉的灵感火花、技术方案与创作碎片',
        ),
        CalendarCategory(
          id: medicationHealthId,
          name: '吃药/健康',
          iconName: 'medication',
          colorHex: 0xFF059669,
          keywords: ['吃药', '服药', '降压药', '维生素', '鱼油', '钙片', '阿司匹林', '胰岛素', '中药', '感冒药', '血压', '血糖', '头疼', '发烧', '喝水', '运动'],
          isSystem: true,
          trackAsHabit: true,
          description: '用药打卡、症状记录与身体感受追踪',
        ),
        CalendarCategory(
          id: generalNoteId,
          name: '随手记录',
          iconName: 'notes',
          colorHex: 0xFF475569,
          keywords: [],
          isSystem: true,
          description: '日常随口记录与其他未明确归类内容',
        ),
      ];

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'icon_name': iconName,
        'color_hex': colorHex,
        'keywords_json': jsonEncode(keywords),
        'is_system': isSystem ? 1 : 0,
        'track_as_habit': trackAsHabit ? 1 : 0,
        'description': description,
      };

  factory CalendarCategory.fromMap(Map<String, Object?> map) {
    final kwRaw = (map['keywords_json'] as String?) ?? '[]';
    final decoded = (jsonDecode(kwRaw) as List<dynamic>).cast<String>();
    return CalendarCategory(
      id: map['id'] as String,
      name: map['name'] as String,
      iconName: (map['icon_name'] as String?) ?? 'label',
      colorHex: (map['color_hex'] as int?) ?? 0xFF475569,
      keywords: decoded,
      isSystem: ((map['is_system'] as int?) ?? 0) == 1,
      trackAsHabit: ((map['track_as_habit'] as int?) ?? 0) == 1,
      description: (map['description'] as String?) ?? '',
    );
  }
}

class ActionItem {
  const ActionItem({
    required this.text,
    this.done = false,
  });

  final String text;
  final bool done;

  ActionItem copyWith({String? text, bool? done}) =>
      ActionItem(text: text ?? this.text, done: done ?? this.done);

  Map<String, Object?> toJson() => {'text': text, 'done': done};

  factory ActionItem.fromJson(Map<String, dynamic> json) => ActionItem(
        text: (json['text'] as String?) ?? '',
        done: (json['done'] as bool?) ?? false,
      );
}

/// One individual raw audio recording segment from SR116 (lossless reversible storage).
class RecordingSegment {
  const RecordingSegment({
    required this.id,
    required this.entryId,
    required this.startTime,
    required this.endTime,
    required this.durationSec,
    required this.transcript,
    required this.sourceType,
    this.audioOggPath,
    this.audioWavPath,
    this.audioSizeBytes = 0,
    this.audioDeleted = false,
    this.opusFrameCount = 0,
  });

  final String id;
  final String entryId;
  final DateTime startTime;
  final DateTime endTime;
  final double durationSec;
  final String transcript;
  final String sourceType; // "OFFLINE_SYNC", "ONLINE_RECORDING", "AI_DIALOG", "DEMO"
  final String? audioOggPath;
  final String? audioWavPath;
  final int audioSizeBytes;
  final bool audioDeleted;
  final int opusFrameCount;

  RecordingSegment copyWith({
    String? id,
    String? entryId,
    DateTime? startTime,
    DateTime? endTime,
    double? durationSec,
    String? transcript,
    String? sourceType,
    String? audioOggPath,
    String? audioWavPath,
    int? audioSizeBytes,
    bool? audioDeleted,
    int? opusFrameCount,
  }) {
    return RecordingSegment(
      id: id ?? this.id,
      entryId: entryId ?? this.entryId,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      durationSec: durationSec ?? this.durationSec,
      transcript: transcript ?? this.transcript,
      sourceType: sourceType ?? this.sourceType,
      audioOggPath: audioOggPath ?? this.audioOggPath,
      audioWavPath: audioWavPath ?? this.audioWavPath,
      audioSizeBytes: audioSizeBytes ?? this.audioSizeBytes,
      audioDeleted: audioDeleted ?? this.audioDeleted,
      opusFrameCount: opusFrameCount ?? this.opusFrameCount,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'entry_id': entryId,
        'start_ts': startTime.millisecondsSinceEpoch,
        'end_ts': endTime.millisecondsSinceEpoch,
        'duration_sec': durationSec,
        'transcript': transcript,
        'source_type': sourceType,
        'audio_ogg_path': audioOggPath,
        'audio_wav_path': audioWavPath,
        'audio_size_bytes': audioSizeBytes,
        'audio_deleted': audioDeleted ? 1 : 0,
        'opus_frame_count': opusFrameCount,
      };

  factory RecordingSegment.fromMap(Map<String, Object?> map) => RecordingSegment(
        id: map['id'] as String,
        entryId: map['entry_id'] as String,
        startTime: DateTime.fromMillisecondsSinceEpoch(map['start_ts'] as int),
        endTime: DateTime.fromMillisecondsSinceEpoch(map['end_ts'] as int),
        durationSec: ((map['duration_sec'] as num?) ?? 0).toDouble(),
        transcript: (map['transcript'] as String?) ?? '',
        sourceType: (map['source_type'] as String?) ?? 'OFFLINE_SYNC',
        audioOggPath: map['audio_ogg_path'] as String?,
        audioWavPath: map['audio_wav_path'] as String?,
        audioSizeBytes: (map['audio_size_bytes'] as int?) ?? 0,
        audioDeleted: ((map['audio_deleted'] as int?) ?? 0) == 1,
        opusFrameCount: (map['opus_frame_count'] as int?) ?? 0,
      );
}

/// Consolidated calendar timeline entry (concise summary by default; expands to segments).
class CalendarEntry {
  const CalendarEntry({
    required this.id,
    required this.categoryId,
    required this.title,
    required this.briefSummary,
    required this.fullTranscript,
    required this.startTime,
    required this.endTime,
    this.isFlagged = false,
    this.keyPoints = const [],
    this.actionItems = const [],
    this.tags = const [],
    this.mergeReason,
    this.linkedHrBpm,
    this.linkedSpo2,
    this.segments = const [],
  });

  final String id;
  final String categoryId;
  final String title;
  final String briefSummary;
  final String fullTranscript;
  final DateTime startTime;
  final DateTime endTime;
  final bool isFlagged; // Flagged / archived entries are NEVER auto-deleted by retention sweeper
  final List<String> keyPoints;
  final List<ActionItem> actionItems;
  final List<String> tags;
  final String? mergeReason;
  final int? linkedHrBpm;
  final int? linkedSpo2;
  final List<RecordingSegment> segments;

  bool get isMerged => segments.length > 1;

  CalendarEntry copyWith({
    String? id,
    String? categoryId,
    String? title,
    String? briefSummary,
    String? fullTranscript,
    DateTime? startTime,
    DateTime? endTime,
    bool? isFlagged,
    List<String>? keyPoints,
    List<ActionItem>? actionItems,
    List<String>? tags,
    String? mergeReason,
    int? linkedHrBpm,
    int? linkedSpo2,
    List<RecordingSegment>? segments,
  }) {
    return CalendarEntry(
      id: id ?? this.id,
      categoryId: categoryId ?? this.categoryId,
      title: title ?? this.title,
      briefSummary: briefSummary ?? this.briefSummary,
      fullTranscript: fullTranscript ?? this.fullTranscript,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      isFlagged: isFlagged ?? this.isFlagged,
      keyPoints: keyPoints ?? this.keyPoints,
      actionItems: actionItems ?? this.actionItems,
      tags: tags ?? this.tags,
      mergeReason: mergeReason ?? this.mergeReason,
      linkedHrBpm: linkedHrBpm ?? this.linkedHrBpm,
      linkedSpo2: linkedSpo2 ?? this.linkedSpo2,
      segments: segments ?? this.segments,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'category_id': categoryId,
        'title': title,
        'brief_summary': briefSummary,
        'full_transcript': fullTranscript,
        'start_ts': startTime.millisecondsSinceEpoch,
        'end_ts': endTime.millisecondsSinceEpoch,
        'is_flagged': isFlagged ? 1 : 0,
        'key_points_json': jsonEncode(keyPoints),
        'action_items_json': jsonEncode(actionItems.map((e) => e.toJson()).toList()),
        'tags_json': jsonEncode(tags),
        'merge_reason': mergeReason,
        'linked_hr_bpm': linkedHrBpm,
        'linked_spo2': linkedSpo2,
      };

  factory CalendarEntry.fromMap(
    Map<String, Object?> map, {
    List<RecordingSegment> segments = const [],
  }) {
    final kp = ((jsonDecode((map['key_points_json'] as String?) ?? '[]')) as List)
        .cast<String>();
    final aiRaw = (jsonDecode((map['action_items_json'] as String?) ?? '[]')) as List;
    final ai = aiRaw
        .map((e) => ActionItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final tgs =
        ((jsonDecode((map['tags_json'] as String?) ?? '[]')) as List).cast<String>();
    return CalendarEntry(
      id: map['id'] as String,
      categoryId: map['category_id'] as String,
      title: (map['title'] as String?) ?? '',
      briefSummary: (map['brief_summary'] as String?) ?? '',
      fullTranscript: (map['full_transcript'] as String?) ?? '',
      startTime: DateTime.fromMillisecondsSinceEpoch(map['start_ts'] as int),
      endTime: DateTime.fromMillisecondsSinceEpoch(map['end_ts'] as int),
      isFlagged: ((map['is_flagged'] as int?) ?? 0) == 1,
      keyPoints: kp,
      actionItems: ai,
      tags: tgs,
      mergeReason: map['merge_reason'] as String?,
      linkedHrBpm: map['linked_hr_bpm'] as int?,
      linkedSpo2: map['linked_spo2'] as int?,
      segments: segments,
    );
  }
}
