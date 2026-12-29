import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';

import '../../models/calendar_models.dart';
import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';
import '../pages/entry_detail_page.dart';

enum _DailyViewMode {
  grouped, // 按分类折叠聚合（当天记录再多也清爽不堆叠）
  compact, // 极简紧凑单行列表
  cards,   // 展开摘要卡片
}

class CalendarTab extends StatefulWidget {
  const CalendarTab({super.key, required this.controller});

  final AppController controller;

  @override
  State<CalendarTab> createState() => _CalendarTabState();
}

class _CalendarTabState extends State<CalendarTab> {
  DateTime _focusedDay = DateTime.now();
  DateTime _selectedDay = DateTime.now();
  CalendarFormat _calendarFormat = CalendarFormat.month;
  String? _selectedCategoryId;
  String _searchQuery = '';
  _DailyViewMode _viewMode = _DailyViewMode.grouped;

  List<CalendarEntry> _entriesForDay(DateTime day) {
    return widget.controller.entries.where((e) {
      final sameDay = e.startTime.year == day.year &&
          e.startTime.month == day.month &&
          e.startTime.day == day.day;
      if (!sameDay) return false;
      if (_selectedCategoryId != null && e.categoryId != _selectedCategoryId) {
        return false;
      }
      return true;
    }).toList();
  }

  /// Cross-date global offline search when user types a search query.
  List<CalendarEntry> _globalSearchResults() {
    final q = _searchQuery.toLowerCase();
    return widget.controller.entries.where((e) {
      if (_selectedCategoryId != null && e.categoryId != _selectedCategoryId) {
        return false;
      }
      return e.title.toLowerCase().contains(q) ||
          e.briefSummary.toLowerCase().contains(q) ||
          e.fullTranscript.toLowerCase().contains(q);
    }).toList();
  }

  void _shiftMonth(int deltaMonths) {
    final next = DateTime(_focusedDay.year, _focusedDay.month + deltaMonths, 1);
    final clamped = next.isBefore(DateTime(2024, 1, 1))
        ? DateTime(2024, 1, 1)
        : (next.isAfter(DateTime(2030, 12, 31)) ? DateTime(2030, 12, 1) : next);
    setState(() {
      _focusedDay = clamped;
      _selectedDay = clamped;
    });
  }

  void _jumpToToday() {
    final now = DateTime.now();
    setState(() {
      _focusedDay = now;
      _selectedDay = now;
    });
  }

  /// Apple-Calendar style fast Year & Month picker sheet with per-month record counts!
  Future<void> _showYearMonthPicker() async {
    var pickingYear = _focusedDay.year;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: '上一年',
                        onPressed: pickingYear > 2024
                            ? () => setLocal(() => pickingYear--)
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Expanded(
                        child: Text(
                          '$pickingYear 年',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: '下一年',
                        onPressed: pickingYear < 2030
                            ? () => setLocal(() => pickingYear++)
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: 12,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 1.55,
                    ),
                    itemBuilder: (ctx, idx) {
                      final m = idx + 1;
                      final isSelected =
                          pickingYear == _focusedDay.year && m == _focusedDay.month;
                      final count = widget.controller.entries
                          .where((e) => e.startTime.year == pickingYear && e.startTime.month == m)
                          .length;
                      return InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          final target = DateTime(pickingYear, m, 1);
                          setState(() {
                            _focusedDay = target;
                            _selectedDay = target;
                          });
                          Navigator.pop(ctx);
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTheme.primaryIndigo
                                : AppTheme.surfaceCanvas,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSelected
                                  ? AppTheme.primaryIndigo
                                  : AppTheme.borderSubtle,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '$m月',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: isSelected ? Colors.white : AppTheme.inkPrimary,
                                ),
                              ),
                              if (count > 0)
                                Text(
                                  '$count条',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: isSelected
                                        ? Colors.white.withValues(alpha: 0.9)
                                        : AppTheme.primaryIndigo,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showVoiceInputOrDemoSheet() async {
    final textCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '模拟戒指语音同步 / 测试语音指令路由',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              '可一键模拟同步 3 段离线录音（含连续会议合并 + 独立吃药打卡），或输入任意语音转写句测试固定口令：',
              style: TextStyle(fontSize: 13, color: AppTheme.inkSecondary),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.sync_rounded),
              label: const Text('一键模拟 SR116 同步 3 段离线录音'),
              onPressed: () async {
                Navigator.pop(ctx);
                await widget.controller.runDemoOfflineSyncBatch();
                _jumpToToday();
              },
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ActionChip(
                  label: const Text('指令：每两天吃维生素D3'),
                  onPressed: () => textCtrl.text = '指令，创建任务：维生素D3，每两天中午12点半',
                ),
                ActionChip(
                  label: const Text('打卡：降压药一片'),
                  onPressed: () => textCtrl.text = '打卡，降压药1片',
                ),
                ActionChip(
                  label: const Text('指令：T3 跑测试'),
                  onPressed: () => textCtrl.text = '指令，电脑：用 Codex 跑一遍协议单元测试',
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: textCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                hintText: '输入测试语音文本，如：刚才吃了一片降压药',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.send_rounded),
              label: const Text('送入离线分层流水线处理'),
              onPressed: () async {
                final text = textCtrl.text.trim();
                if (text.isEmpty) return;
                Navigator.pop(ctx);
                final out = await widget.controller.submitVoiceUtterance(text);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(out.statusMessage)),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _openEntryDetail(CalendarEntry entry) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => EntryDetailPage(
          controller: widget.controller,
          entryId: entry.id,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ring = widget.controller.bleService.deviceState;
    final care = widget.controller.careModeEnabled;
    final isSearching = _searchQuery.isNotEmpty;
    final visibleEntries = isSearching ? _globalSearchResults() : _entriesForDay(_selectedDay);

    // Group entries by category for the clutter-free Grouped Digest Mode
    final groupedByCategory = <String, List<CalendarEntry>>{};
    for (final e in visibleEntries) {
      groupedByCategory.putIfAbsent(e.categoryId, () => []).add(e);
    }

    return Scaffold(
      appBar: AppBar(
        title: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: _showYearMonthPicker,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(DateFormat('yyyy年M月').format(_focusedDay)),
                const SizedBox(width: 2),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
              ],
            ),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: ring.connected
                    ? AppTheme.emeraldHealth.withValues(alpha: 0.12)
                    : AppTheme.surfaceCanvas,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: ring.connected
                      ? AppTheme.emeraldHealth.withValues(alpha: 0.35)
                      : AppTheme.borderSubtle,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.circle,
                    size: 8,
                    color: ring.connected ? AppTheme.emeraldHealth : Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    ring.connected ? 'SR116 · ${ring.batteryPercent ?? "--"}%' : '未连接',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: AppTheme.surfaceCanvas,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 12, color: AppTheme.inkSecondary),
                  SizedBox(width: 3),
                  Text('纯离线', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showVoiceInputOrDemoSheet,
        backgroundColor: AppTheme.primaryIndigo,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.mic_rounded),
        label: Text(care ? '语音记事 / 演示' : '模拟同步 / 指令'),
      ),
      body: CustomScrollView(
        slivers: [
          if (widget.controller.missedAlerts.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Card(
                  color: const Color(0xFFFFF7ED),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: AppTheme.flagOrange.withValues(alpha: 0.35)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.notifications_active_rounded, color: AppTheme.flagOrange),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            widget.controller.missedAlerts.first.message,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            final task = widget.controller.missedAlerts.first.task;
                            widget.controller.submitVoiceUtterance('打卡，${task.name}');
                          },
                          child: const Text('一键打卡'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          if (widget.controller.lastBannerMessage != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryIndigo.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.auto_awesome_rounded, size: 16, color: AppTheme.primaryIndigo),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.controller.lastBannerMessage!,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Apple-style Flexible Calendar Card (Prev/Next Month, Year-Month Jump, Today, Month/Week Fold!)
          if (!isSearching)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                    child: Column(
                      children: [
                        // Calendar Quick Navigation Bar
                        Row(
                          children: [
                            IconButton(
                              tooltip: '上个月',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _shiftMonth(-1),
                              icon: const Icon(Icons.chevron_left_rounded),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: _showYearMonthPicker,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                child: Text(
                                  DateFormat('yyyy年M月').format(_focusedDay),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '下个月',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _shiftMonth(1),
                              icon: const Icon(Icons.chevron_right_rounded),
                            ),
                            const Spacer(),
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: _jumpToToday,
                              child: const Text('今天'),
                            ),
                            const SizedBox(width: 4),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                minimumSize: const Size(0, 30),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () {
                                setState(() {
                                  _calendarFormat = _calendarFormat == CalendarFormat.month
                                      ? CalendarFormat.week
                                      : CalendarFormat.month;
                                });
                              },
                              child: Text(
                                _calendarFormat == CalendarFormat.month ? '切周视图' : '切月视图',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        TableCalendar<CalendarEntry>(
                          firstDay: DateTime.utc(2024, 1, 1),
                          lastDay: DateTime.utc(2030, 12, 31),
                          focusedDay: _focusedDay,
                          calendarFormat: care ? CalendarFormat.week : _calendarFormat,
                          availableGestures: AvailableGestures.horizontalSwipe,
                          selectedDayPredicate: (d) => isSameDay(_selectedDay, d),
                          eventLoader: _entriesForDay,
                          headerVisible: false,
                          daysOfWeekHeight: 22,
                          rowHeight: 42,
                          onDaySelected: (selected, focused) {
                            setState(() {
                              _selectedDay = selected;
                              _focusedDay = focused;
                            });
                          },
                          onFormatChanged: (f) => setState(() => _calendarFormat = f),
                          onPageChanged: (focused) {
                            setState(() {
                              _focusedDay = focused;
                            });
                          },
                          calendarStyle: CalendarStyle(
                            todayDecoration: BoxDecoration(
                              color: AppTheme.primaryIndigo.withValues(alpha: 0.16),
                              shape: BoxShape.circle,
                            ),
                            todayTextStyle: const TextStyle(
                              color: AppTheme.primaryIndigo,
                              fontWeight: FontWeight.w700,
                            ),
                            selectedDecoration: const BoxDecoration(
                              color: AppTheme.primaryIndigo,
                              shape: BoxShape.circle,
                            ),
                            markersMaxCount: 3,
                          ),
                          calendarBuilders: CalendarBuilders(
                            markerBuilder: (context, date, events) {
                              if (events.isEmpty) return null;
                              final colors = events
                                  .map((e) => Color(widget.controller.categoryById(e.categoryId).colorHex))
                                  .toSet()
                                  .take(3)
                                  .toList();
                              return Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: colors
                                    .map(
                                      (c) => Container(
                                        width: 5.5,
                                        height: 5.5,
                                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                                        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                                      ),
                                    )
                                    .toList(),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Category filter chips + global search + Daily Digest View Mode Bar
          SliverToBoxAdapter(
            child: Column(
              children: [
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: const Text('全部'),
                          selected: _selectedCategoryId == null,
                          onSelected: (_) => setState(() => _selectedCategoryId = null),
                        ),
                      ),
                      ...widget.controller.categories.map(
                        (c) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(c.name),
                            selected: _selectedCategoryId == c.id,
                            onSelected: (sel) => setState(
                              () => _selectedCategoryId = sel ? c.id : null,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          decoration: InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            prefixIcon: const Icon(Icons.search_rounded, size: 20),
                            hintText: '全局离线搜索任意日期的标题或语音原文...',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(color: AppTheme.borderSubtle),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(color: AppTheme.borderSubtle),
                            ),
                          ),
                          onChanged: (v) => setState(() => _searchQuery = v.trim()),
                        ),
                      ),
                      if (care) ...[
                        const SizedBox(width: 8),
                        IconButton.filledTonal(
                          tooltip: '朗读今日记录',
                          icon: const Icon(Icons.volume_up_rounded),
                          onPressed: () {
                            final summary = visibleEntries.isEmpty
                                ? '这一天还没有语音记录。'
                                : visibleEntries
                                    .map((e) => '${e.title}，${e.briefSummary}')
                                    .join('。下一条：');
                            widget.controller.ttsService.speak(summary, force: true);
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                // Daily Digest Header + Anti-Clutter View Mode Switcher (Grouped / Compact / Cards)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          isSearching
                              ? '全局搜索结果 · 共 ${visibleEntries.length} 条'
                              : '${DateFormat('M月d日').format(_selectedDay)} · 共 ${visibleEntries.length} 条',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.inkPrimary,
                          ),
                        ),
                      ),
                      SegmentedButton<_DailyViewMode>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                        segments: const [
                          ButtonSegment(value: _DailyViewMode.grouped, label: Text('分组')),
                          ButtonSegment(value: _DailyViewMode.compact, label: Text('精简')),
                          ButtonSegment(value: _DailyViewMode.cards, label: Text('卡片')),
                        ],
                        selected: {_viewMode},
                        onSelectionChanged: (s) => setState(() => _viewMode = s.first),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Empty State
          if (visibleEntries.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.calendar_today_outlined, size: 38, color: AppTheme.inkSecondary),
                      const SizedBox(height: 10),
                      Text(
                        isSearching
                            ? '没有找到包含“$_searchQuery”的语音记录'
                            : '${DateFormat('yyyy年M月d日').format(_selectedDay)} 暂无语音记录',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '可点击顶部年月切换历史月份、左右滑动翻页，或点右下角模拟同步录音。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppTheme.inkSecondary),
                      ),
                    ],
                  ),
                ),
              ),
            )
          // Mode 1: Grouped Collapsible Category Digest (scales cleanly even with 30+ items/day!)
          else if (_viewMode == _DailyViewMode.grouped)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
              sliver: SliverList.separated(
                itemCount: groupedByCategory.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, idx) {
                  final catId = groupedByCategory.keys.elementAt(idx);
                  final items = groupedByCategory[catId]!;
                  final cat = widget.controller.categoryById(catId);
                  final catColor = Color(cat.colorHex);
                  return Card(
                    child: Theme(
                      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        initiallyExpanded: idx < 2 || items.length <= 3,
                        leading: CircleAvatar(
                          radius: 14,
                          backgroundColor: catColor.withValues(alpha: 0.14),
                          child: Icon(Icons.folder_outlined, size: 16, color: catColor),
                        ),
                        title: Text(
                          '${cat.name} (${items.length} 条)',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: care ? 18 : 15,
                            color: AppTheme.inkPrimary,
                          ),
                        ),
                        subtitle: Text(
                          items.first.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                        children: items
                            .map((e) => _CompactEntryRow(
                                  entry: e,
                                  category: cat,
                                  showDate: isSearching,
                                  onTap: () => _openEntryDetail(e),
                                ))
                            .toList(),
                      ),
                    ),
                  );
                },
              ),
            )
          // Mode 2: Ultra-Compact Single-Line List
          else if (_viewMode == _DailyViewMode.compact)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
              sliver: SliverToBoxAdapter(
                child: Card(
                  child: Column(
                    children: visibleEntries
                        .map((e) => _CompactEntryRow(
                              entry: e,
                              category: widget.controller.categoryById(e.categoryId),
                              showDate: isSearching,
                              onTap: () => _openEntryDetail(e),
                            ))
                        .toList(),
                  ),
                ),
              ),
            )
          // Mode 3: Expanded Summary Cards
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
              sliver: SliverList.separated(
                itemCount: visibleEntries.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, idx) => _CalendarSummaryCard(
                  entry: visibleEntries[idx],
                  category: widget.controller.categoryById(visibleEntries[idx].categoryId),
                  careMode: care,
                  onTap: () => _openEntryDetail(visibleEntries[idx]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CompactEntryRow extends StatelessWidget {
  const _CompactEntryRow({
    required this.entry,
    required this.category,
    required this.showDate,
    required this.onTap,
  });

  final CalendarEntry entry;
  final CalendarCategory category;
  final bool showDate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final timeStr = showDate
        ? DateFormat('M/d HH:mm').format(entry.startTime)
        : DateFormat('HH:mm').format(entry.startTime);
    final color = Color(category.colorHex);

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      onTap: onTap,
      leading: SizedBox(
        width: showDate ? 68 : 44,
        child: Text(
          timeStr,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppTheme.inkSecondary,
          ),
        ),
      ),
      title: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            margin: const EdgeInsets.only(right: 6),
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          Expanded(
            child: Text(
              entry.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
          ),
        ],
      ),
      subtitle: Text(
        entry.briefSummary,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: AppTheme.inkSecondary),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entry.isMerged)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(
                '×${entry.segments.length}',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.primaryIndigo),
              ),
            ),
          if (entry.isFlagged)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.flag_rounded, size: 15, color: AppTheme.flagOrange),
            ),
          const Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.inkSecondary),
        ],
      ),
    );
  }
}

class _CalendarSummaryCard extends StatelessWidget {
  const _CalendarSummaryCard({
    required this.entry,
    required this.category,
    required this.careMode,
    required this.onTap,
  });

  final CalendarEntry entry;
  final CalendarCategory category;
  final bool careMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color(category.colorHex);
    final startStr = DateFormat('HH:mm').format(entry.startTime);
    final endStr = DateFormat('HH:mm').format(entry.endTime);
    final timeRange = entry.isMerged ? '$startStr – $endStr' : startStr;

    return Semantics(
      label: '${category.name}，$timeRange，${entry.title}。${entry.briefSummary}。双击查看完整详情',
      button: true,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(careMode ? 18 : 15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            timeRange,
                            style: TextStyle(
                              fontSize: careMode ? 15 : 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.inkSecondary,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              category.name,
                              style: TextStyle(
                                fontSize: careMode ? 14 : 11.5,
                                fontWeight: FontWeight.w700,
                                color: color,
                              ),
                            ),
                          ),
                          if (entry.isMerged)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceCanvas,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: AppTheme.borderSubtle),
                              ),
                              child: Text(
                                '合并 ${entry.segments.length} 段',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.inkSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (entry.isFlagged)
                      const Icon(Icons.flag_rounded, size: 18, color: AppTheme.flagOrange),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  entry.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  entry.briefSummary,
                  maxLines: careMode ? 3 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (entry.linkedHrBpm != null || entry.linkedSpo2 != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '心率 ${entry.linkedHrBpm ?? "--"} bpm · 血氧 ${entry.linkedSpo2 ?? "--"}%',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.emeraldHealth,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
