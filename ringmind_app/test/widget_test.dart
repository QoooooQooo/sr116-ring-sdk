import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:ringmind_app/data/app_database.dart';
import 'package:ringmind_app/main.dart';
import 'package:ringmind_app/services/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late AppController controller;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('ringmind_widget_test_');
    db = AppDatabase();
    await db.openCustomPath(p.join(tempDir.path, 'widget.db'));
    controller = AppController(database: db);
    await controller.initialize();
  });

  tearDownAll(() async {
    await db.close();
    controller.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('RingMind pure-white light UI renders all 5 tabs & Care Mode cleanly', (tester) async {
    // Use iPhone 17 Pro logical screen viewport (402 x 874)
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(RingMindApp(controller: controller));
    await tester.pumpAndSettle();

    // Tab 1: Pure white Calendar with month/week navigation, grouped view & seeded entries
    expect(find.text('纯离线'), findsOneWidget);
    expect(find.text('切周视图'), findsOneWidget);
    await tester.tap(find.text('切周视图'));
    await tester.pumpAndSettle();
    expect(find.text('切月视图'), findsOneWidget);
    expect(find.text('分组'), findsOneWidget);
    expect(find.text('精简'), findsOneWidget);
    expect(find.text('卡片'), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(find.text('离线同步与日历方案评审'), findsWidgets);

    // Switch to Tab 2: Insights & Habits
    await tester.tap(find.text('统计习惯'));
    await tester.pumpAndSettle();
    expect(find.text('分类统计与习惯'), findsOneWidget);

    // Switch to Tab 3: Ring Control + T3 Code Remote
    await tester.tap(find.text('戒指'));
    await tester.pumpAndSettle();
    expect(find.text('我的戒指'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('T3 Code 电脑端语音遥控'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('T3 Code 电脑端语音遥控'), findsOneWidget);

    // Switch to Tab 4: Health Bento Grid
    await tester.tap(find.text('健康'));
    await tester.pumpAndSettle();
    expect(find.text('健康与端侧中心'), findsOneWidget);

    // Switch to Tab 5: Settings & Care Mode
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('关怀与无障碍模式'), findsOneWidget);

    // Toggle Care Mode inside runAsync (SharedPreferences write) -> simplifies to 3 big tabs
    await tester.runAsync(() => controller.setCareMode(true));
    await tester.pumpAndSettle();
    expect(find.text('今日日历'), findsOneWidget);
    expect(find.text('吃药统计'), findsOneWidget);
    expect(find.text('语音设置'), findsOneWidget);
  });
}
