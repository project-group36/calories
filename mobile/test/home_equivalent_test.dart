// 首頁「還要運動多少才消耗完」可切換運動種類（不需要手機或模擬器）。
import 'dart:convert';

import 'package:calorie_app/pages/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body) =>
    http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});

// 淨熱量為正（攝取 > 消耗）的今日彙總，帶三種運動的換算
Map<String, dynamic> surplusSummary() => {
      'date': '2026-11-30',
      'intake': 3000, 'burn': 1500, 'net': 1500,
      'bmr': 600, 'bmr_daily': 1200,
      'steps': 0, 'walking_steps': 0, 'steps_kcal': 0, 'manual_burn': 0, 'run_burn': 0,
      'equivalent_run_km': 21.4,
      'equivalent_cycle_km': 53.6,
      'equivalent_swim_min': {'light': 139.0, 'moderate': 100.0, 'vigorous': 85.0},
      'profile_complete': true,
      'entries': <dynamic>[],
    };

Future<http.Response> handle(http.Request r) async {
  if (r.url.path == '/summary/today') return _json(surplusSummary());
  if (r.url.path == '/steps/today') return _json({'date': '2026-11-30', 'steps': 0});
  return http.Response('{}', 200, headers: {'content-type': 'application/json'});
}

void main() {
  setUp(() {
    // 不跑新手教學（未登入時 key 以 guest 結尾）
    SharedPreferences.setMockInitialValues({'onboarding_done_v1_guest': true});
    // 首頁會要求體能活動權限：模擬拒絕
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async => call.method == 'requestPermissions' ? {for (final p in call.arguments as List) p: 0} : 0,
    );
  });

  // rich text（Text.rich）要找 RichText widget
  Finder richContaining(String text) =>
      find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(text));

  testWidgets('預設顯示跑步，點開可切到騎車', (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await tester.pumpAndSettle();

      expect(richContaining('約要跑步 21.4 km 才消耗完'), findsOneWidget);

      // 點開選單
      await tester.tap(find.byIcon(Icons.unfold_more));
      await tester.pumpAndSettle();
      expect(find.text('換算成哪種運動？'), findsOneWidget);
      expect(find.text('騎車'), findsOneWidget);
      expect(find.text('游泳'), findsOneWidget);

      // 選騎車 → 選單關閉，改顯示騎車
      await tester.tap(find.text('騎車'));
      await tester.pumpAndSettle();
      expect(find.text('換算成哪種運動？'), findsNothing);
      expect(richContaining('約要騎車 53.6 km 才消耗完'), findsOneWidget);
    }, () => MockClient(handle));
  });

  testWidgets('游泳要進第二層選強度', (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.unfold_more));
      await tester.pumpAndSettle();
      await tester.tap(find.text('游泳'));
      await tester.pumpAndSettle();

      // 第二層：選強度，顯示各強度的分鐘數
      expect(find.text('游泳強度'), findsOneWidget);
      expect(find.text('輕鬆'), findsOneWidget);
      expect(find.text('約 100 分鐘'), findsOneWidget); // 中等

      await tester.tap(find.text('激烈'));
      await tester.pumpAndSettle();
      expect(richContaining('約要游泳（激烈）85 分鐘 才消耗完'), findsOneWidget);
    }, () => MockClient(handle));
  });
}
