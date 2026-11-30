// 登入／註冊頁密碼欄位的「眼睛」顯示切換（不需要手機或模擬器）。
import 'package:calorie_app/pages/auth_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 密碼是頁面最後一個輸入框（註冊：名字/帳號/密碼；登入：帳號/密碼）
  bool pwObscured(WidgetTester tester) =>
      tester.widget<EditableText>(find.byType(EditableText).last).obscureText;

  testWidgets('註冊頁：密碼預設遮住，點眼睛顯示明碼、再點恢復', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AuthPage()));
    await tester.pumpAndSettle();

    // 預設遮住，圖示是「顯示」
    expect(pwObscured(tester), isTrue);
    expect(find.byIcon(Icons.visibility), findsOneWidget);
    expect(find.byIcon(Icons.visibility_off), findsNothing);

    // 點眼睛 → 顯示明碼，圖示變「隱藏」
    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    expect(pwObscured(tester), isFalse);
    expect(find.byIcon(Icons.visibility_off), findsOneWidget);

    // 再點 → 恢復遮住
    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pumpAndSettle();
    expect(pwObscured(tester), isTrue);
  });

  testWidgets('登入頁也有眼睛可切換', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AuthPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登入')); // 切到登入
    await tester.pumpAndSettle();

    expect(pwObscured(tester), isTrue);
    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    expect(pwObscured(tester), isFalse);
  });

  testWidgets('帳號欄位沒有眼睛（只有密碼有）', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AuthPage()));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.visibility), findsOneWidget); // 全頁只有一個眼睛
  });
}
