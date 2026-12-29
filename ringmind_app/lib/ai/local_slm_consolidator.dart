import 'dart:convert';
import 'dart:io';

import '../models/calendar_models.dart';
import '../models/habit_models.dart';
import 'voice_command_router.dart';

/// Output of the pure-offline summarizer / consolidator / classifier.
class ConsolidationResult {
  const ConsolidationResult({
    required this.mergeWithPrevious,
    required this.mergeReason,
    required this.categoryId,
    required this.shortTitle,
    required this.briefSummary,
    required this.keyPoints,
    required this.actionItems,
    required this.tags,
    required this.extractedFacts,
    required this.suggestFlag,
    required this.engineUsed,
  });

  final bool mergeWithPrevious;
  final String mergeReason;
  final String categoryId;
  final String shortTitle;
  final String briefSummary;
  final List<String> keyPoints;
  final List<ActionItem> actionItems;
  final List<String> tags;
  final List<ExtractedFactDraft> extractedFacts;
  final bool suggestFlag;
  final String engineUsed;
}

class ExtractedFactDraft {
  const ExtractedFactDraft({
    required this.categoryId,
    required this.itemName,
    this.doseOrDetail = '',
  });

  final String categoryId;
  final String itemName;
  final String doseOrDetail;
}

/// Optional callback hook for pluggable local GGUF inference (`llamadart` Qwen2.5-0.5B/1.5B).
typedef LocalLlmJsonGenerator = Future<String?> Function(String systemPrompt, String userPrompt);

/// LAYER 3: Pure-Offline Lightweight Text Consolidator, Classifier & Entity Extractor.
///
/// Supports two modes seamlessly (100% offline, zero cloud calls):
/// 1. Local GGUF SLM (`Qwen2.5-0.5B-Instruct` / `Qwen2.5-1.5B-Instruct` / `Qwen3-0.6B`)
///    when a `.gguf` file is present in `<appDocs>/models/slm/` and a generator hook is wired.
///    Long transcripts automatically use rolling chunked summarization so 1+ hour recordings
///    stay well within iOS RAM limits.
/// 2. Zero-dependency Deterministic Rule + Bigram Similarity Engine (instant offline fallback
///    so the full pipeline works out-of-the-box before importing GGUF weights).
class LocalSlmConsolidator {
  LocalSlmConsolidator({this.llmGenerator});

  LocalLlmJsonGenerator? llmGenerator;
  String? activeGgufModelPath;
  String activeModelLabel = '内置离线规则引擎 (零模型就绪)';

  /// Inspect `<modelsDir>/slm/` for any imported `.gguf` model file.
  Future<void> scanLocalModelDirectory(Directory slmDir) async {
    if (!await slmDir.exists()) {
      activeGgufModelPath = null;
      activeModelLabel = '内置离线规则引擎 (待导入 Qwen GGUF)';
      return;
    }
    final files = slmDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.gguf'))
        .toList();
    if (files.isEmpty) {
      activeGgufModelPath = null;
      activeModelLabel = '内置离线规则引擎 (待导入 Qwen GGUF)';
      return;
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    activeGgufModelPath = files.first.path;
    final name = files.first.uri.pathSegments.last;
    activeModelLabel = '本地 GGUF 就绪 · $name';
  }

  /// Consolidate a newly transcribed recording against an optional recent calendar entry.
  Future<ConsolidationResult> consolidate({
    required String newTranscript,
    required DateTime recordingStart,
    required List<CalendarCategory> categories,
    CalendarEntry? previousEntry,
    int mergeWindowMinutes = 30,
    List<HabitTask> habitTasks = const [],
  }) async {
    final canConsiderMerge = previousEntry != null &&
        recordingStart.difference(previousEntry.endTime).inMinutes.abs() <= mergeWindowMinutes;

    // For very long transcripts (> 1800 Chinese chars), run rolling chunk pre-condensation first.
    final condensedInput = _rollingPreCondenseIfLong(newTranscript);

    // 1. Try local offline GGUF SLM if wired & model present
    if (activeGgufModelPath != null && llmGenerator != null) {
      try {
        final rawJson = await llmGenerator!(
          _buildSystemPrompt(categories),
          _buildUserPrompt(
            newTranscript: condensedInput,
            previousEntry: canConsiderMerge ? previousEntry : null,
            gapMinutes: previousEntry == null
                ? 999
                : recordingStart.difference(previousEntry.endTime).inMinutes.abs(),
          ),
        );
        if (rawJson != null && rawJson.trim().isNotEmpty) {
          final parsed = _parseModelJson(
            rawJson,
            categories: categories,
            fallbackText: newTranscript,
            canConsiderMerge: canConsiderMerge,
          );
          if (parsed != null) return parsed;
        }
      } catch (_) {
        // Gracefully fall back to deterministic engine on malformed JSON or memory pressure.
      }
    }

    // 2. Deterministic pure-offline engine (zero latency, predictable, 100% private)
    return _consolidateDeterministically(
      newTranscript: newTranscript,
      categories: categories,
      previousEntry: canConsiderMerge ? previousEntry : null,
      gapMinutes: previousEntry == null
          ? 999
          : recordingStart.difference(previousEntry.endTime).inMinutes.abs(),
      habitTasks: habitTasks,
    );
  }

  /// Rolling chunk pre-condensation for multi-hour meetings so context stays compact.
  String _rollingPreCondenseIfLong(String text) {
    if (text.length <= 1800) return text;
    final sentences = _splitSentences(text);
    final selected = <String>[];
    var totalLen = 0;
    for (var i = 0; i < sentences.length; i++) {
      final s = sentences[i];
      final isEdge = i < 4 || i >= sentences.length - 4;
      final hasKeySignal = RegExp(r'(决定|确定|结论|方案|需要|必须|安排|下周|明天|负责|问题|总结|吃药|提醒)').hasMatch(s);
      if (isEdge || hasKeySignal) {
        selected.add(s);
        totalLen += s.length;
        if (totalLen >= 1600) break;
      }
    }
    return selected.isEmpty ? text.substring(0, 1600) : selected.join('。');
  }

  String _buildSystemPrompt(List<CalendarCategory> categories) {
    final catList = categories.map((c) => '${c.id}(${c.name}:${c.description})').join('; ');
    return '你是纯本地离线语音整理助手，只做归纳总结、分类与连续录音合并判断，不闲聊、不编造。'
        '可选分类ID：$catList。'
        '严格仅输出JSON：{"merge_with_previous":bool,"merge_reason":string,"category":string,'
        '"short_title":string,"brief_summary":string,"key_points":[string],"action_items":[string],'
        '"tags":[string],"items":[{"name":string,"dose":string}],"suggest_flag":bool}';
  }

  String _buildUserPrompt({
    required String newTranscript,
    CalendarEntry? previousEntry,
    required int gapMinutes,
  }) {
    if (previousEntry == null) {
      return '请归纳并分类以下录音原文：\n$newTranscript';
    }
    final prevTail = previousEntry.fullTranscript.length > 200
        ? previousEntry.fullTranscript.substring(previousEntry.fullTranscript.length - 200)
        : previousEntry.fullTranscript;
    return '上一条记录（距今$gapMinutes分钟，分类:${previousEntry.categoryId}，标题:${previousEntry.title}）：\n'
        '摘要：${previousEntry.briefSummary}\n末尾：$prevTail\n\n'
        '新录音原文：\n$newTranscript\n'
        '判断新录音与上一条是否为同一连续话题/会议补充；若是独立逻辑(如工作转吃药)必须设 merge_with_previous=false。';
  }

  ConsolidationResult? _parseModelJson(
    String raw, {
    required List<CalendarCategory> categories,
    required String fallbackText,
    required bool canConsiderMerge,
  }) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    final map = jsonDecode(raw.substring(start, end + 1)) as Map<String, dynamic>;

    final validIds = categories.map((c) => c.id).toSet();
    final cat = (map['category'] as String?) ?? CalendarCategory.generalNoteId;
    final resolvedCat = validIds.contains(cat) ? cat : CalendarCategory.generalNoteId;

    final rawItems = (map['items'] as List<dynamic>?) ?? const [];
    final facts = <ExtractedFactDraft>[];
    for (final it in rawItems) {
      if (it is Map) {
        final name = (it['name'] as String?)?.trim() ?? '';
        if (name.isNotEmpty) {
          facts.add(ExtractedFactDraft(
            categoryId: resolvedCat,
            itemName: name,
            doseOrDetail: (it['dose'] as String?)?.trim() ?? '',
          ));
        }
      }
    }

    return ConsolidationResult(
      mergeWithPrevious: canConsiderMerge && ((map['merge_with_previous'] as bool?) ?? false),
      mergeReason: (map['merge_reason'] as String?) ?? '',
      categoryId: resolvedCat,
      shortTitle: ((map['short_title'] as String?) ?? '').trim().isNotEmpty
          ? (map['short_title'] as String).trim()
          : _makeTitle(fallbackText),
      briefSummary: ((map['brief_summary'] as String?) ?? '').trim().isNotEmpty
          ? (map['brief_summary'] as String).trim()
          : _makeBriefSummary(fallbackText),
      keyPoints: ((map['key_points'] as List<dynamic>?) ?? const []).cast<String>(),
      actionItems: ((map['action_items'] as List<dynamic>?) ?? const [])
          .map((e) => ActionItem(text: e.toString()))
          .toList(),
      tags: ((map['tags'] as List<dynamic>?) ?? const []).cast<String>(),
      extractedFacts: facts,
      suggestFlag: (map['suggest_flag'] as bool?) ?? false,
      engineUsed: activeModelLabel,
    );
  }

  ConsolidationResult _consolidateDeterministically({
    required String newTranscript,
    required List<CalendarCategory> categories,
    CalendarEntry? previousEntry,
    required int gapMinutes,
    required List<HabitTask> habitTasks,
  }) {
    final newCat = _classifyCategory(newTranscript, categories, habitTasks);
    final extractedFacts = extractStructuredFacts(
      newTranscript,
      categoryId: newCat,
      habitTasks: habitTasks,
    );

    // Continuous recording merge decision
    var shouldMerge = false;
    var mergeReason = '';
    if (previousEntry != null) {
      final hasContinuationCue = RegExp(
        r'^(?:对了|另外|还有|再补充|补充一下|接着刚才|刚才忘说|继续说|然后|顺便补一句|刚才那个)',
      ).hasMatch(newTranscript.trim());
      final sameCategory = previousEntry.categoryId == newCat ||
          newCat == CalendarCategory.generalNoteId;
      final similarity = _bigramJaccard(previousEntry.fullTranscript, newTranscript);

      // Never merge an explicit medication check-in into a work/meeting note!
      final crossDomainBlock =
          previousEntry.categoryId != newCat &&
          (newCat == CalendarCategory.medicationHealthId ||
              previousEntry.categoryId == CalendarCategory.medicationHealthId);

      if (!crossDomainBlock) {
        if (hasContinuationCue && gapMinutes <= 20) {
          shouldMerge = true;
          mergeReason = '检测到连续补充语境（间隔 $gapMinutes 分钟）';
        } else if (sameCategory && similarity >= 0.14 && gapMinutes <= 30) {
          shouldMerge = true;
          mergeReason = '同类别连续主题（词面重合 ${(similarity * 100).round()}%，间隔 $gapMinutes 分钟）';
        } else if (sameCategory &&
            newCat == CalendarCategory.workMeetingId &&
            gapMinutes <= 12) {
          shouldMerge = true;
          mergeReason = '短间隔连续会议片段（间隔 $gapMinutes 分钟）';
        }
      }
    }

    final finalCategory = shouldMerge ? previousEntry!.categoryId : newCat;
    final combinedForSummary = shouldMerge
        ? '${previousEntry!.fullTranscript}\n$newTranscript'
        : newTranscript;

    final title = _makeTitle(combinedForSummary, facts: extractedFacts);
    final summary = _makeBriefSummary(combinedForSummary);
    final keyPoints = _extractKeyPoints(combinedForSummary);
    final actionItems = _extractActionItems(combinedForSummary);
    final tags = _extractTags(combinedForSummary, finalCategory, extractedFacts);
    final suggestFlag = finalCategory == CalendarCategory.workMeetingId &&
        (combinedForSummary.length >= 80 ||
            RegExp(r'(重要|评审|合同|报价|确定|决策|会议纪要)').hasMatch(combinedForSummary));

    return ConsolidationResult(
      mergeWithPrevious: shouldMerge,
      mergeReason: mergeReason,
      categoryId: finalCategory,
      shortTitle: title,
      briefSummary: summary,
      keyPoints: keyPoints,
      actionItems: actionItems,
      tags: tags,
      extractedFacts: extractedFacts,
      suggestFlag: suggestFlag,
      engineUsed: '内置离线规则与语义引擎',
    );
  }

  String _classifyCategory(
    String text,
    List<CalendarCategory> categories,
    List<HabitTask> habitTasks,
  ) {
    // Check user-defined custom categories & active habit names first so custom rules win
    var bestId = CalendarCategory.generalNoteId;
    var bestScore = 0;

    for (final cat in categories) {
      if (cat.id == CalendarCategory.generalNoteId) continue;
      var score = 0;
      for (final kw in cat.keywords) {
        if (kw.isNotEmpty && text.contains(kw)) {
          score += cat.isSystem ? 2 : 3;
        }
      }
      if (!cat.isSystem && text.contains(cat.name)) {
        score += 4;
      }
      if (score > bestScore) {
        bestScore = score;
        bestId = cat.id;
      }
    }

    for (final task in habitTasks) {
      if (text.contains(task.name)) {
        return task.categoryId;
      }
    }
    return bestId;
  }

  /// Extract concrete medication / habit entities (e.g., 降压药 1片, 维生素D3 2粒).
  static List<ExtractedFactDraft> extractStructuredFacts(
    String text, {
    required String categoryId,
    List<HabitTask> habitTasks = const [],
  }) {
    final facts = <ExtractedFactDraft>[];
    final seenNames = <String>{};
    final dose = VoiceCommandRouter.extractDose(text);

    // 1. Match known medication names & common health items
    const knownItems = [
      '降压药', '降糖药', '维生素D3', '维生素D', '维生素C', '维生素B', '复合维生素',
      '鱼油', '钙片', '阿司匹林', '二甲双胍', '胰岛素', '叶酸', '益生菌',
      '感冒药', '退烧药', '布洛芬', '消炎药', '中药', '安眠药', '褪黑素',
      '护肝片', '辅酶Q10',
    ];
    for (final item in knownItems) {
      if (text.contains(item) && seenNames.add(item)) {
        facts.add(ExtractedFactDraft(
          categoryId: CalendarCategory.medicationHealthId,
          itemName: item,
          doseOrDetail: dose,
        ));
      }
    }

    // 2. Match any user-created habit task names
    for (final task in habitTasks) {
      if (text.contains(task.name) && seenNames.add(task.name)) {
        facts.add(ExtractedFactDraft(
          categoryId: task.categoryId,
          itemName: task.name,
          doseOrDetail: dose,
        ));
      }
    }

    // 3. Generic "吃药" fallback if user just said "我吃药了" without naming a drug
    if (facts.isEmpty && RegExp(r'(吃药|服药|吃了药|吃过药)').hasMatch(text)) {
      facts.add(ExtractedFactDraft(
        categoryId: CalendarCategory.medicationHealthId,
        itemName: '常规用药',
        doseOrDetail: dose,
      ));
    }

    return facts;
  }

  static List<String> _splitSentences(String text) {
    return text
        .split(RegExp(r'[。！？!?\n]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static String _makeTitle(String text, {List<ExtractedFactDraft> facts = const []}) {
    if (facts.isNotEmpty && text.length <= 45) {
      final names = facts.map((f) => f.itemName).take(2).join('与');
      return '记录：$names';
    }
    final sentences = _splitSentences(text);
    final first = sentences.isEmpty ? text.trim() : sentences.first;
    final stripped = first.replaceAll(RegExp(r'^(?:对了|另外|还有|刚才|今天|现在|我刚|我刚才)[，,\s]*'), '');
    if (stripped.length <= 18) return stripped.isEmpty ? '语音记录' : stripped;
    return '${stripped.substring(0, 18)}…';
  }

  static String _makeBriefSummary(String text) {
    final sentences = _splitSentences(text);
    if (sentences.isEmpty) return text.trim();
    if (sentences.length == 1) {
      final s = sentences.first;
      return s.length <= 52 ? s : '${s.substring(0, 52)}…';
    }
    // Pick the two most informative sentences (first + one containing conclusion/action cue)
    final picked = <String>[sentences.first];
    for (final s in sentences.skip(1)) {
      if (RegExp(r'(确定|结论|需要|记得|周|明天|优先|完成|吃|提醒|建议)').hasMatch(s)) {
        picked.add(s);
        break;
      }
    }
    if (picked.length == 1) picked.add(sentences.last);
    final joined = picked.join('；');
    return joined.length <= 68 ? joined : '${joined.substring(0, 68)}…';
  }

  static List<String> _extractKeyPoints(String text) {
    final sentences = _splitSentences(text);
    return sentences.take(4).map((s) => s.length <= 44 ? s : '${s.substring(0, 44)}…').toList();
  }

  static List<ActionItem> _extractActionItems(String text) {
    final items = <ActionItem>[];
    for (final s in _splitSentences(text)) {
      if (RegExp(r'(需要|记得|别忘|要|安排|完成|准备|确认|去|买|预约|复查)').hasMatch(s)) {
        final clean = s.length <= 42 ? s : '${s.substring(0, 42)}…';
        items.add(ActionItem(text: clean));
        if (items.length >= 4) break;
      }
    }
    return items;
  }

  static List<String> _extractTags(
    String text,
    String categoryId,
    List<ExtractedFactDraft> facts,
  ) {
    final tags = <String>{};
    for (final f in facts) {
      tags.add(f.itemName);
    }
    for (final kw in ['会议', '评审', '联调', '蓝牙', '吃药', '提醒', '灵感', '机器人', '复查']) {
      if (text.contains(kw)) tags.add(kw);
    }
    if (tags.isEmpty) tags.add(categoryId);
    return tags.take(4).toList();
  }

  static double _bigramJaccard(String a, String b) {
    final sa = _charBigrams(a);
    final sb = _charBigrams(b);
    if (sa.isEmpty || sb.isEmpty) return 0.0;
    final intersection = sa.intersection(sb).length;
    final union = sa.union(sb).length;
    return union == 0 ? 0.0 : intersection / union;
  }

  static Set<String> _charBigrams(String s) {
    final clean = s.replaceAll(RegExp(r'[\s，。！？、：；,.!?\-0-9a-zA-Z]+'), '');
    final out = <String>{};
    for (var i = 0; i + 1 < clean.length; i++) {
      out.add(clean.substring(i, i + 2));
    }
    return out;
  }
}
