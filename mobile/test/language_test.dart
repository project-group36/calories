import 'package:calorie_app/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('switch language on sign in and remember the choice', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(const CalorieApp(loggedIn: false));
    await tester.pumpAndSettle();
    expect(find.text('帳號'), findsOneWidget);
    expect(find.text('CalBalance'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('CalBalance'), findsOneWidget);
    expect(prefs.getString('language'), 'en');

    await tester.tap(find.text('繁體中文'));
    await tester.pumpAndSettle();
    expect(find.text('帳號'), findsOneWidget);
    expect(find.text('CalBalance'), findsOneWidget);
    expect(prefs.getString('language'), 'zh');
  });
}
