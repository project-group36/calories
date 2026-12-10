import 'package:calorie_app/widgets/calorie_alert_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (netKcal, title, amount) in [
    (500.4, '今日熱量收支為盈餘', '+500'),
    (-500.6, '今日熱量收支為赤字', '−501'),
  ]) {
    testWidgets('$title顯示淨熱量並可關閉', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => CalorieAlertDialog(netKcal: netKcal),
                ),
                child: const Text('顯示提醒'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('顯示提醒'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text('淨熱量 $amount kcal'), findsOneWidget);

      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.byType(CalorieAlertDialog), findsNothing);
    });
  }
}
