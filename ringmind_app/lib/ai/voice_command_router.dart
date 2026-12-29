import '../models/calendar_models.dart';
import '../models/habit_models.dart';

/// LAYER 1: Deterministic Fixed-Format Voice Command Router.
///
/// Runs BEFORE LLM summarization so structured control commands are cleanly
/// separated from daily notes, meetings, and ideas with zero ambiguity.
///
/// Supported fixed formats (also shown in App's Voice Command Guide card):
/// - 创建打卡任务: `指令，创建任务：<名称>，<周期/时间>` / `新建打卡 <名称> <周期/时间>`
/// - 暂停打卡任务: `指令，暂停任务：<名称>` / `暂停打卡 <名称>`
/// - 恢复打卡任务: `指令，恢复任务：<名称>` / `恢复打卡 <名称>`
/// - 删除打卡任务: `指令，删除任务：<名称>` / `删除打卡 <名称>`
/// - 显式打卡:     `打卡，<名称>[剂量/备注]`
/// - 自然习惯核销: 命中已激活打卡任务关键词或通用吃药表述时同步触发打卡核销
class VoiceCommandRouter {
  static const List<Map<String, String>> commandGuideExamples = [
    {
      'title': '语音新建打卡任务',
      'pattern': '指令，创建任务：降压药，每天早上8点',
      'alt': '也支持：指令，创建任务：维生素D3，每两天中午12点',
    },
    {
      'title': '语音暂停 / 恢复任务',
      'pattern': '指令，暂停任务：降压药',
      'alt': '恢复时说：指令，恢复任务：降压药',
    },
    {
      'title': '语音删除打卡任务',
      'pattern': '指令，删除任务：降压药',
      'alt': '删除后将停止对应周期的提醒',
    },
    {
      'title': '语音完成打卡核销',
      'pattern': '打卡，降压药一片',
      'alt': '日常直接说“我吃降压药了”也会自动识别并核销提醒',
    },
    {
      'title': '语音遥控电脑 T3 Code',
      'pattern': '指令，电脑：用 Codex 跑一遍单元测试并修报错',
      'alt': '也支持：指令，T3：让 Claude 检查最新提交',
    },
  ];

  static final RegExp _cmdPrefixRe = RegExp(
    r'^(?:语音)?指令[，,、：:\s]+(.+)$',
  );

  static final RegExp _createRe = RegExp(
    r'^(?:创建|新建|添加|设置)(?:打卡)?任务[：:，,\s]*(.+)$',
  );

  static final RegExp _pauseRe = RegExp(
    r'^(?:暂停|停止|关闭)(?:打卡)?任务[：:，,\s]*(.+)$',
  );

  static final RegExp _resumeRe = RegExp(
    r'^(?:恢复|开启|继续|重启)(?:打卡)?任务[：:，,\s]*(.+)$',
  );

  static final RegExp _deleteRe = RegExp(
    r'^(?:删除|移除|取消)(?:打卡)?任务[：:，,\s]*(.+)$',
  );

  static final RegExp _t3RemoteRe = RegExp(
    r'^(?:电脑|T3|t3|T3Code|t3code|代码助手|远程电脑)[：:，,\s]+(.+)$',
  );

  static final RegExp _explicitCheckinRe = RegExp(
    r'^(?:语音)?打卡[，,：:\s]+(.+)$',
  );

  /// Route a transcript into a control command, explicit/natural check-in, or journal note.
  static VoiceRouteResult route(
    String rawTranscript, {
    List<HabitTask> activeTasks = const [],
  }) {
    final cleaned = rawTranscript.trim().replaceAll(RegExp(r'[。！!]+$'), '').trim();
    if (cleaned.isEmpty) {
      return VoiceRouteResult(
        layer: VoiceIntentLayer.journalOrMeeting,
        originalText: rawTranscript,
      );
    }

    // 1. Check explicit command prefix (`指令，...`) or direct fixed command verbs
    final prefixMatch = _cmdPrefixRe.firstMatch(cleaned);
    final body = prefixMatch != null ? prefixMatch.group(1)!.trim() : cleaned;

    final createMatch = _createRe.firstMatch(body);
    if (createMatch != null) {
      return _parseCreateTask(rawTranscript, createMatch.group(1)!.trim());
    }

    final pauseMatch = _pauseRe.firstMatch(body);
    if (pauseMatch != null) {
      final name = _cleanTaskName(pauseMatch.group(1)!);
      return VoiceRouteResult(
        layer: VoiceIntentLayer.commandPauseTask,
        originalText: rawTranscript,
        taskName: name,
        matchedRuleLabel: '固定指令 · 暂停任务',
      );
    }

    final resumeMatch = _resumeRe.firstMatch(body);
    if (resumeMatch != null) {
      final name = _cleanTaskName(resumeMatch.group(1)!);
      return VoiceRouteResult(
        layer: VoiceIntentLayer.commandResumeTask,
        originalText: rawTranscript,
        taskName: name,
        matchedRuleLabel: '固定指令 · 恢复任务',
      );
    }

    final deleteMatch = _deleteRe.firstMatch(body);
    if (deleteMatch != null) {
      final name = _cleanTaskName(deleteMatch.group(1)!);
      return VoiceRouteResult(
        layer: VoiceIntentLayer.commandDeleteTask,
        originalText: rawTranscript,
        taskName: name,
        matchedRuleLabel: '固定指令 · 删除任务',
      );
    }

    // Remote T3 Code Server control (`指令，电脑：用 Codex 跑测试` / `指令，T3：...`)
    final t3Match = _t3RemoteRe.firstMatch(body);
    if (t3Match != null) {
      final prompt = t3Match.group(1)!.trim();
      var provider = 'claude-code';
      final lower = prompt.toLowerCase();
      if (lower.contains('codex')) {
        provider = 'codex';
      } else if (lower.contains('antigravity') || prompt.contains('反重力')) {
        provider = 'antigravity';
      }
      return VoiceRouteResult(
        layer: VoiceIntentLayer.commandT3Remote,
        originalText: rawTranscript,
        t3Provider: provider,
        t3Prompt: prompt,
        matchedRuleLabel: '固定指令 · T3 Code 遥控 ($provider)',
      );
    }

    // 2. Explicit check-in format (`打卡，降压药一片`)
    final explicitCheckin = _explicitCheckinRe.firstMatch(cleaned);
    if (explicitCheckin != null) {
      final detail = explicitCheckin.group(1)!.trim();
      final matchedTask = _matchExistingTask(detail, activeTasks);
      final dose = extractDose(detail);
      final name = matchedTask?.name ?? _stripDose(detail);
      return VoiceRouteResult(
        layer: VoiceIntentLayer.habitCheckin,
        originalText: rawTranscript,
        taskName: name.isEmpty ? detail : name,
        categoryId: matchedTask?.categoryId ?? _inferCategoryForTaskName(name),
        doseOrDetail: dose,
        matchedRuleLabel: '固定指令 · 语音打卡',
      );
    }

    // 3. Natural spoken check-in against active habits (only for short utterance <= 45 chars
    // so long meetings mentioning "吃药" in passing don't get misrouted as bare check-ins).
    if (cleaned.length <= 45) {
      final matchedTask = _matchExistingTask(cleaned, activeTasks);
      final hasCompletionCue = RegExp(
        r'(吃了|吃过|吃药|服药|喝了|打卡|完成了|做了|刚吃|已经吃|服了)',
      ).hasMatch(cleaned);
      if (matchedTask != null && hasCompletionCue) {
        return VoiceRouteResult(
          layer: VoiceIntentLayer.habitCheckin,
          originalText: rawTranscript,
          taskName: matchedTask.name,
          categoryId: matchedTask.categoryId,
          doseOrDetail: extractDose(cleaned),
          matchedRuleLabel: '习惯核销 · ${matchedTask.name}',
        );
      }
    }

    return VoiceRouteResult(
      layer: VoiceIntentLayer.journalOrMeeting,
      originalText: rawTranscript,
    );
  }

  static VoiceRouteResult _parseCreateTask(String rawTranscript, String spec) {
    // Split task name and schedule part using comma / colon / whitespace / schedule keyword
    final parts = spec.split(RegExp(r'[，,、；;]+')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    String taskName;
    String scheduleText;
    if (parts.length >= 2) {
      taskName = _cleanTaskName(parts.first);
      scheduleText = parts.sublist(1).join(' ');
    } else {
      final splitRe = RegExp(r'^(.+?)\s*(每|每天|每两|每二|每三|每\d|每周|早上|上午|中午|下午|晚上|\d{1,2}[点:])(.*)$');
      final m = splitRe.firstMatch(spec);
      if (m != null) {
        taskName = _cleanTaskName(m.group(1)!);
        scheduleText = '${m.group(2)}${m.group(3)}';
      } else {
        taskName = _cleanTaskName(spec);
        scheduleText = '';
      }
    }

    var recType = RecurrenceType.daily;
    var intervalDays = 1;
    var weekdays = <int>[1, 2, 3, 4, 5, 6, 7];

    // Parse "每N天" / "每两天" / "隔天"
    final everyN = RegExp(r'(?:每|隔)\s*([两二三四五六七八九十\d]+)\s*天').firstMatch(scheduleText);
    if (everyN != null) {
      final n = _parseChineseOrArabicInt(everyN.group(1)!) ?? 2;
      if (n > 1) {
        recType = RecurrenceType.everyNDays;
        intervalDays = n;
      }
    } else if (scheduleText.contains('隔天')) {
      recType = RecurrenceType.everyNDays;
      intervalDays = 2;
    } else if (RegExp(r'(?:每周|星期|周)[一二三四五六日天]+').hasMatch(scheduleText)) {
      final parsedDays = _parseWeekdays(scheduleText);
      if (parsedDays.isNotEmpty) {
        recType = RecurrenceType.weekdays;
        weekdays = parsedDays;
      }
    }

    final (hour, minute) = _parseTimeOfDay(scheduleText);

    return VoiceRouteResult(
      layer: VoiceIntentLayer.commandCreateTask,
      originalText: rawTranscript,
      taskName: taskName.isEmpty ? '未命名打卡任务' : taskName,
      categoryId: _inferCategoryForTaskName(taskName),
      recurrenceType: recType,
      intervalDays: intervalDays,
      weekdays: weekdays,
      reminderHour: hour,
      reminderMinute: minute,
      matchedRuleLabel: '固定指令 · 创建打卡任务',
    );
  }

  static HabitTask? _matchExistingTask(String text, List<HabitTask> tasks) {
    for (final t in tasks) {
      if (t.isPaused) continue;
      if (text.contains(t.name)) return t;
      for (final kw in t.keywords) {
        if (kw.isNotEmpty && text.contains(kw)) return t;
      }
    }
    return null;
  }

  static String _cleanTaskName(String raw) {
    return raw
        .replaceAll(RegExp(r'^[：:，,\s]+'), '')
        .replaceAll(RegExp(r'[。！!，,\s]+$'), '')
        .replaceAll(RegExp(r'^(?:吃|服用|喝|做)?'), '')
        .trim();
  }

  static String extractDose(String text) {
    final m = RegExp(r'([半一二两三四五六七八九十\d.]+\s*(?:片|粒|颗|包|袋|毫升|ml|mg|克|滴|杯|次))').firstMatch(text);
    return m?.group(1) ?? '';
  }

  static String _stripDose(String text) {
    return text
        .replaceAll(RegExp(r'[半一二两三四五六七八九十\d.]+\s*(?:片|粒|颗|包|袋|毫升|ml|mg|克|滴|杯|次)'), '')
        .replaceAll(RegExp(r'(?:已完成|完成了|吃了|服了|刚吃|已经吃|了)$'), '')
        .trim();
  }

  static String _inferCategoryForTaskName(String name) {
    if (RegExp(r'(药|维生素|鱼油|钙|胰岛素|血压|血糖|喝水|保健|叶酸|益生菌)').hasMatch(name)) {
      return CalendarCategory.medicationHealthId;
    }
    if (RegExp(r'(汇报|周报|例会|站会|项目|工作)').hasMatch(name)) {
      return CalendarCategory.workMeetingId;
    }
    return CalendarCategory.dailyReminderId;
  }

  static (int, int) _parseTimeOfDay(String text) {
    // Format HH:mm
    final colon = RegExp(r'(\d{1,2})\s*[:：]\s*(\d{1,2})').firstMatch(text);
    if (colon != null) {
      final h = int.tryParse(colon.group(1)!) ?? 9;
      final m = int.tryParse(colon.group(2)!) ?? 0;
      return (h.clamp(0, 23), m.clamp(0, 59));
    }

    // Chinese spoken time: 早上8点半 / 晚上9点15 / 中午12点
    final cn = RegExp(r'(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上)?\s*([零一二两三四五六七八九十\d]+)\s*点\s*(半|[零一二三四五六七八九十\d]+)?').firstMatch(text);
    if (cn != null) {
      final period = cn.group(1) ?? '';
      var h = _parseChineseOrArabicInt(cn.group(2)!) ?? 9;
      var m = 0;
      final minPart = cn.group(3);
      if (minPart == '半') {
        m = 30;
      } else if (minPart != null) {
        m = _parseChineseOrArabicInt(minPart) ?? 0;
      }
      if ((period == '下午' || period == '傍晚' || period == '晚上') && h < 12) {
        h += 12;
      } else if (period == '中午' && h < 11) {
        h += 12;
      }
      return (h.clamp(0, 23), m.clamp(0, 59));
    }

    if (text.contains('早') || text.contains('晨')) return (8, 0);
    if (text.contains('午')) return (12, 0);
    if (text.contains('下午')) return (15, 0);
    if (text.contains('晚') || text.contains('睡前')) return (20, 0);
    return (9, 0);
  }

  static List<int> _parseWeekdays(String text) {
    const map = {'一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '日': 7, '天': 7};
    final out = <int>[];
    for (final entry in map.entries) {
      if (text.contains(entry.key)) {
        if (!out.contains(entry.value)) out.add(entry.value);
      }
    }
    out.sort();
    return out;
  }

  static int? _parseChineseOrArabicInt(String raw) {
    final direct = int.tryParse(raw);
    if (direct != null) return direct;
    const digits = {
      '零': 0, '一': 1, '二': 2, '两': 2, '三': 3, '四': 4,
      '五': 5, '六': 6, '七': 7, '八': 8, '九': 9,
    };
    if (raw == '十') return 10;
    if (raw.contains('十')) {
      final parts = raw.split('十');
      final tens = parts[0].isEmpty ? 1 : (digits[parts[0]] ?? 1);
      final ones = parts.length > 1 && parts[1].isNotEmpty ? (digits[parts[1]] ?? 0) : 0;
      return tens * 10 + ones;
    }
    return digits[raw];
  }
}
