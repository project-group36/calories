// 飲食建議頁：按分析 → 顯示建議；沒資料時顯示提示（不需要手機）。
import 'dart:convert';

import 'package:calorie_app/pages/advice_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object b) =>
    http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json; charset=utf-8'});

MockClient withAdvice() => MockClient((r) async {
      if (r.url.path == '/advice/diet') {
        return _json({
          'has_data': true,
          'stats': {
            'days': 7, 'logged_days': 5, 'avg_intake': 2100, 'avg_burn': 1800, 'avg_net': 300,
            'top_foods': ['雞腿便當', '珍珠奶茶', '滷肉飯'], 'food_entries': 18,
          },
          'advice': {
            'overview': '這週整體偏向盈餘',
            'suggestions': ['把含糖飲料換成無糖', '晚餐多加一份蔬菜'],
            'cautions': ['宵夜的雞排熱量偏高'],
          },
        });
      }
      return _json({});
    });

MockClient noData() => MockClient((r) async => _json({'has_data': false, 'message': '最近 7 天還沒有飲食紀錄，先記錄幾餐再回來看看吧。'}));

void main() {
  testWidgets('按開始分析 → 顯示摘要與建議', (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: AdvicePage()));
      await tester.pumpAndSettle();
      // 還沒分析：只有按鈕
      expect(find.text('開始分析'), findsOneWidget);
      expect(find.text('建議'), findsNothing);

      await tester.tap(find.text('開始分析'));
      await tester.pumpAndSettle();

      expect(find.text('這週整體偏向盈餘'), findsOneWidget);
      expect(find.text('把含糖飲料換成無糖'), findsOneWidget);
      expect(find.text('晚餐多加一份蔬菜'), findsOneWidget);
      expect(find.text('宵夜的雞排熱量偏高'), findsOneWidget); // 要注意
      expect(find.textContaining('常吃：雞腿便當'), findsOneWidget); // 摘要
      expect(find.text('重新分析'), findsOneWidget);
    }, withAdvice);
  });

  testWidgets('沒有飲食紀錄時顯示提示', (tester) async {
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: AdvicePage()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('開始分析'));
      await tester.pumpAndSettle();
      expect(find.textContaining('還沒有飲食紀錄'), findsOneWidget);
    }, noData);
  });
}
