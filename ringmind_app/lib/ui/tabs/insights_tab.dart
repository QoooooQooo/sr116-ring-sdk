import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../ai/voice_command_router.dart';
import '../../models/calendar_models.dart';
import '../../models/habit_models.dart';
import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';

/// Tab 2: Extensible Custom Categories, Flexible Habit Tasks, Voice Command Guide,
/// Historical Queries, Line Chart & 14-Day Streak Heatmap.
class InsightsTab extends StatefulWidget {
  const InsightsTab({super.key, required this.controller});

  final AppController controller;

  @override
  State<InsightsTab> createState() => _InsightsTabState();
}

class _InsightsTabState extends State<InsightsTab> {
  String _selectedCategoryId = CalendarCategory.medicationHealthId;
  String? _selectedItemName; // e.g., null (全部) | "降压药" | "维生素D3"
  int _rangeDays = 14;

  Future<void> _showCreateCategoryDialog() async {
    final nameCtrl = TextEditingController();
    final kwCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    var selectedColor = 0xFF0284C7;
    var trackHabit = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('新建自定义分类'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '分类名称（如：孩子练琴 / 喝水 / 记账）',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: kwCtrl,
                  decoration: const InputDecoration(
                    labelText: '触发关键词（逗号分隔，如：练琴,钢琴）',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: '分类说明（辅助离线模型归类）',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [0xFF0284C7, 0xFF059669, 0xFFD97706, 0xFF7C3AED, 0xFFE11D48]
                      .map(
                        (hex) => GestureDetector(
                          onTap: () => setLocal(() => selectedColor = hex),
                          child: CircleAvatar(
                            radius: 14,
                            backgroundColor: Color(hex),
                            child: selectedColor == hex
                                ? const Icon(Icons.check, size: 16, color: Colors.white)
                                : null,
                          ),
                        ),
                      )
                      .toList(),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用习惯统计'),
                  value: trackHabit,
                  onChanged: (v) => setLocal(() => trackHabit = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                final kws = kwCtrl.text
                    .split(RegExp(r'[,，、\s]+'))
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                await widget.controller.addCustomCategory(
                  name: nameCtrl.text.trim(),
                  keywords: kws,
                  colorHex: selectedColor,
                  trackAsHabit: trackHabit,
                  description: descCtrl.text.trim(),
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('创建'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateHabitDialog() async {
    final nameCtrl = TextEditingController();
    var recType = RecurrenceType.daily;
    var intervalDays = 2;
    var hour = 8;
    var minute = 30;
    var ringVib = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('新建周期打卡任务'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '任务/药名（如：鱼油 / 钙片 / 降压药）',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<RecurrenceType>(
                  initialValue: recType,
                  decoration: const InputDecoration(
                    labelText: '打卡周期',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: RecurrenceType.daily, child: Text('每天一次')),
                    DropdownMenuItem(value: RecurrenceType.everyNDays, child: Text('每 N 天一次（如每两天）')),
                    DropdownMenuItem(value: RecurrenceType.weekdays, child: Text('每周一三五')),
                  ],
                  onChanged: (v) => setLocal(() => recType = v ?? RecurrenceType.daily),
                ),
                if (recType == RecurrenceType.everyNDays) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text('间隔天数：'),
                      Expanded(
                        child: Slider(
                          value: intervalDays.toDouble(),
                          min: 2,
                          max: 7,
                          divisions: 5,
                          label: '每 $intervalDays 天',
                          onChanged: (v) => setLocal(() => intervalDays = v.round()),
                        ),
                      ),
                      Text('每$intervalDays天'),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('提醒时间'),
                  trailing: Text(
                    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  onTap: () async {
                    final picked = await showTimePicker(
                      context: ctx,
                      initialTime: TimeOfDay(hour: hour, minute: minute),
                    );
                    if (picked != null) {
                      setLocal(() {
                        hour = picked.hour;
                        minute = picked.minute;
                      });
                    }
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('超时未打卡震动戒指 (0x0004)'),
                  value: ringVib,
                  onChanged: (v) => setLocal(() => ringVib = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                await widget.controller.saveHabitTask(HabitTask(
                  id: const Uuid().v4(),
                  name: name,
                  categoryId: _selectedCategoryId,
                  recurrenceType: recType,
                  intervalDays: recType == RecurrenceType.everyNDays ? intervalDays : 1,
                  weekdays: recType == RecurrenceType.weekdays ? const [1, 3, 5] : const [1, 2, 3, 4, 5, 6, 7],
                  reminderHour: hour,
                  reminderMinute: minute,
                  keywords: [name],
                  ringVibrateOnMiss: ringVib,
                  createdAt: DateTime.now(),
                ));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final since = now.subtract(Duration(days: _rangeDays));

    final catFacts = widget.controller.structuredFacts
        .where((f) => f.categoryId == _selectedCategoryId && f.occurredAt.isAfter(since))
        .toList();

    final distinctItems = catFacts.map((f) => f.itemName).toSet().toList()..sort();
    final filteredFacts = _selectedItemName == null
        ? catFacts
        : catFacts.where((f) => f.itemName == _selectedItemName).toList();

    // Build daily count series for Line Chart & Heatmap
    final days = List.generate(
      _rangeDays,
      (i) => DateTime(now.year, now.month, now.day - (_rangeDays - 1 - i)),
    );
    final dailyCounts = <int>[];
    for (final d in days) {
      final cnt = filteredFacts
          .where((f) =>
              f.occurredAt.year == d.year &&
              f.occurredAt.month == d.month &&
              f.occurredAt.day == d.day)
          .length;
      dailyCounts.add(cnt);
    }
    final activeDaysCount = dailyCounts.where((c) => c > 0).length;
    final adherencePct = days.isEmpty ? 0 : ((activeDaysCount / days.length) * 100).round();

    final voiceOverChartDesc =
        '近 $_rangeDays 天${_selectedItemName ?? "该分类"}累计记录 ${filteredFacts.length} 次，有打卡天数 $activeDaysCount 天，覆盖率 $adherencePct%。';

    return Scaffold(
      appBar: AppBar(
        title: const Text('分类统计与习惯'),
        actions: [
          IconButton(
            tooltip: '朗读统计结论',
            icon: const Icon(Icons.volume_up_rounded),
            onPressed: () => widget.controller.ttsService.speak(voiceOverChartDesc, force: true),
          ),
          TextButton.icon(
            onPressed: _showCreateHabitDialog,
            icon: const Icon(Icons.add_alarm_rounded, size: 18),
            label: const Text('新建打卡'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          // Category filter bar + custom category creation
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                ...widget.controller.categories.map(
                  (c) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(c.name),
                      selected: _selectedCategoryId == c.id,
                      onSelected: (_) => setState(() {
                        _selectedCategoryId = c.id;
                        _selectedItemName = null;
                      }),
                    ),
                  ),
                ),
                ActionChip(
                  avatar: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('自定义分类'),
                  onPressed: _showCreateCategoryDialog,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Sub-item filter (e.g., 降压药 vs 维生素D3 vs 鱼油) + Time Range selector
          if (distinctItems.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilterChip(
                  label: const Text('全部子类'),
                  selected: _selectedItemName == null,
                  onSelected: (_) => setState(() => _selectedItemName = null),
                ),
                ...distinctItems.map(
                  (item) => FilterChip(
                    label: Text(item),
                    selected: _selectedItemName == item,
                    onSelected: (sel) => setState(() => _selectedItemName = sel ? item : null),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          // Visualization Card (Line Chart + 14-day Continuous Streak Grid + VoiceOver summary)
          Semantics(
            label: voiceOverChartDesc,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_selectedItemName ?? widget.controller.categoryById(_selectedCategoryId).name} · 趋势折线图',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '近 $_rangeDays 天共 ${filteredFacts.length} 次 · 打卡 $activeDaysCount 天 ($adherencePct%)',
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ],
                          ),
                        ),
                        SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(value: 7, label: Text('7天')),
                            ButtonSegment(value: 14, label: Text('14天')),
                            ButtonSegment(value: 30, label: Text('30天')),
                          ],
                          selected: {_rangeDays},
                          onSelectionChanged: (s) => setState(() => _rangeDays = s.first),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 170,
                      child: LineChart(
                        LineChartData(
                          minY: 0,
                          maxY: (dailyCounts.fold<int>(2, (a, b) => a > b ? a : b) + 1).toDouble(),
                          gridData: FlGridData(
                            show: true,
                            drawVerticalLine: false,
                            horizontalInterval: 1,
                            getDrawingHorizontalLine: (_) =>
                                const FlLine(color: AppTheme.borderSubtle, strokeWidth: 1),
                          ),
                          titlesData: FlTitlesData(
                            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            leftTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 28,
                                interval: 1,
                                getTitlesWidget: (v, _) => Text(
                                  '${v.toInt()}次',
                                  style: const TextStyle(fontSize: 10, color: AppTheme.inkSecondary),
                                ),
                              ),
                            ),
                            bottomTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                interval: (_rangeDays / 4).ceilToDouble(),
                                getTitlesWidget: (v, _) {
                                  final i = v.toInt();
                                  if (i < 0 || i >= days.length) return const SizedBox.shrink();
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      DateFormat('M/d').format(days[i]),
                                      style: const TextStyle(fontSize: 10, color: AppTheme.inkSecondary),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          borderData: FlBorderData(show: false),
                          lineBarsData: [
                            LineChartBarData(
                              isCurved: true,
                              barWidth: 3,
                              color: AppTheme.emeraldHealth,
                              belowBarData: BarAreaData(
                                show: true,
                                color: AppTheme.emeraldHealth.withValues(alpha: 0.14),
                              ),
                              dotData: const FlDotData(show: true),
                              spots: List.generate(
                                dailyCounts.length,
                                (i) => FlSpot(i.toDouble(), dailyCounts[i].toDouble()),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text('连续打卡热力带（绿=已打卡 · 灰=未记录）',
                        style: Theme.of(context).textTheme.labelMedium),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: List.generate(days.length, (i) {
                        final count = dailyCounts[i];
                        return Tooltip(
                          message: '${DateFormat('M月d日').format(days[i])}：$count 次',
                          child: Container(
                            width: 28,
                            height: 28,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: count > 0
                                  ? AppTheme.emeraldHealth
                                  : AppTheme.surfaceCanvas,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: count > 0
                                    ? AppTheme.emeraldHealth
                                    : AppTheme.borderSubtle,
                              ),
                            ),
                            child: Text(
                              '${days[i].day}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: count > 0 ? Colors.white : AppTheme.inkSecondary,
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Habit Tasks & Missed-Dose Reminder Manager
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('周期打卡与提醒任务', style: Theme.of(context).textTheme.titleMedium),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: widget.controller.checkAndNotifyMissedHabits,
                        icon: const Icon(Icons.vibration_rounded, size: 16),
                        label: const Text('测试漏记提醒'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (widget.controller.habitTasks.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('暂无打卡任务，可点击右上角新建，或直接对戒指说「指令，创建任务：降压药，每天早上8点」。'),
                    )
                  else
                    ...widget.controller.habitTasks.map((task) {
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: task.isPaused
                              ? Colors.grey.shade200
                              : AppTheme.emeraldHealth.withValues(alpha: 0.14),
                          child: Icon(
                            task.isPaused ? Icons.pause_rounded : Icons.medication_rounded,
                            color: task.isPaused ? Colors.grey : AppTheme.emeraldHealth,
                          ),
                        ),
                        title: Text(
                          task.name,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            decoration: task.isPaused ? TextDecoration.lineThrough : null,
                          ),
                        ),
                        subtitle: Text(
                          '${task.recurrenceLabel} · ${task.isPaused ? "已暂停" : "提醒开启"}${task.ringVibrateOnMiss ? " · 戒指震动" : ""}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: task.isPaused ? '恢复' : '暂停',
                              icon: Icon(task.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                              onPressed: () => widget.controller.saveHabitTask(
                                task.copyWith(isPaused: !task.isPaused),
                              ),
                            ),
                            IconButton(
                              tooltip: '删除',
                              icon: const Icon(Icons.delete_outline_rounded, size: 20),
                              onPressed: () => widget.controller.deleteHabitTask(task.id),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Fixed-Format Voice Command Cheat Sheet (Layer 1 Router Reference)
          Card(
            child: ExpansionTile(
              title: const Text('固定语音指令格式指南（分层路由层）', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('严格区分日常记事与系统指令，支持语音增删改暂停打卡与 T3 Code 遥控'),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: VoiceCommandRouter.commandGuideExamples.map((ex) {
                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceCanvas,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(ex['title']!, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      const SizedBox(height: 4),
                      Text(
                        '“${ex['pattern']!}”',
                        style: const TextStyle(color: AppTheme.primaryIndigo, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(ex['alt']!, style: const TextStyle(fontSize: 12, color: AppTheme.inkSecondary)),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),

          // Recent Structured History List
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('历史明细记录 (${filteredFacts.length})', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (filteredFacts.isEmpty)
                    const Text('该筛选条件下暂无记录。', style: TextStyle(color: AppTheme.inkSecondary))
                  else
                    ...filteredFacts.take(15).map(
                          (f) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.check_circle_rounded, color: AppTheme.emeraldHealth, size: 20),
                            title: Text('${f.itemName}${f.doseOrDetail.isNotEmpty ? " · ${f.doseOrDetail}" : ""}'),
                            subtitle: Text(f.rawText, maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: Text(
                              DateFormat('M/d HH:mm').format(f.occurredAt),
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                        ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
