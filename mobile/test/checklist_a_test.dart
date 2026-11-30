// 電腦 A 測試清單中「畫面上的行為」的自動化測試（不需要模擬器或手機）。
//
// 後端規則（帳號密碼規則、BMI、歷史彙總）由 backend/tests/test_checklist_a.py 驗證；
// 這裡用假的後端（MockClient）回應，只驗證 App 畫面：導覽、輸入過濾、按鈕狀態、錯誤訊息、顏色。
//
// 執行：cd mobile && flutter test test/checklist_a_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:calorie_app/api.dart';
import 'package:calorie_app/main.dart';
import 'package:calorie_app/pages/account_page.dart';
import 'package:calorie_app/pages/formulas_page.dart';
import 'package:calorie_app/pages/history_page.dart';
import 'package:calorie_app/theme.dart';
import 'package:calorie_app/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 1×1 的 PNG，當作頭像
final pngBytes = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

// ---------------------------------------------------------------------------
// 假的後端：規則和錯誤訊息照 backend/app/schemas.py、routers/auth.py
// ---------------------------------------------------------------------------
class FakeUser {
  FakeUser(this.id, this.username, this.displayName, this.password);
  final int id;
  String username, displayName, password;
  DateTime signup = DateTime(2020, 1, 1); // 建立帳號那天；預設很早，歷史每天都有資料
  String? gender, birthday;
  double? height, weight;
  Uint8List? avatar;
  int? avatarVersion;
  bool get complete => gender != null && birthday != null && height != null && weight != null;
}

class FakeBackend {
  final users = <FakeUser>[];
  final requests = <http.BaseRequest>[];
  int _avatarSeq = 1000;

  FakeUser addUser(String username, String password, {String name = '測試員', bool complete = false}) {
    final u = FakeUser(users.length + 1, username, name, password);
    if (complete) {
      u
        ..gender = 'female'
        ..birthday = '2005-03-18'
        ..height = 160
        ..weight = 52;
    }
    users.add(u);
    return u;
  }

  List<Uri> calls(String path) => [for (final r in requests) if (r.url.path == path) r.url];

  static String? usernameProblem(String v) {
    if (!RegExp(r'^[a-z0-9._]{1,30}$').hasMatch(v)) return '帳號需為 1–30 字元，只能使用英文、數字、. 和 _';
    if (v.startsWith('.') || v.endsWith('.')) return '帳號不能以 . 開頭或結尾';
    if (v.contains('..')) return '帳號不能有連續的 .';
    return null;
  }

  static bool passwordOk(String p) => RegExp(r'^(?=.*[A-Za-z])(?=.*\d)\S{8,64}$').hasMatch(p);

  http.Response json(Object? body, [int status = 200]) => http.Response.bytes(
      body == null ? <int>[] : utf8.encode(jsonEncode(body)), status,
      headers: {'content-type': 'application/json; charset=utf-8'});

  http.Response error(int status, String msg) =>
      json({'detail': status == 422 ? [{'msg': 'Value error, $msg'}] : msg}, status);

  /// 和真的後端一樣發 JWT 格式的 token：App 會從中間那段的 sub 讀出帳號 ID（新手教學依帳號記錄）
  String token(FakeUser u) =>
      'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': '${u.id}'}))).replaceAll('=', '')}.sig';

  int? _idOf(String token) {
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))));
      return int.parse(payload['sub'] as String);
    } catch (_) {
      return null;
    }
  }

  FakeUser? _auth(http.Request r) {
    final h = r.headers['Authorization'] ?? '';
    final id = _idOf(h.replaceFirst('Bearer ', ''));
    return users.where((u) => u.id == id).firstOrNull;
  }

  Map<String, dynamic> profile(FakeUser u) {
    final bmi = u.complete ? double.parse((u.weight! / ((u.height! / 100) * (u.height! / 100))).toStringAsFixed(1)) : null;
    return {
      'username': u.username,
      'display_name': u.displayName,
      'gender': u.gender,
      'birthday': u.birthday,
      'height_cm': u.height,
      'weight_kg': u.weight,
      'age': u.complete ? 21 : null,
      'bmi': bmi,
      'bmi_category': bmi == null ? null : '正常範圍',
      'bmr': u.complete ? bmrDaily(u) : null,
      'profile_complete': u.complete,
      'avatar_version': u.avatarVersion,
    };
  }

  double bmrDaily(FakeUser u) => (10 * u.weight! + 6.25 * u.height! - 5 * 21 - 161).roundToDouble();

  Map<String, dynamic> summary(FakeUser u, DateTime day, {required bool today}) {
    final bmr = u.complete ? (today ? (bmrDaily(u) / 2).roundToDouble() : bmrDaily(u)) : 0.0;
    const food = 700.0, run = 300.0, stepsKcal = 120.0;
    final t = DateTime(day.year, day.month, day.day, 12).toIso8601String();
    return {
      'date': ymd(day),
      'intake': food,
      'burn': bmr + stepsKcal + run,
      'net': food - bmr - stepsKcal - run,
      'bmr': bmr,
      'bmr_daily': u.complete ? bmrDaily(u) : 0,
      'steps': 9000,
      'walking_steps': 6000,
      'steps_kcal': stepsKcal,
      'manual_burn': 0,
      'run_burn': run,
      'equivalent_run_km': 0,
      'profile_complete': u.complete,
      'entries': [
        {'kind': 'food', 'id': 1, 'name': '雞腿便當', 'kcal': food, 'time': t, 'editable': true, 'deletable': true, 'extra': {}},
        {'kind': 'run', 'id': 2, 'name': '跑步 3.00 km', 'kcal': -run, 'time': t, 'editable': false, 'deletable': true, 'extra': {}},
      ],
    };
  }

  /// 每天的數字：日期是偶數日 → 攝取 > 消耗（綠），奇數日 → 消耗 > 攝取（紅）
  /// 建立帳號以前的日子沒有數字（before_signup），和未來的日子一樣
  Map<String, dynamic> historyDay(DateTime d, DateTime today, DateTime signup) {
    final future = d.isAfter(today);
    final beforeSignup = d.isBefore(signup);
    final empty = future || beforeSignup;
    final intake = d.day.isEven ? 2400.0 : 1500.0;
    const burn = 2000.0;
    return {
      'date': ymd(d),
      'intake': empty ? null : intake,
      'burn': empty ? null : burn,
      'net': empty ? null : intake - burn,
      'future': future,
      'before_signup': beforeSignup,
    };
  }

  Map<String, dynamic> history(FakeUser u, String unit, DateTime anchor) {
    final today = dateOnly(DateTime.now());
    late DateTime start, end;
    switch (unit) {
      case 'day':
        start = end = anchor;
      case 'week':
        start = anchor.subtract(Duration(days: anchor.weekday % 7));
        end = start.add(const Duration(days: 6));
      default:
        start = DateTime(anchor.year, anchor.month, 1);
        end = DateTime(anchor.year, anchor.month + 1, 0);
    }
    final days = [
      for (var d = start; !d.isAfter(end); d = DateTime(d.year, d.month, d.day + 1)) historyDay(d, today, u.signup)
    ];
    final hasDetail = unit == 'day' && !anchor.isAfter(today) && !anchor.isBefore(u.signup);
    final detail = hasDetail ? summary(u, anchor, today: anchor == today) : null;
    if (detail != null) {
      // 日檢視上方的數字和明細來自同一天（和真的後端一樣）
      days.first..['intake'] = detail['intake']..['burn'] = detail['burn']..['net'] = detail['net'];
    }
    final past = days.where((d) => d['net'] != null).toList();
    final total = past.fold<double>(0, (s, d) => s + (d['net'] as double));
    return {
      'unit': unit,
      'start': ymd(start),
      'end': ymd(end),
      'signup_date': ymd(u.signup),
      'days': days,
      'total_net': total,
      'avg_net': past.isEmpty ? 0 : (total / past.length).roundToDouble(),
      'day_detail': detail,
    };
  }

  Future<http.Response> handle(http.Request r) async {
    // 地圖底圖（運動結果頁）：測試沒有網路，給一張 1×1 的圖
    if (r.url.host == 'wmts.nlsc.gov.tw') return http.Response.bytes(pngBytes, 200, headers: {'content-type': 'image/png'});
    requests.add(r);
    final path = r.url.path;
    final body = !(r.headers['Content-Type'] ?? '').contains('json') || r.body.isEmpty ? null : jsonDecode(r.body);
    if (r.method == 'POST' && path == '/auth/register') {
      final name = (body['display_name'] as String).trim();
      final username = (body['username'] as String).trim().toLowerCase();
      if (name.isEmpty) return error(422, '請輸入名字');
      final p = usernameProblem(username);
      if (p != null) return error(422, p);
      if (!passwordOk(body['password'])) return error(422, '密碼需為 8–64 碼、不含空白，且同時包含英文和數字');
      if (users.any((u) => u.username == username)) return error(409, '這個帳號已經有人使用');
      final u = addUser(username, body['password'], name: name);
      return json({'token': token(u), 'profile_complete': false}, 201);
    }
    if (r.method == 'POST' && path == '/auth/login') {
      final username = (body['username'] as String).trim().toLowerCase();
      final u = users.where((u) => u.username == username && u.password == body['password']).firstOrNull;
      if (u == null) return error(401, '帳號或密碼錯誤');
      return json({'token': token(u), 'profile_complete': u.complete});
    }
    if (path == '/formulas') {
      return json(jsonDecode(File('test/fixtures/formulas.json').readAsStringSync()));
    }
    final u = _auth(r);
    if (u == null) return error(401, '請重新登入');
    switch ((r.method, path)) {
      case ('GET', '/users/me'):
        return json(profile(u));
      case ('PUT', '/users/me'):
        final h = body['height_cm'] as num?, w = body['weight_kg'] as num?;
        if (h != null && !(h > 80 && h < 250)) return error(422, '身高需介於 80–250 公分');
        if (w != null && !(w > 20 && w < 300)) return error(422, '體重需介於 20–300 公斤');
        u
          ..gender = body['gender'] ?? u.gender
          ..birthday = body['birthday'] ?? u.birthday
          ..height = h?.toDouble() ?? u.height
          ..weight = w?.toDouble() ?? u.weight;
        return json(profile(u));
      case ('PUT', '/users/me/username'):
        final name = (body['username'] as String).trim().toLowerCase();
        final p = usernameProblem(name);
        if (p != null) return error(422, p);
        if (name != u.username && users.any((x) => x.username == name)) return error(409, '這個帳號已經有人使用');
        u.username = name;
        return json(profile(u));
      case ('PUT', '/users/me/password'):
        if (body['current_password'] != u.password) return error(400, '目前的密碼不正確');
        if (!passwordOk(body['new_password'])) return error(422, '密碼需為 8–64 碼、不含空白，且同時包含英文和數字');
        u.password = body['new_password'];
        return json(null, 204);
      case ('PUT', '/users/me/avatar'):
        u
          ..avatar = pngBytes
          ..avatarVersion = _avatarSeq++;
        return json(profile(u));
      case ('GET', '/users/me/avatar'):
        return u.avatar == null ? error(404, '還沒有設定頭像') : http.Response.bytes(u.avatar!, 200, headers: {'content-type': 'image/png'});
      case ('DELETE', '/users/me/avatar'):
        u
          ..avatar = null
          ..avatarVersion = null;
        return json(profile(u));
      case ('GET', '/summary/today'):
        return json(summary(u, dateOnly(DateTime.now()), today: true));
      case ('GET', '/history'):
        final q = r.url.queryParameters;
        return json(history(u, q['unit'] ?? 'week', DateTime.parse(q['on']!)));
    }
    return error(404, 'not found: ${r.method} $path');
  }
}

class FakePicker extends ImagePickerPlatform {
  int calls = 0;
  ImageSource? lastSource;
  @override
  Future<XFile?> getImageFromSource({required ImageSource source, ImagePickerOptions options = const ImagePickerOptions()}) async {
    calls++;
    lastSource = source;
    return XFile.fromData(pngBytes, mimeType: 'image/png', name: 'a.png');
  }
}

/// 記錄 CustomPainter 畫了什麼（週長條圖用）
class RecordingCanvas implements Canvas {
  final rrects = <(RRect, Color)>[];
  final circles = <(Offset, Color)>[];
  @override
  void drawRRect(RRect rrect, Paint paint) => rrects.add((rrect, paint.color));
  @override
  void drawCircle(Offset c, double radius, Paint paint) => circles.add((c, paint.color));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

// ---------------------------------------------------------------------------
late FakeBackend backend;
late FakePicker picker;

Future<void> runApp(WidgetTester tester, Future<void> Function() body) async {
  tester.view.physicalSize = const Size(1080, 2340); // 一般 Android 手機（411×891 dp）
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await http.runWithClient(body, () => MockClient(backend.handle));
}

Future<void> launch(WidgetTester tester) async {
  final loggedIn = await Api.instance.loadToken();
  await tester.pumpWidget(CalorieApp(key: UniqueKey(), loggedIn: loggedIn));
  await tester.pumpAndSettle();
}

Future<void> push(WidgetTester tester, Widget page) async {
  navigatorKey.currentState!.push(MaterialPageRoute(builder: (_) => page));
  await tester.pumpAndSettle();
}

Future<void> tapText(WidgetTester tester, String text) async {
  final f = find.text(text).last;
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> typeInto(WidgetTester tester, String label, String text) async {
  final f = find.widgetWithText(TextField, label);
  await tester.ensureVisible(f);
  await tester.enterText(f, text);
  await tester.pump();
}

/// AuthPage 的欄位沒有 labelText，用順序找：註冊 = [名字, 帳號, 密碼]、登入 = [帳號, 密碼]
Future<void> fillAuth(WidgetTester tester, List<String> values) async {
  final fields = find.byType(TextField);
  expect(fields, findsNWidgets(values.length));
  for (var i = 0; i < values.length; i++) {
    await tester.enterText(fields.at(i), values[i]);
  }
  await tester.pump();
}

Finder segment(String label) => find.descendant(of: find.byType(Segmented), matching: find.text(label));

void clearSnacks(WidgetTester tester) =>
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).last)).clearSnackBars();

String? snackText(WidgetTester tester) {
  final s = find.byType(SnackBar);
  if (s.evaluate().isEmpty) return null;
  return ((tester.widget<SnackBar>(s.last).content) as Text).data;
}

FilledButton filled(WidgetTester tester, String label) =>
    tester.widget<FilledButton>(find.ancestor(of: find.text(label), matching: find.byType(FilledButton)).last);

void main() {
  setUp(() async {
    backend = FakeBackend();
    picker = FakePicker();
    ImagePickerPlatform.instance = picker;
    FlutterSecureStorage.setMockInitialValues({});
    // 這些測試不測新手教學，當作已經看過，免得教學蓋住首頁按鈕
    // 教學是每個帳號各自記錄（key 後面接帳號 ID），測試最多建立幾個帳號，全部標成看過
    SharedPreferences.setMockInitialValues({for (var id = 1; id <= 10; id++) 'onboarding_done_v1_$id': true});
    await Api.instance.logout();
    // 首頁會要求「體能活動」權限：模擬使用者拒絕，避免需要真的計步器
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async => call.method == 'requestPermissions' ? {for (final p in call.arguments as List) p: 0} : 0,
    );
  });

  group('註冊與登入', () {
    testWidgets('A1+A5 大寫帳號註冊 → 先填個人資料（無返回鍵、不能跳過）→ 首頁 → 設定頁顯示小寫帳號', (tester) async {
      await runApp(tester, () async {
        await launch(tester);
        expect(find.text('建立帳號，\n開始記錄每天的收支'), findsOneWidget); // 第一次開啟是註冊頁
        await fillAuth(tester, ['測試員', 'Test.User1', 'abc12345']);
        await tapText(tester, '註冊');

        expect(find.text('先填個人資料，才能計算你每天的基礎代謝。'), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);
        expect(find.byIcon(Icons.arrow_back), findsNothing);
        // 按 Android 返回鍵：只剩這一頁，不會回到註冊頁或跳到首頁
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('先填個人資料，才能計算你每天的基礎代謝。'), findsOneWidget);

        // 沒填完按「完成」→ 提示，留在原頁
        await tapText(tester, '完成');
        expect(snackText(tester), '請填完性別、生日、身高、體重，才能計算基礎代謝');
        expect(backend.calls('/users/me').where((u) => true).length, 1); // 只有 GET，沒有送出 PUT

        // 填完
        await tester.tap(find.byType(DropdownButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('女').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('選擇').last); // 生日
        await tester.pumpAndSettle();
        await tester.tap(find.text('確定'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(0), '160');
        await tester.enterText(find.byType(TextField).at(1), '52');
        await tapText(tester, '完成');

        expect(find.text('今日熱量收支'), findsOneWidget);
        expect(find.text('個人資料未填完，基礎代謝和步數熱量暫時是 0。'), findsNothing);
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        expect(find.text('@test.user1'), findsOneWidget);
        expect(find.text('測試員'), findsOneWidget);
      });
    });

    testWidgets('A2+A3+A4 註冊失敗時顯示後端的中文原因，且停在註冊頁', (tester) async {
      backend.addUser('test.user1', 'abc12345');
      await runApp(tester, () async {
        await launch(tester);
        final cases = {
          ['小明', '.abc', 'abc12345']: '帳號不能以 . 開頭或結尾',
          ['小明', 'a..b', 'abc12345']: '帳號不能有連續的 .',
          ['小明', 'a-b', 'abc12345']: '帳號需為 1–30 字元，只能使用英文、數字、. 和 _',
          ['小明', 'okname', 'abc1234']: '密碼需為 8–64 碼、不含空白，且同時包含英文和數字',
          ['小明', 'TEST.USER1', 'abc12345']: '這個帳號已經有人使用',
          ['', 'okname', 'abc12345']: '請輸入名字',
        };
        for (final c in cases.entries) {
          clearSnacks(tester);
          await fillAuth(tester, c.key);
          await tapText(tester, '註冊');
          expect(snackText(tester), c.value, reason: '${c.key}');
          expect(find.text('建立帳號，\n開始記錄每天的收支'), findsOneWidget);
        }
        expect(await Api.instance.loadToken(), isFalse); // 沒有任何一次被當成登入
      });
    });

    testWidgets('A6+A7 錯誤密碼提示；大寫帳號可登入；重開 App 仍登入；登出回登入頁', (tester) async {
      backend.addUser('test.user1', 'abc12345', complete: true);
      await runApp(tester, () async {
        await launch(tester);
        await tapText(tester, '登入');
        expect(find.text('歡迎回來'), findsOneWidget);

        await fillAuth(tester, ['test.user1', 'wrong1234']);
        await tester.tap(find.widgetWithText(FilledButton, '登入'));
        await tester.pumpAndSettle();
        expect(snackText(tester), '帳號或密碼錯誤');
        expect(find.text('歡迎回來'), findsOneWidget);

        await fillAuth(tester, ['TEST.USER1', 'abc12345']);
        await tester.tap(find.widgetWithText(FilledButton, '登入'));
        await tester.pumpAndSettle();
        expect(find.text('今日熱量收支'), findsOneWidget); // 個人資料已完整 → 直接到首頁

        // 「關掉 App 再開」：重新建立整個 App，用存起來的登入狀態
        await launch(tester);
        expect(find.text('今日熱量收支'), findsOneWidget);
        expect(find.text('歡迎回來'), findsNothing);

        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        await tapText(tester, '登出');
        expect(find.text('建立帳號，\n開始記錄每天的收支'), findsOneWidget);
        expect(await Api.instance.loadToken(), isFalse);

        await launch(tester); // 登出後重開 → 還是登入頁
        expect(find.byType(FilledButton), findsOneWidget);
        expect(find.text('今日熱量收支'), findsNothing);
      });
    });
  });

  group('個人資料', () {
    testWidgets('A8+A9+A10 儲存後顯示 BMI、分類、基礎代謝；不合理身高顯示原因；改體重後首頁基礎代謝更新', (tester) async {
      final u = backend.addUser('test.user1', 'abc12345', complete: true);
      await runApp(tester, () async {
        await Api.instance.login('test.user1', 'abc12345');
        await launch(tester);
        final bmrBefore = (backend.bmrDaily(u) / 2).round();
        expect(find.text('−$bmrBefore'), findsOneWidget); // 首頁「累計基礎代謝」

        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        await tapText(tester, '個人資料');
        expect(find.text('20.3'), findsOneWidget);
        expect(find.text('正常範圍'), findsOneWidget);
        expect(find.text('${backend.bmrDaily(u).round()}'), findsOneWidget);
        expect(find.byType(BackButton), findsOneWidget); // 不是第一次填，可以返回

        await tester.enterText(find.byType(TextField).at(0), '20');
        await tapText(tester, '完成');
        expect(snackText(tester), '身高需介於 80–250 公分');
        expect(u.height, 160);

        await tester.enterText(find.byType(TextField).at(0), '160');
        await tester.enterText(find.byType(TextField).at(1), '62');
        clearSnacks(tester);
        await tapText(tester, '完成');
        expect(snackText(tester), '已儲存');
        expect(find.text('${backend.bmrDaily(u).round()}'), findsOneWidget);
        expect(find.text('24.2'), findsOneWidget);

        // 返回兩層到首頁 → 首頁重新抓資料，基礎代謝變大
        navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        final bmrAfter = (backend.bmrDaily(u) / 2).round();
        expect(bmrAfter, bmrBefore + 50);
        expect(find.text('−$bmrAfter'), findsOneWidget);
      });
    });

    testWidgets('A9 生日選擇器不能選未來的日期', (tester) async {
      backend.addUser('test.user1', 'abc12345', complete: true);
      await runApp(tester, () async {
        await Api.instance.login('test.user1', 'abc12345');
        await launch(tester);
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        await tapText(tester, '個人資料');
        await tester.tap(find.text('2005/3/18'));
        await tester.pumpAndSettle();
        final picker = tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
        expect(dateOnly(picker.lastDate).isAfter(dateOnly(DateTime.now())), isFalse);
      });
    });
  });

  group('帳號設定', () {
    testWidgets('A11 換頭像（相簿／拍照）→ 帳號設定頁與設定頁都顯示；移除後變回名字最後一個字；重新登入還在', (tester) async {
      backend.addUser('test.user1', 'abc12345', name: '王小明', complete: true);
      await runApp(tester, () async {
        await Api.instance.login('test.user1', 'abc12345');
        await launch(tester);
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        expect(find.text('明'), findsOneWidget); // 沒頭像 → 名字最後一個字
        await tester.tap(find.text('帳號設定'));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.photo_camera));
        await tester.pumpAndSettle();
        expect(find.text('從相簿選擇'), findsOneWidget);
        expect(find.text('拍照'), findsOneWidget);
        expect(find.text('移除頭像'), findsNothing); // 還沒有頭像，不顯示移除
        await tester.tap(find.text('從相簿選擇'));
        await tester.pumpAndSettle();
        expect(picker.lastSource, ImageSource.gallery);
        expect(backend.users.first.avatarVersion, isNotNull, reason: 'snackbar: ${snackText(tester)}');

        bool hasImage() => tester
            .widgetList<CircleAvatar>(find.byType(CircleAvatar))
            .any((a) => a.backgroundImage is MemoryImage);
        expect(hasImage(), isTrue);
        expect(find.text('明'), findsNothing);

        await tester.tap(find.byIcon(Icons.photo_camera));
        await tester.pumpAndSettle();
        await tester.tap(find.text('拍照'));
        await tester.pumpAndSettle();
        expect(picker.lastSource, ImageSource.camera);

        await tester.tap(find.byType(BackButton)); // 回設定頁
        await tester.pumpAndSettle();
        expect(hasImage(), isTrue);

        // 登出再登入，頭像還在
        await tapText(tester, '登出');
        await tapText(tester, '登入');
        await fillAuth(tester, ['test.user1', 'abc12345']);
        await tester.tap(find.widgetWithText(FilledButton, '登入'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        expect(hasImage(), isTrue);

        // 移除頭像
        await tester.tap(find.text('帳號設定'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.photo_camera));
        await tester.pumpAndSettle();
        await tester.tap(find.text('移除頭像'));
        await tester.pumpAndSettle();
        expect(hasImage(), isFalse);
        expect(find.text('明'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(hasImage(), isFalse);
        expect(find.text('明'), findsOneWidget);
      });
    });

    testWidgets('A12+A13+A14 改帳號：空白／中文／- 打不進去、a..b 立刻顯示錯誤、已被使用、成功後仍登入', (tester) async {
      backend.addUser('test.user1', 'abc12345', complete: true);
      backend.addUser('demo', 'demo1234');
      await runApp(tester, () async {
        await Api.instance.login('test.user1', 'abc12345');
        await launch(tester);
        await push(tester, const AccountPage());
        await tester.tap(find.text('test.user1').last);
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        String text() => tester.widget<TextField>(field).controller!.text;

        await tester.enterText(field, 'a b中文-c');
        await tester.pump();
        expect(text(), 'abc'); // 空白、中文、- 都被擋掉

        await tester.enterText(field, 'a..b');
        await tester.pump();
        expect(find.text('不能有連續的 .'), findsOneWidget);
        expect(filled(tester, '儲存').onPressed, isNull);

        await tester.enterText(field, '.ab');
        await tester.pump();
        expect(find.text('不能以 . 開頭或結尾'), findsOneWidget);

        await tester.enterText(field, 'a' * 40);
        await tester.pump();
        expect(text().length, 30); // 最多 30 個字元

        await tester.enterText(field, 'Demo');
        await tester.pump();
        await tapText(tester, '儲存');
        expect(find.text('這個帳號已經有人使用'), findsOneWidget);

        await tester.enterText(field, 'New.Name');
        await tester.pump();
        expect(find.text('這個帳號已經有人使用'), findsNothing); // 改字後錯誤消失
        await tapText(tester, '儲存');
        expect(find.text('@new.name'), findsOneWidget); // 回到帳號設定頁，仍是登入狀態
        expect(backend.users.first.username, 'new.name');
      });
    });

    testWidgets('A15 改密碼：規則清單逐項打勾、全部符合才能按、目前密碼錯誤有提示、成功後返回', (tester) async {
      final u = backend.addUser('test.user1', 'abc12345', complete: true);
      await runApp(tester, () async {
        await Api.instance.login('test.user1', 'abc12345');
        await launch(tester);
        await push(tester, const AccountPage());
        await tester.tap(find.text('密碼'));
        await tester.pumpAndSettle();
        int checks() => find.byIcon(Icons.check_circle).evaluate().length;
        bool canSave() => filled(tester, '更新密碼').onPressed != null;

        expect(checks(), 0);
        expect(canSave(), isFalse);
        await typeInto(tester, '目前的密碼', 'wrong999');
        await typeInto(tester, '新密碼', 'abc');
        expect(checks(), 3); // 英文、不含空白、和目前不同
        await typeInto(tester, '新密碼', 'abc 1234');
        expect(checks(), 4); // 長度、英文、數字、和目前不同（含空白）
        await typeInto(tester, '新密碼', 'newpass99');
        expect(checks(), 5);
        expect(canSave(), isFalse); // 還沒再輸入一次
        await typeInto(tester, '再輸入一次新密碼', 'newpass9');
        expect(canSave(), isFalse);
        await typeInto(tester, '再輸入一次新密碼', 'newpass99');
        expect(checks(), 6);
        expect(canSave(), isTrue);

        await tapText(tester, '更新密碼');
        expect(find.text('目前的密碼不正確'), findsOneWidget);
        expect(u.password, 'abc12345');

        await typeInto(tester, '目前的密碼', 'abc12345');
        expect(find.text('目前的密碼不正確'), findsNothing);
        await tapText(tester, '更新密碼');
        expect(u.password, 'newpass99');
        expect(find.text('帳號設定'), findsOneWidget); // 已返回
        expect(snackText(tester), '密碼已更新');
      });
    });
  });

  group('歷史紀錄', () {
    Future<void> openHistory(WidgetTester tester) async {
      backend.addUser('demo', 'demo1234', complete: true);
      await Api.instance.login('demo', 'demo1234');
      await launch(tester);
      await push(tester, const HistoryPage());
    }

    Uri lastHistory() => backend.calls('/history').last;

    testWidgets('A16 日／週／月切換，左右箭頭換期間', (tester) async {
      await runApp(tester, () async {
        await openHistory(tester);
        final today = dateOnly(DateTime.now());
        expect(lastHistory().queryParameters, {'unit': 'week', 'on': ymd(today)});
        expect(find.text('本週累計淨熱量'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.chevron_left));
        await tester.pumpAndSettle();
        expect(lastHistory().queryParameters['on'], ymd(today.subtract(const Duration(days: 7))));
        await tester.tap(find.byIcon(Icons.chevron_right));
        await tester.pumpAndSettle();
        expect(lastHistory().queryParameters['on'], ymd(today));

        await tester.tap(segment('月'));
        await tester.pumpAndSettle();
        expect(lastHistory().queryParameters['unit'], 'month');
        expect(find.text('${today.year} 年 ${today.month} 月'), findsOneWidget);
        expect(find.text('本月累計淨熱量'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.chevron_left));
        await tester.pumpAndSettle();
        final prev = DateTime(today.year, today.month - 1, 1);
        expect(find.text('${prev.year} 年 ${prev.month} 月'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.chevron_right));
        await tester.pumpAndSettle();

        await tester.tap(segment('日'));
        await tester.pumpAndSettle();
        expect(lastHistory().queryParameters['unit'], 'day');
        expect(find.text('淨熱量'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.chevron_left));
        await tester.pumpAndSettle();
        expect(lastHistory().queryParameters['on'], ymd(today.subtract(const Duration(days: 1))));
      });
    });

    testWidgets('A17 週：攝取綠色往上、消耗紅色往下、黑點是淨熱量、今天較深；下方有累計與平均', (tester) async {
      await runApp(tester, () async {
        await openHistory(tester);
        final today = dateOnly(DateTime.now());
        final h = backend.history(backend.users.first, 'week', today);
        expect(find.text('平均每天'), findsOneWidget);

        final cp = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .firstWhere((w) => w.painter.runtimeType.toString() == '_WeekPainter');
        final canvas = RecordingCanvas();
        const size = Size(360, 200);
        cp.painter!.paint(canvas, size);
        const mid = (200 - 22) / 2;
        final days = (h['days'] as List).cast<Map<String, dynamic>>();
        final past = days.where((d) => d['future'] == false).toList();
        expect(canvas.rrects.length, past.length * 2);
        expect(canvas.circles.length, past.length);
        for (var i = 0; i < past.length; i++) {
          final isToday = past[i]['date'] == ymd(today);
          final (up, upColor) = canvas.rrects[i * 2];
          final (down, downColor) = canvas.rrects[i * 2 + 1];
          expect(up.bottom, mid);
          expect(up.top, lessThan(mid)); // 攝取往上
          expect(down.top, mid);
          expect(down.bottom, greaterThan(mid)); // 消耗往下
          expect(upColor.toARGB32(), (isToday ? AppColors.lime : const Color(0xFFCFE6A6)).toARGB32());
          expect(downColor.toARGB32(), (isToday ? AppColors.red : const Color(0xFFF6C3BC)).toARGB32());
          final (dot, dotColor) = canvas.circles[i];
          expect(dotColor.toARGB32(), AppColors.ink.toARGB32());
          final net = past[i]['net'] as double;
          expect(dot.dy < mid, net > 0); // 淨熱量為正 → 黑點在中線上方
        }
      });
    });

    testWidgets('A18 月：綠／紅顏色、今天有框、點過去的日子跳到日檢視、未來的日子點不了', (tester) async {
      await runApp(tester, () async {
        await openHistory(tester);
        await tester.tap(segment('月'));
        await tester.pumpAndSettle();
        final today = dateOnly(DateTime.now());
        final grid = find.byType(GridView);

        BoxDecoration cell(int day) => tester
            .widget<Container>(find.ancestor(of: find.text('$day'), matching: find.byType(Container)).first)
            .decoration! as BoxDecoration;

        final last = DateTime(today.year, today.month + 1, 0).day;
        for (var day = 1; day <= last; day++) {
          final f = find.descendant(of: grid, matching: find.text('$day'));
          expect(f, findsOneWidget);
          final deco = tester.widget<Container>(find.ancestor(of: f, matching: find.byType(Container)).first).decoration!
              as BoxDecoration;
          final date = DateTime(today.year, today.month, day);
          if (date.isAfter(today)) {
            expect(deco.color, Colors.transparent);
          } else {
            expect(deco.color, day.isEven ? AppColors.limeSoft : AppColors.redSoft, reason: '$day 日');
          }
          final border = deco.border as Border?;
          if (date == today) {
            expect(border!.top.width, 2);
            expect(border.top.color, AppColors.ink);
          } else {
            expect(border?.top.width ?? 0, lessThan(2));
          }
        }
        expect(cell(today.day).color, isNotNull);

        if (today.day < last) {
          final before = backend.calls('/history').length;
          await tester.tap(find.descendant(of: grid, matching: find.text('${today.day + 1}')));
          await tester.pumpAndSettle();
          expect(backend.calls('/history').length, before, reason: '未來的日子不能點');
        }
        final target = today.day > 1 ? today.day - 1 : 1;
        await tester.tap(find.descendant(of: grid, matching: find.text('$target')));
        await tester.pumpAndSettle();
        expect(lastHistory().queryParameters, {'unit': 'day', 'on': ymd(DateTime(today.year, today.month, target))});
        expect(find.text('淨熱量'), findsOneWidget);
      });
    });

    testWidgets('建立帳號以前沒有資料：日／週／月留白、不能點，也不能再往前翻', (tester) async {
      await runApp(tester, () async {
        final today = dateOnly(DateTime.now());
        final signup = today.subtract(const Duration(days: 2)); // 前天才註冊
        backend.addUser('demo', 'demo1234', complete: true).signup = signup;
        await Api.instance.login('demo', 'demo1234');
        await launch(tester);
        await push(tester, const HistoryPage());
        IconButton back() => tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left));

        // 日：往前翻兩天到註冊那天就停住；那天的基礎代謝寫「從註冊起」而不是「全天」
        await tester.tap(segment('日'));
        await tester.pumpAndSettle();
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.byIcon(Icons.chevron_left));
          await tester.pumpAndSettle();
        }
        expect(lastHistory().queryParameters['on'], ymd(signup));
        expect(find.text('從註冊起'), findsOneWidget);
        expect(back().onPressed, isNull, reason: '註冊那天不能再往前');
        final calls = backend.calls('/history').length;
        await tester.tap(find.byIcon(Icons.chevron_left));
        await tester.pumpAndSettle();
        expect(backend.calls('/history').length, calls);

        // 週：註冊前的日子不畫長條；整週都在註冊後才可以往前翻
        await tester.tap(segment('週'));
        await tester.pumpAndSettle();
        final week = backend.history(backend.users.first, 'week', signup);
        final withData = (week['days'] as List).where((d) => d['net'] != null).length;
        final cp = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .firstWhere((w) => w.painter.runtimeType.toString() == '_WeekPainter');
        final canvas = RecordingCanvas();
        cp.painter!.paint(canvas, const Size(360, 200));
        expect(canvas.rrects.length, withData * 2);
        expect(back().onPressed == null, !DateTime.parse(week['start'] as String).isAfter(signup));

        // 月：註冊前的日子沒有底色、點了沒反應
        await tester.tap(segment('月'));
        await tester.pumpAndSettle();
        final grid = find.byType(GridView);
        for (var day = 1; day < signup.day; day++) {
          final f = find.descendant(of: grid, matching: find.text('$day'));
          final deco = tester.widget<Container>(find.ancestor(of: f, matching: find.byType(Container)).first).decoration!
              as BoxDecoration;
          expect(deco.color, Colors.transparent, reason: '$day 日在註冊前');
          final before = backend.calls('/history').length;
          await tester.tap(f);
          await tester.pumpAndSettle();
          expect(backend.calls('/history').length, before, reason: '$day 日在註冊前，不能點');
        }
        expect(back().onPressed, isNull, reason: '註冊那個月不能再往前翻');
      });
    });

    testWidgets('A19+A20 日：明細最上面是基礎代謝（全天／截至目前）和步數（N 步），不能修改刪除；明細加總等於上方數字', (tester) async {
      await runApp(tester, () async {
        await openHistory(tester);
        await tester.tap(segment('日'));
        await tester.pumpAndSettle();
        expect(find.text('截至目前'), findsOneWidget);
        expect(find.text('全天'), findsNothing);

        await tester.tap(find.byIcon(Icons.chevron_left));
        await tester.pumpAndSettle();
        expect(find.text('全天'), findsOneWidget);
        expect(find.text('6000 步（不含跑步）'), findsOneWidget); // 不含跑步的步數，不是全天 9000 步

        // 明細順序：基礎代謝、步數在最上面
        final names = tester
            .widgetList<Text>(find.descendant(of: find.byType(ListView), matching: find.byType(Text)))
            .map((t) => t.data)
            .whereType<String>()
            .toList();
        final i = names.indexOf('當天明細');
        expect(names.sublist(i + 1, i + 3), ['基礎代謝', '全天']);
        expect(names.contains('步數'), isTrue);
        expect(names.indexOf('步數'), lessThan(names.indexOf('雞腿便當')));

        // 不能改刪：沒有左滑刪除，點了也不會開編輯頁
        expect(find.byType(Dismissible), findsNothing);
        await tester.tap(find.text('基礎代謝'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('雞腿便當'));
        await tester.pumpAndSettle();
        expect(find.text('歷史紀錄'), findsOneWidget);

        // 明細加總 = 上方攝取、消耗、Total
        final day = backend.history(backend.users.first, 'day',
            dateOnly(DateTime.now()).subtract(const Duration(days: 1)));
        final detail = day['day_detail'] as Map<String, dynamic>;
        final rows = <double>[
          -(detail['bmr'] as double),
          -(detail['steps_kcal'] as double),
          for (final e in detail['entries'] as List) (e['kcal'] as num).toDouble(),
        ];
        final top = (day['days'] as List).first as Map<String, dynamic>;
        expect(rows.where((r) => r > 0).fold<double>(0, (a, b) => a + b), top['intake']);
        expect(-rows.where((r) => r < 0).fold<double>(0, (a, b) => a + b), top['burn']);
        // 上方「攝取」那一行顯示同一個數字（KcalText 是 Text.rich：「+700」+「 kcal」）
        expect(find.text('+${top['intake'].round()} kcal', findRichText: true), findsWidgets);
        expect(find.text(signedKcal(top['net'] as double)), findsOneWidget); // Total
      });
    });
  });

  group('詳細資訊與捲動', () {
    testWidgets('A21 公式頁列出所有公式，小螢幕上文字也沒有被切掉', (tester) async {
      final formulas = (jsonDecode(File('test/fixtures/formulas.json').readAsStringSync()) as List).cast<Map>();
      await runApp(tester, () async {
        tester.view.physicalSize = const Size(720, 1280); // 小螢幕 360×640 dp
        tester.view.devicePixelRatio = 2;
        await tester.pumpWidget(const MaterialApp(scrollBehavior: AppScrollBehavior(), home: FormulasPage()));
        await tester.pumpAndSettle();
        for (final f in formulas) {
          final title = find.text(f['title'] as String);
          await tester.scrollUntilVisible(title, 200);
          expect(title, findsOneWidget);
          for (final key in ['formula', 'note']) {
            final s = f[key] as String;
            if (s.isEmpty) continue;
            final t = tester.widget<Text>(find.text(s));
            expect(t.maxLines, isNull, reason: '不能限制行數');
            expect(t.overflow, isNot(TextOverflow.ellipsis));
            expect(t.softWrap, isNot(false));
          }
        }
        expect(tester.takeException(), isNull); // 沒有任何版面溢出（overflow）錯誤
      });
    });

    testWidgets('A22 捲到最上或最下直接停住，不會拉伸變形', (tester) async {
      backend.addUser('demo', 'demo1234', complete: true);
      await runApp(tester, () async {
        await Api.instance.login('demo', 'demo1234');
        await launch(tester); // 使用 App 本身的 MaterialApp 設定
        final ctx = tester.element(find.byType(Scaffold).first);
        expect(ScrollConfiguration.of(ctx).getScrollPhysics(ctx), isA<ClampingScrollPhysics>());

        for (final page in [const FormulasPage(), const HistoryPage()]) {
          await push(tester, page);
          if (page is HistoryPage) await tester.tap(segment('月'));
          await tester.pumpAndSettle();
          final scrollable = find.byType(Scrollable).first;
          ScrollPosition pos() => tester.state<ScrollableState>(scrollable).position;

          await tester.fling(scrollable, const Offset(0, 400), 3000); // 在最上面往下拉
          await tester.pump(const Duration(milliseconds: 16));
          expect(pos().pixels, 0);
          expect(find.byType(StretchingOverscrollIndicator), findsNothing);
          expect(find.byType(GlowingOverscrollIndicator), findsNothing);
          await tester.pumpAndSettle();

          await tester.fling(scrollable, const Offset(0, -3000), 5000); // 快速滑到底再繼續往上推
          await tester.pump(const Duration(milliseconds: 16));
          for (var i = 0; i < 30; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(pos().pixels, lessThanOrEqualTo(pos().maxScrollExtent));
          }
          await tester.pumpAndSettle();
          expect(pos().pixels, pos().maxScrollExtent);
          navigatorKey.currentState!.pop();
          await tester.pumpAndSettle();
        }
      });
    });
  });

  group('新手教學', () {
    Future<void> next(WidgetTester tester) => tapText(tester, '下一步');

    testWidgets('第一次進首頁：介紹首頁 → 帶進拍照、新增、運動、設定各頁 → 回首頁，之後不再出現', (tester) async {
      SharedPreferences.setMockInitialValues({}); // 第一次開 App
      backend.addUser('test.user1', 'abc12345', complete: true);
      await runApp(tester, () async {
        await Api.instance.login('test.user1', 'abc12345');
        await launch(tester);

        expect(find.text('歡迎使用 Calories App'), findsOneWidget);
        expect(find.text('略過'), findsOneWidget);
        await next(tester);
        expect(find.text('今日收支'), findsOneWidget);
        await next(tester);
        expect(find.text('基礎代謝與步數'), findsOneWidget);
        await next(tester);
        expect(find.text('明細'), findsWidgets);
        await next(tester);

        // 拍照：直接點亮起來的按鈕進去；教學模式不開相機，顯示範例
        expect(find.text('點亮起來的按鈕進去看看'), findsOneWidget);
        await tester.tapAt(tester.getCenter(find.byIcon(Icons.photo_camera_outlined)));
        await tester.pumpAndSettle();
        expect(find.text('辨識結果（範例）'), findsOneWidget);
        expect(find.text('波霸奶茶'), findsOneWidget);
        expect(picker.calls, 0);
        await next(tester);
        expect(find.text('更新評估與完成'), findsOneWidget);
        await next(tester);

        // 回首頁 → 新增（用「下一步」進去）
        expect(find.text('手動新增'), findsOneWidget);
        await next(tester);
        for (final title in ['攝取／消耗', '今天的紀錄', '輸入名稱和熱量', '快捷鍵']) {
          expect(find.text(title), findsOneWidget);
          await next(tester);
        }

        // 去運動 → 選擇運動 → 跑步頁（不要求定位）→ 運動結果（範例）→ 一路回首頁
        expect(find.text('去運動'), findsOneWidget);
        await next(tester);
        expect(find.text('跑步'), findsWidgets);
        await next(tester);
        expect(find.text('運動紀錄'), findsWidgets);
        await next(tester);
        expect(find.text('開始跑步'), findsOneWidget);
        await next(tester);
        expect(find.text('運動結果（範例）'), findsOneWidget);
        expect(find.text('1.62'), findsOneWidget);
        await next(tester);
        expect(find.text('路線地圖'), findsOneWidget);
        await next(tester);
        // 直接回首頁：跑步頁、選擇運動頁已經一起關掉
        expect(find.text('今日熱量收支'), findsOneWidget);
        expect(find.text('選擇運動'), findsNothing);
        expect(find.text('運動結果'), findsNothing);

        // 設定 → 帳號設定頁 → 個人資料頁 → 公式頁 → 每日熱量提醒 → 登出
        expect(find.text('設定'), findsOneWidget);
        await tester.tapAt(tester.getCenter(find.byIcon(Icons.settings_outlined)));
        await tester.pumpAndSettle();
        for (final title in [
          '帳號設定', '換頭像', '帳號與密碼', // 帳號設定頁
          '個人資料', '輸入資料', 'BMI 與基礎代謝', '儲存', // 個人資料頁
          '歷史紀錄', '日／週／月', '收支圖表', '累計與平均', // 歷史紀錄頁
          '詳細資訊', '計算公式', // 公式頁
        ]) {
          expect(find.text(title), findsWidgets, reason: title);
          await next(tester);
        }
        expect(find.text('每日熱量提醒'), findsWidgets);
        expect(find.textContaining('每天顯示一次當日淨熱量'), findsOneWidget);
        await next(tester);
        expect(find.text('登出目前的帳號。介紹到這裡，開始使用吧！'), findsOneWidget);
        await tapText(tester, '開始使用');

        // 回到首頁、教學結束、沒有存任何資料
        expect(find.text('今日熱量收支'), findsOneWidget);
        expect(find.text('下一步'), findsNothing);
        expect(find.text('波霸奶茶'), findsNothing); // 拍照頁的範例沒有被存進明細
        expect((await SharedPreferences.getInstance()).getBool('onboarding_done_v1_1'), isTrue);
        expect((await SharedPreferences.getInstance()).getKeys().any((key) => key.startsWith('dailyReminder.')), isFalse);

        await launch(tester); // 重開 App
        expect(find.text('歡迎使用 Calories App'), findsNothing);
      });
    });

    testWidgets('在別的頁面按略過：回到首頁，之後不再出現', (tester) async {
      SharedPreferences.setMockInitialValues({});
      backend.addUser('test.user1', 'abc12345', complete: true);
      await runApp(tester, () async {
        await Api.instance.login('test.user1', 'abc12345');
        await launch(tester);
        for (var i = 0; i < 5; i++) {
          await next(tester); // 走到拍照頁的範例
        }
        expect(find.text('辨識結果（範例）'), findsOneWidget);
        await tapText(tester, '略過');

        expect(find.text('今日熱量收支'), findsOneWidget);
        expect(find.text('下一步'), findsNothing);
        await launch(tester);
        expect(find.text('歡迎使用 Calories App'), findsNothing);
      });
    });
  });
}
