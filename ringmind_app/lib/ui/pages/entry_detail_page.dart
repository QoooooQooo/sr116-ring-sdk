import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/calendar_models.dart';
import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';

class EntryDetailPage extends StatefulWidget {
  const EntryDetailPage({
    super.key,
    required this.controller,
    required this.entryId,
  });

  final AppController controller;
  final String entryId;

  @override
  State<EntryDetailPage> createState() => _EntryDetailPageState();
}

class _EntryDetailPageState extends State<EntryDetailPage> {
  final AudioPlayer _player = AudioPlayer();
  String? _playingSegId;

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  CalendarEntry? get _entry {
    for (final e in widget.controller.entries) {
      if (e.id == widget.entryId) return e;
    }
    return null;
  }

  Future<void> _playSegment(RecordingSegment seg) async {
    final path = seg.audioWavPath ?? seg.audioOggPath;
    if (path == null || !await File(path).exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            seg.audioDeleted
                ? '该段原始音频已按到期策略清理（文字内容完整保留）'
                : '演示记录未附带真实音频文件，真机同步后可在此回放',
          ),
        ),
      );
      return;
    }
    try {
      if (_playingSegId == seg.id && _player.playing) {
        await _player.stop();
        setState(() => _playingSegId = null);
        return;
      }
      setState(() => _playingSegId = seg.id);
      await _player.setFilePath(path);
      await _player.play();
      if (mounted) setState(() => _playingSegId = null);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('播放失败：$e')));
        setState(() => _playingSegId = null);
      }
    }
  }

  Future<void> _exportSegmentAudio(RecordingSegment seg, CalendarEntry entry) async {
    final path = seg.audioWavPath ?? seg.audioOggPath;
    if (path != null && await File(path).exists()) {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(path)],
          text: '${entry.title}\n${seg.transcript}',
        ),
      );
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        text: '【${entry.title}】\n精简概述：${entry.briefSummary}\n\n完整转写：\n${entry.fullTranscript}',
      ),
    );
  }

  Future<void> _showEditTranscriptDialog(CalendarEntry entry) async {
    final ctrl = TextEditingController(text: entry.fullTranscript);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修订完整转写正文'),
        content: TextField(
          controller: ctrl,
          maxLines: 8,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (saved != null && saved.isNotEmpty) {
      await widget.controller.updateEntry(entry.copyWith(fullTranscript: saved));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final entry = _entry;
        if (entry == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('记录详情')),
            body: const Center(child: Text('该记录已删除')),
          );
        }
        final cat = widget.controller.categoryById(entry.categoryId);
        final catColor = Color(cat.colorHex);
        final timeFmt = DateFormat('M月d日 HH:mm');
        final endFmt = DateFormat('HH:mm');

        return Scaffold(
          appBar: AppBar(
            title: const Text('记录详情'),
            actions: [
              // TTS Read-aloud button (Accessibility & Care Mode friendly)
              IconButton(
                tooltip: '语音朗读详情',
                icon: const Icon(Icons.volume_up_rounded),
                onPressed: () => widget.controller.ttsService.speak(
                  '${entry.title}。精简概述：${entry.briefSummary}。完整内容：${entry.fullTranscript}',
                  force: true,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  avatar: Icon(
                    entry.isFlagged ? Icons.flag_rounded : Icons.outlined_flag_rounded,
                    size: 18,
                    color: entry.isFlagged ? AppTheme.flagOrange : AppTheme.inkSecondary,
                  ),
                  label: Text(
                    entry.isFlagged ? '已标 Flag · 永久保留' : '标记 Flag',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: entry.isFlagged ? AppTheme.flagOrange : AppTheme.inkSecondary,
                    ),
                  ),
                  backgroundColor: entry.isFlagged
                      ? AppTheme.flagOrange.withValues(alpha: 0.12)
                      : Colors.white,
                  side: BorderSide(
                    color: entry.isFlagged
                        ? AppTheme.flagOrange.withValues(alpha: 0.4)
                        : AppTheme.borderSubtle,
                  ),
                  onPressed: () => widget.controller.toggleEntryFlag(entry),
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
            children: [
              // Header Summary Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _pickCategory(entry),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: catColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    cat.name,
                                    style: TextStyle(
                                      color: catColor,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(Icons.edit_outlined, size: 13, color: catColor),
                                ],
                              ),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${timeFmt.format(entry.startTime)} – ${endFmt.format(entry.endTime)}',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(entry.title, style: Theme.of(context).textTheme.headlineSmall),
                      if (entry.mergeReason != null && entry.mergeReason!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          '⚡ 自动合并说明：${entry.mergeReason}',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.primaryIndigo.withValues(alpha: 0.9),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Text('精简概述', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Text(entry.briefSummary, style: Theme.of(context).textTheme.bodyLarge),
                      if (entry.linkedHrBpm != null || entry.linkedSpo2 != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: AppTheme.emeraldHealth.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.favorite, size: 16, color: AppTheme.roseHeart),
                              const SizedBox(width: 6),
                              Text(
                                '同期体征：心率 ${entry.linkedHrBpm ?? "--"} bpm · 血氧 ${entry.linkedSpo2 ?? "--"}%',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.inkPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (entry.actionItems.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('待办提取', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 6),
                        ...List.generate(entry.actionItems.length, (i) {
                          final item = entry.actionItems[i];
                          return CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: item.done,
                            title: Text(
                              item.text,
                              style: TextStyle(
                                decoration: item.done ? TextDecoration.lineThrough : null,
                                color: item.done ? AppTheme.inkSecondary : AppTheme.inkPrimary,
                              ),
                            ),
                            onChanged: (v) {
                              final next = [...entry.actionItems];
                              next[i] = item.copyWith(done: v ?? false);
                              widget.controller.updateEntry(entry.copyWith(actionItems: next));
                            },
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Merged Audio Segments Card (Lossless reversible!)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '原始录音分段 (${entry.segments.length} 段)',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Spacer(),
                          Text(
                            entry.isFlagged
                                ? '已锁定永久留存'
                                : (widget.controller.audioRetentionDays == 0
                                    ? '永久策略'
                                    : '${widget.controller.audioRetentionDays}天自动清理音频'),
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ...entry.segments.map((seg) {
                        final playing = _playingSegId == seg.id;
                        final durText =
                            '${(seg.durationSec ~/ 60).toString().padLeft(2, '0')}:${(seg.durationSec % 60).round().toString().padLeft(2, '0')}';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceCanvas,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppTheme.borderSubtle),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  IconButton.filledTonal(
                                    onPressed: () => _playSegment(seg),
                                    icon: Icon(
                                      playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${DateFormat('HH:mm:ss').format(seg.startTime)} · $durText · Opus 40B',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          seg.audioDeleted
                                              ? '原始音频已按到期策略清理（文字已保留）'
                                              : '来源: ${seg.sourceType} · ${(seg.audioSizeBytes / 1024).toStringAsFixed(1)} KB',
                                          style: Theme.of(context).textTheme.labelMedium,
                                        ),
                                      ],
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => _exportSegmentAudio(seg, entry),
                                    child: const Text('导出'),
                                  ),
                                  if (entry.segments.length > 1)
                                    TextButton(
                                      onPressed: () => widget.controller.splitSegment(entry, seg),
                                      child: const Text('拆分'),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(seg.transcript, style: Theme.of(context).textTheme.bodyMedium),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Full Transcript Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('完整转写原文', style: Theme.of(context).textTheme.titleMedium),
                          const Spacer(),
                          IconButton(
                            tooltip: '复制全文',
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: entry.fullTranscript));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('已复制完整转写原文')),
                              );
                            },
                          ),
                          IconButton(
                            tooltip: '编辑正文',
                            icon: const Icon(Icons.edit_rounded, size: 18),
                            onPressed: () => _showEditTranscriptDialog(entry),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        entry.fullTranscript,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const Icon(Icons.lock_outline_rounded, size: 14, color: AppTheme.inkSecondary),
                          const SizedBox(width: 6),
                          Text(
                            '100% 本地离线处理 · ${widget.controller.asrService.isModelReady ? "SenseVoice" : "内置引擎"} + ${widget.controller.consolidator.activeGgufModelPath != null ? "Qwen GGUF" : "规则引擎"}',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: AppTheme.roseHeart),
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('删除本条日历记录'),
                onPressed: () async {
                  await widget.controller.deleteEntry(entry.id);
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickCategory(CalendarEntry entry) async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('修改所属分类', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            ...widget.controller.categories.map(
              (c) => ListTile(
                leading: CircleAvatar(backgroundColor: Color(c.colorHex), radius: 8),
                title: Text(c.name),
                subtitle: c.description.isNotEmpty ? Text(c.description) : null,
                trailing: c.id == entry.categoryId ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(ctx, c.id),
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen != null && chosen != entry.categoryId) {
      await widget.controller.updateEntry(entry.copyWith(categoryId: chosen));
    }
  }
}
