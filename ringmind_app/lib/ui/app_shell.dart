import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import 'tabs/calendar_tab.dart';
import 'tabs/health_tab.dart';
import 'tabs/insights_tab.dart';
import 'tabs/ring_tab.dart';
import 'tabs/settings_tab.dart';

/// Main Pure-White Apple Navigation Shell.
/// Automatically simplifies from 5 tabs to an oversized 3-tab layout when Care/Accessibility Mode is active.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final care = widget.controller.careModeEnabled;

    if (care) {
      final safeIdx = _tabIndex.clamp(0, 2);
      final pages = [
        CalendarTab(controller: widget.controller),
        InsightsTab(controller: widget.controller),
        SettingsTab(controller: widget.controller),
      ];
      return Scaffold(
        body: IndexedStack(index: safeIdx, children: pages),
        bottomNavigationBar: NavigationBar(
          selectedIndex: safeIdx,
          onDestinationSelected: (i) => setState(() => _tabIndex = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.calendar_month_outlined, size: 28),
              selectedIcon: Icon(Icons.calendar_month_rounded, size: 28),
              label: '今日日历',
            ),
            NavigationDestination(
              icon: Icon(Icons.medication_outlined, size: 28),
              selectedIcon: Icon(Icons.medication_rounded, size: 28),
              label: '吃药统计',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined, size: 28),
              selectedIcon: Icon(Icons.settings_rounded, size: 28),
              label: '语音设置',
            ),
          ],
        ),
      );
    }

    final pages = [
      CalendarTab(controller: widget.controller),
      InsightsTab(controller: widget.controller),
      RingTab(controller: widget.controller),
      HealthTab(controller: widget.controller),
      SettingsTab(controller: widget.controller),
    ];

    return Scaffold(
      body: IndexedStack(index: _tabIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month_rounded),
            label: '日历',
          ),
          NavigationDestination(
            icon: Icon(Icons.insights_outlined),
            selectedIcon: Icon(Icons.insights_rounded),
            label: '统计习惯',
          ),
          NavigationDestination(
            icon: Icon(Icons.radio_button_checked_outlined),
            selectedIcon: Icon(Icons.radio_button_checked_rounded),
            label: '戒指',
          ),
          NavigationDestination(
            icon: Icon(Icons.favorite_outline_rounded),
            selectedIcon: Icon(Icons.favorite_rounded),
            label: '健康',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune_rounded),
            label: '设置',
          ),
        ],
      ),
    );
  }
}
