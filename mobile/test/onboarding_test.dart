import 'package:calorie_app/onboarding.dart';
import 'package:calorie_app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一個有按鈕的假畫面，按「開始」就跑教學，結果存在 [result]。
class _Host extends StatefulWidget {
  const _Host({required this.target, required this.steps, this.lastLabel = '下一步'});
  final GlobalKey target;
  final List<TourStep> Function() steps;
  final String lastLabel;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool? result;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(child: IconButton(key: widget.target, onPressed: () {}, icon: const Icon(Icons.settings))),
        floatingActionButton: FloatingActionButton(
          onPressed: () async {
            final r = await showOnboardingTour(context, widget.steps(), lastLabel: widget.lastLabel);
            setState(() => result = r);
          },
          child: const Text('開始'),
        ),
      );
}

Future<_HostState> _start(WidgetTester tester, _Host host) async {
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: host));
  await tester.tap(find.text('開始'));
  await tester.pumpAndSettle();
  return tester.state<_HostState>(find.byType(_Host));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('第一次要顯示，記錄後就不再顯示', () async {
    expect(await Onboarding.shouldShow(), isTrue);
    await Onboarding.markDone();
    expect(await Onboarding.shouldShow(), isFalse);
  });

  testWidgets('按下一步看完，最後一步顯示指定文字並回傳 true', (tester) async {
    final key = GlobalKey();
    final host = await _start(
      tester,
      _Host(
          target: key,
          lastLabel: '開始使用',
          steps: () => [
                const TourStep(title: '歡迎', body: '第一步'),
                TourStep(target: key, title: '設定', body: '第二步'),
              ]),
    );
    expect(find.text('歡迎'), findsOneWidget);
    expect(find.text('略過'), findsOneWidget);
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();

    expect(find.text('設定'), findsOneWidget);
    await tester.tap(find.text('開始使用'));
    await tester.pumpAndSettle();

    expect(find.text('設定'), findsNothing);
    expect(host.result, isTrue);
  });

  testWidgets('按略過回傳 false', (tester) async {
    final key = GlobalKey();
    final host = await _start(
      tester,
      _Host(
          target: key,
          steps: () => [
                TourStep(target: key, title: '設定', body: '說明'),
                const TourStep(title: '最後', body: '說明'),
              ]),
    );
    await tester.tap(find.text('略過'));
    await tester.pumpAndSettle();

    expect(find.text('設定'), findsNothing);
    expect(host.result, isFalse);
  });

  testWidgets('「點進去看看」的步驟可以直接點亮起來的按鈕繼續', (tester) async {
    final key = GlobalKey();
    final host = await _start(
      tester,
      _Host(target: key, steps: () => [TourStep(target: key, tapTarget: true, title: '設定', body: '說明')]),
    );
    expect(find.text('點亮起來的按鈕進去看看'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.byKey(key)));
    await tester.pumpAndSettle();

    expect(find.text('設定'), findsNothing);
    expect(host.result, isTrue);
  });

  testWidgets('目標在畫面外（要往下捲才看得到）時，先捲到畫面裡再框出來', (tester) async {
    final top = GlobalKey(), bottom = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: ListView(children: [
            SizedBox(key: top, height: 100, child: const Text('上面')),
            const SizedBox(height: 520), // 測試畫面高 600：最下面的按鈕只露出一點點，和預覽截圖的情況一樣
            SizedBox(key: bottom, height: 60, child: const Text('最下面的按鈕')),
          ]),
          floatingActionButton: FloatingActionButton(
            onPressed: () => showOnboardingTour(context, [
              TourStep(target: top, title: '第一步', body: '說明'),
              TourStep(target: bottom, title: '第二步', body: '說明'),
            ]),
            child: const Text('開始'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('開始'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();

    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    final r = tester.getRect(find.byKey(bottom));
    expect(find.text('第二步'), findsOneWidget);
    expect(r.top, greaterThanOrEqualTo(0));
    expect(r.bottom, lessThanOrEqualTo(screen.height)); // 整個目標都在螢幕裡
  });
}
