import 'package:flutter_test/flutter_test.dart';
import 'package:ringmind_app/ai/voice_command_router.dart';
import 'package:ringmind_app/models/calendar_models.dart';
import 'package:ringmind_app/models/habit_models.dart';

void main() {
  group('Layer 1 Deterministic Voice Command Router', () {
    final activeTasks = [
      HabitTask(
        id: 't1',
        name: '降压药',
        categoryId: CalendarCategory.medicationHealthId,
        recurrenceType: RecurrenceType.daily,
        reminderHour: 8,
        reminderMinute: 30,
        keywords: const ['降压药'],
        createdAt: DateTime(2026, 12, 1),
      ),
    ];

    test('Parses fixed create task with every-2-days flexible recurrence', () {
      final res = VoiceCommandRouter.route('指令，创建任务：维生素D3，每两天中午12点半');
      expect(res.layer, equals(VoiceIntentLayer.commandCreateTask));
      expect(res.taskName, equals('维生素D3'));
      expect(res.recurrenceType, equals(RecurrenceType.everyNDays));
      expect(res.intervalDays, equals(2));
      expect(res.reminderHour, equals(12));
      expect(res.reminderMinute, equals(30));
    });

    test('Parses pause, resume, and delete fixed commands cleanly', () {
      final pause = VoiceCommandRouter.route('指令，暂停任务：降压药');
      expect(pause.layer, equals(VoiceIntentLayer.commandPauseTask));
      expect(pause.taskName, equals('降压药'));

      final resume = VoiceCommandRouter.route('指令，恢复任务：降压药');
      expect(resume.layer, equals(VoiceIntentLayer.commandResumeTask));
      expect(resume.taskName, equals('降压药'));

      final del = VoiceCommandRouter.route('指令，删除任务：降压药');
      expect(del.layer, equals(VoiceIntentLayer.commandDeleteTask));
      expect(del.taskName, equals('降压药'));
    });

    test('Parses explicit check-in and natural active-habit check-in', () {
      final exp = VoiceCommandRouter.route('打卡，降压药1片', activeTasks: activeTasks);
      expect(exp.layer, equals(VoiceIntentLayer.habitCheckin));
      expect(exp.taskName, equals('降压药'));
      expect(exp.doseOrDetail, equals('1片'));

      final nat = VoiceCommandRouter.route('我刚吃了一片降压药', activeTasks: activeTasks);
      expect(nat.layer, equals(VoiceIntentLayer.habitCheckin));
      expect(nat.taskName, equals('降压药'));
    });

    test('Parses remote T3 Code Server voice control command', () {
      final res = VoiceCommandRouter.route('指令，电脑：用 Codex 跑一遍协议单元测试');
      expect(res.layer, equals(VoiceIntentLayer.commandT3Remote));
      expect(res.t3Provider, equals('codex'));
      expect(res.t3Prompt, contains('Codex'));
    });

    test('Does not misclassify ordinary work meeting notes as commands', () {
      final res = VoiceCommandRouter.route(
        '今天下午产品会议确定了离线同步和白底界面排期，周四前完成真机联调测试。',
        activeTasks: activeTasks,
      );
      expect(res.layer, equals(VoiceIntentLayer.journalOrMeeting));
      expect(res.isControlCommand, isFalse);
    });
  });
}
