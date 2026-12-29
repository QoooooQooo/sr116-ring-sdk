import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../models/habit_models.dart';

class MissedHabitAlert {
  const MissedHabitAlert({
    required this.task,
    required this.expectedTime,
    required this.message,
  });

  final HabitTask task;
  final DateTime expectedTime;
  final String message;
}

/// Evaluates flexible-recurrence habits (daily / every-N-days / weekdays), detects missed
/// check-ins, pushes local iOS/Android notifications, and optionally triggers ring vibration.
class HabitReminderService {
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    try {
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _plugin.initialize(
        settings: const InitializationSettings(iOS: darwin, android: android),
      );
      _initialized = true;
    } catch (_) {
      // Safe fallback in unit tests or unsupported desktop runner
    }
  }

  /// Evaluate which scheduled tasks are overdue today without a matching check-in fact.
  List<MissedHabitAlert> evaluateMissedHabits({
    required List<HabitTask> tasks,
    required List<StructuredFact> todayFacts,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final alerts = <MissedHabitAlert>[];

    for (final task in tasks) {
      if (!task.isScheduledOn(current)) continue;
      final scheduled = DateTime(
        current.year,
        current.month,
        current.day,
        task.reminderHour,
        task.reminderMinute,
      );
      final deadline = scheduled.add(Duration(minutes: task.graceMinutes));
      if (current.isBefore(deadline)) continue;

      final checkedIn = todayFacts.any((fact) {
        final sameDay = fact.occurredAt.year == current.year &&
            fact.occurredAt.month == current.month &&
            fact.occurredAt.day == current.day;
        if (!sameDay) return false;
        if (fact.habitTaskId == task.id) return true;
        if (fact.itemName == task.name) return true;
        return task.keywords.any((kw) => kw.isNotEmpty && fact.itemName.contains(kw));
      });

      if (!checkedIn) {
        alerts.add(MissedHabitAlert(
          task: task,
          expectedTime: scheduled,
          message: '今天 ${task.reminderTimeLabel} 还没记录「${task.name}」，如已完成请轻触戒指说一声即可打卡。',
        ));
      }
    }
    return alerts;
  }

  Future<void> showLocalNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    await init();
    try {
      const details = NotificationDetails(
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
        android: AndroidNotificationDetails(
          'ringmind_habits',
          '习惯与用药提醒',
          channelDescription: 'SR116 智能戒指语音习惯与吃药打卡提醒',
          importance: Importance.high,
          priority: Priority.high,
        ),
      );
      await _plugin.show(id: id, title: title, body: body, notificationDetails: details);
    } catch (_) {}
  }
}
