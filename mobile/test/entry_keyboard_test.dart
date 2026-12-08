// 手動輸入頁：打品名時收起自製數字鍵盤（只留系統鍵盤），打完切回來（不需要手機）。
import 'dart:convert';

import 'package:calorie_app/api.dart';
import 'package:calorie_app/pages/entry_page.dart';
import 'package:calorie_app/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object b) =>
    http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Future<http.Response> handle(http.Request r) async {
  if (r.url.path == '/summary/today') {
    return _json({
      'date': '2026-12-09', 'intake': 0, 'burn': 0, 'net': 0, 'bmr': 0, 'bmr_daily': 0,
      'steps': 0, 'walking_steps': 0, 'steps_kcal': 0, 'manual_burn': 0, 'run_burn': 0,
      'equivalent_run_km': 0, 'profile_complete': true, 'entries': <dynamic>[],
    });
  }
  return _json({});
}

void main() {
  testWidgets('打品名時收起自製鍵盤，點數字區切回來', (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: EntryPage(initialTab: 0)));
      await tester.pumpAndSettle();

      // 預設：顯示自製數字鍵盤，沒有「完成品名」按鈕
      expect(find.byType(NumberPad), findsOneWidget);
      expect(find.text('完成品名，輸入數字'), findsNothing);

      // 點品名欄 → 取得焦點，收起自製鍵盤、改顯示切回按鈕
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(find.byType(NumberPad), findsNothing);
      expect(find.text('完成品名，輸入數字'), findsOneWidget);

      // 按切回按鈕 → 自製數字鍵盤回來
      await tester.tap(find.text('完成品名，輸入數字'));
      await tester.pumpAndSettle();
      expect(find.byType(NumberPad), findsOneWidget);
      expect(find.text('完成品名，輸入數字'), findsNothing);
    }, () => MockClient(handle));
  });

  testWidgets('數字只由自製鍵盤輸入，不會跳出系統數字鍵盤', (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: EntryPage(initialTab: 0)));
      await tester.pumpAndSettle();
      // 自製鍵盤輸入數字
      await tester.tap(find.text('5'));
      await tester.pumpAndSettle();
      expect(find.textContaining('+5'), findsOneWidget); // 輸入列顯示 +5
    }, () => MockClient(handle));
  });
}
