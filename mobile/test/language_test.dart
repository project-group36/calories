import 'package:calorie_app/api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:calorie_app/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('health retries a temporary outage once', (tester) async {
    var calls = 0;
    await http.runWithClient(() async {
      final ready = Api.instance.warmUp();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await ready;
      expect(calls, 2);
    }, () => MockClient((r) async => ++calls == 1
        ? http.Response('', 503)
        : http.Response('{"ok":true}', 200)));
  });

  testWidgets('stop waiting after 90 seconds without retrying late responses', (tester) async {
    var calls = 0;
    await http.runWithClient(() async {
      final done = expectLater(Api.instance.warmUp(), throwsA(isA<ApiError>()));
      await tester.pump();
      await tester.pump(const Duration(seconds: 90));
      await done;
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 1);
    }, () => MockClient((r) async {
      calls++;
      await Future<void>.delayed(const Duration(seconds: 95));
      return http.Response('', 503);
    }));
  });

  test('rate-limited login is never replayed', () async {
    var calls = 0;
    await http.runWithClient(() async {
      await expectLater(Api.instance.login('test', 'test'),
          throwsA(isA<ApiError>().having((e) => e.status, 'status', 429)));
    }, () => MockClient((r) async {
      calls++;
      return http.Response('<html>', 429);
    }));
    expect(calls, 1);
  });

  testWidgets('switch language on sign in and remember the choice', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    await http.runWithClient(() async {
      await tester.pumpWidget(const CalorieApp(loggedIn: false));
      await tester.pumpAndSettle();
      expect(find.textContaining('Cloudflare'), findsOneWidget);
      expect(calls, 1);
      await tester.tap(find.text('重試'));
      await tester.pumpAndSettle();
    }, () => MockClient((r) async => ++calls == 1
        ? http.Response('<html>', 429, headers: {'cf-mitigated': 'challenge'})
        : http.Response('{"ok":true}', 200)));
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
