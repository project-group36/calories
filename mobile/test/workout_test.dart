// 騎車、游泳新功能的畫面測試（不需要手機或模擬器）。
// 熱量公式由 backend/tests/test_cycle_swim.py 驗證；這裡只驗畫面行為與送出的請求。
import 'dart:convert';

import 'package:calorie_app/models.dart';
import 'package:calorie_app/pages/run_result_page.dart';
import 'package:calorie_app/pages/sport_page.dart';
import 'package:calorie_app/pages/swim_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeActivityBackend {
  final requests = <http.Request>[];
  Map<String, dynamic>? lastFinishBody;

  http.Response _json(Object body) => http.Response(jsonEncode(body), 200,
      headers: {'content-type': 'application/json; charset=utf-8'});

  Map<String, dynamic> activity({
    required String type,
    String? intensity,
    String status = 'active',
    double durationS = 0,
    double distanceKm = 0,
    double kcal = 0,
  }) =>
      {
        'id': 1,
        'type': type,
        'intensity': intensity,
        'status': status,
        'started_at': '2026-11-30T02:00:00',
        'ended_at': status == 'finished' ? '2026-11-30T02:20:00' : null,
        'duration_s': durationS,
        'distance_km': distanceKm,
        'elevation_gain_m': 0,
        'kcal': kcal,
        'route': <dynamic>[],
      };

  Future<http.Response> handle(http.Request r) async {
    requests.add(r);
    final path = r.url.path;
    final body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
    if (path == '/users/me') {
      return _json({
        'username': 'swimmer',
        'display_name': '泳者',
        'gender': 'male',
        'birthday': '2004-01-01',
        'height_cm': 175,
        'weight_kg': 60,
        'bmi': 19.6,
        'bmi_category': '正常範圍',
        'bmr': 1600,
        'profile_complete': true,
        'avatar_version': null,
      });
    }
    if (path == '/activities' && r.method == 'POST') {
      return http.Response(jsonEncode(activity(type: body['type'], intensity: body['intensity'])), 201,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }
    if (path == '/activities/1/finish') {
      lastFinishBody = body;
      // 回傳一筆結算後的游泳（距離換算，數字不是測試重點）
      final dist = (body['distance_m'] as num?)?.toDouble() ?? 0;
      return _json(activity(
          type: 'swim', intensity: 'vigorous', status: 'finished',
          durationS: (body['duration_s'] as num).toDouble(), distanceKm: dist / 1000, kcal: 150));
    }
    return http.Response('{}', 404);
  }
}

void main() {
  late FakeActivityBackend backend;

  setUp(() {
    backend = FakeActivityBackend();
  });

  Future<void> run(WidgetTester tester, Future<void> Function() body) =>
      http.runWithClient(body, () => MockClient(backend.handle));

  testWidgets('選擇運動頁有跑步、騎車、游泳三種', (tester) async {
    await run(tester, () async {
      await tester.pumpWidget(const MaterialApp(home: SportPage()));
      await tester.pumpAndSettle();
      expect(find.text('跑步'), findsOneWidget);
      expect(find.text('騎車'), findsOneWidget);
      expect(find.text('游泳'), findsOneWidget);
      expect(find.byIcon(Icons.directions_bike), findsOneWidget);
      expect(find.byIcon(Icons.pool), findsOneWidget);
    });
  });

  testWidgets('游泳：選強度 → 開始 → 完成填距離 → 送出碼表時間與距離', (tester) async {
    await run(tester, () async {
      Activity? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<Activity>(
                      MaterialPageRoute(builder: (_) => const SwimPage()));
                },
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();

      // 選「激烈」
      await tester.tap(find.text('激烈'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('開始游泳'));
      await tester.pump(); // 送出 start
      await tester.pump(const Duration(seconds: 1));

      // 已開始：顯示強度與即時熱量提示
      expect(find.text('激烈'), findsOneWidget);
      expect(find.textContaining('完成後依距離修正'), findsOneWidget);

      // 開始時帶了強度
      final start = backend.requests.firstWhere((r) => r.url.path == '/activities' && r.method == 'POST');
      expect(jsonDecode(start.body)['intensity'], 'vigorous');

      // 按完成 → 跳出距離輸入
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('這次游了多遠？'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '600');
      await tester.pump(); // 讓對話框的「完成」依輸入重新啟用
      await tester.tap(find.widgetWithText(FilledButton, '完成'));
      await tester.pumpAndSettle();

      // 送出的 finish 帶了碼表時間與距離
      expect(backend.lastFinishBody!['distance_m'], 600);
      expect(backend.lastFinishBody!.containsKey('duration_s'), isTrue);
      // 頁面關閉並交回結算後的 Activity
      expect(result, isNotNull);
      expect(result!.type, 'swim');
    });
  });

  testWidgets('游泳距離必填：沒填不能完成，取消可繼續游', (tester) async {
    await run(tester, () async {
      await tester.pumpWidget(const MaterialApp(home: SwimPage()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('開始游泳'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      // 還沒輸入距離 → 對話框的「完成」停用
      final finishBtn = tester.widget<FilledButton>(find.widgetWithText(FilledButton, '完成'));
      expect(finishBtn.onPressed, isNull);

      // 取消 → 回到計時畫面，沒有送出 finish
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('這次游了多遠？'), findsNothing);
      expect(backend.lastFinishBody, isNull);
      expect(find.text('時間'), findsOneWidget); // 仍在計時畫面
    });
  });

  testWidgets('游泳結果頁：顯示游泳、強度、不顯示地圖', (tester) async {
    final swim = Activity.fromJson(backend.activity(
        type: 'swim', intensity: 'moderate', status: 'finished', durationS: 900, distanceKm: 0.6, kcal: 125));
    await run(tester, () async {
      await tester.pumpWidget(MaterialApp(home: RunResultPage(activity: swim)));
      await tester.pumpAndSettle();
      expect(find.textContaining('游泳'), findsWidgets);
      expect(find.text('中等'), findsOneWidget); // 強度
      expect(find.text('600'), findsOneWidget); // 公尺
      expect(find.textContaining('沒有 GPS 地圖'), findsOneWidget);
    });
  });

  testWidgets('騎車結果頁：顯示騎車與累計爬升', (tester) async {
    final cycle = Activity.fromJson(backend.activity(
        type: 'cycle', status: 'finished', durationS: 1200, distanceKm: 6.0, kcal: 160));
    await run(tester, () async {
      await tester.pumpWidget(MaterialApp(home: RunResultPage(activity: cycle)));
      await tester.pumpAndSettle();
      expect(find.textContaining('騎車'), findsWidgets);
      expect(find.text('累計爬升'), findsOneWidget);
      expect(find.text('6.00'), findsOneWidget); // 公里
    });
  });
}
