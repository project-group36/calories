import 'package:calorie_app/main.dart';
import 'package:calorie_app/pages/settings_page.dart';
import 'package:calorie_app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('外觀預設淺色，可切換並在重開 App 後保留', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    Future<void> startApp() async {
      await tester
          .pumpWidget(CalorieApp(loggedIn: false, preferences: preferences));
      navigatorKey.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const SettingsPage()),
      );
      await tester.pumpAndSettle();
    }

    final toggle = find.widgetWithText(SwitchListTile, '深色模式');
    ThemeData theme() => Theme.of(tester.element(toggle));

    await startApp();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(theme().scaffoldBackgroundColor, AppPalette.light.ground);

    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(theme().scaffoldBackgroundColor, AppPalette.dark.ground);

    await tester.pumpWidget(const SizedBox.shrink());
    await preferences.reload();
    await startApp();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(theme().scaffoldBackgroundColor, AppPalette.dark.ground);

    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(theme().scaffoldBackgroundColor, AppPalette.light.ground);
  });
}
