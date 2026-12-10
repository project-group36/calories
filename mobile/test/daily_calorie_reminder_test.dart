import 'package:calorie_app/daily_calorie_reminder.dart';
import 'package:calorie_app/models.dart';
import 'package:calorie_app/pages/daily_reminder_page.dart';
import 'package:calorie_app/widgets/calorie_alert_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _settings =
    DailyReminderSettings(deficit: 200, surplus: 300, minute: 20 * 60);

Summary _summary(double net, String day) => Summary.fromJson({
      'date': day,
      'net': net,
      'steps': 0,
      'profile_complete': false,
      'entries': [],
    });

void main() {
  test('不對稱區間含上下限，兩端超出才警示', () {
    expect(_settings.outOfRange(-201), isTrue);
    expect(_settings.outOfRange(-200), isFalse);
    expect(_settings.outOfRange(300), isFalse);
    expect(_settings.outOfRange(301), isTrue);
  });

  testWidgets('設定頁儲存個別上下限和提醒時間', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
          builder: (context) => Scaffold(
                  body: TextButton(
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) =>
                      DailyReminderPage(preferences: prefs, userId: '7'),
                )),
                child: const Text('編輯提醒'),
              ))),
    ));
    await tester.tap(find.text('編輯提醒'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '200');
    await tester.enterText(find.byType(TextFormField).at(1), '300');
    await tester.ensureVisible(find.text('選擇時間'));
    await tester.tap(find.text('選擇時間'));
    await tester.pumpAndSettle();
    final picked = tester
        .widget<TimePickerDialog>(find.byType(TimePickerDialog))
        .initialTime;
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('儲存提醒'));
    await tester.tap(find.text('儲存提醒'));
    await tester.pumpAndSettle();
    final saved = DailyReminderSettings.read(prefs, '7')!;
    expect((saved.deficit, saved.surplus, saved.minute),
        (200, 300, picked.hour * 60 + picked.minute));
    expect(DailyReminderSettings.read(prefs, '8'), isNull);
  });

  testWidgets('準時顯示一次，隔日同一天晚開會補顯示，跨日略過', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await _settings.save(prefs, '7');
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final started = binding.clock.now();
    var base = DateTime.utc(2026, 11, 30, 11, 59, 59); // 台北 19:59:59
    DateTime now() => base.add(binding.clock.now().difference(started));
    var calls = 0;
    final reminder = DailyCalorieReminder(
      prefs,
      now: now,
      currentUserId: () => '7',
      loadSummary: () async {
        calls++;
        final day = now()
            .add(const Duration(hours: 8))
            .toIso8601String()
            .substring(0, 10);
        return _summary(calls == 1 ? 300 : -201, day);
      },
    )..start();
    addTearDown(reminder.dispose);
    await tester.pumpWidget(
        MaterialApp(navigatorObservers: [reminder], home: const Scaffold()));
    await tester.pump();
    expect(calls, 0);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('淨熱量 +300 kcal'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(calls, 1);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    base = DateTime.utc(2026, 12, 1, 13); // 台北 21:00，當天補顯示
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('淨熱量 −201 kcal'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    base = DateTime.utc(2026, 12, 2, 17); // 台北 12/03 01:00，跳過 12/02
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.byType(CalorieAlertDialog), findsNothing);
    reminder.dispose();
  });
}
