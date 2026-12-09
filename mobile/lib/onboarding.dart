import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'theme.dart';

/// 新手教學：每個帳號第一次進首頁時出現，看完或按「略過」後該帳號就不再出現。
/// 記錄存在這台手機上，以帳號 ID 區分，所以同一支手機換新帳號登入也會看到教學。
class Onboarding {
  static String get _key => 'onboarding_done_v1_${Api.instance.userId ?? 'guest'}';

  static Future<bool> shouldShow() async {
    final prefs = await SharedPreferences.getInstance();
    return !(prefs.getBool(_key) ?? false);
  }

  static Future<void> markDone() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, true);
  }
}

/// 教學的一步。[target] 為 null 時卡片置中（例如開頭的歡迎畫面）。
/// [tapTarget] 為 true 時，使用者可以直接點亮起來的按鈕繼續（和按「下一步」一樣），用在「點進去看看」的步驟。
/// [circle] 為 true 時框成圓形（貼合圓形按鈕）；小的圓形按鈕會自動判斷，不用設。
class TourStep {
  const TourStep({
    required this.title,
    required this.body,
    this.target,
    this.tapTarget = false,
    this.circle = false,
  });
  final String title;
  final String body;
  final GlobalKey? target;
  final bool tapTarget;
  final bool circle;
}

/// 在目前畫面上蓋一層教學，依序框出 [steps]。
/// 回傳 true 表示看完（最後一步按了 [lastLabel] 或點了按鈕），false 表示按了「略過」或返回鍵。
Future<bool> showOnboardingTour(BuildContext context, List<TourStep> steps, {String lastLabel = '下一步'}) async {
  // 頁面還在換頁動畫（縮放、滑入）時量到的按鈕位置是錯的，等動畫結束再開始
  await _routeSettled(context);
  // 目標還沒畫出來（例如頁面還在讀資料）就稍等，最多 3 秒
  final first = steps.isEmpty ? null : steps.first.target;
  for (var i = 0; first != null && first.currentContext == null && i < 30; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (!context.mounted) return false;
  final finished = await Navigator.of(context).push<bool>(PageRouteBuilder<bool>(
    opaque: false,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, animation, secondaryAnimation) => _Tour(steps: steps, lastLabel: lastLabel),
    transitionsBuilder: (context, animation, secondaryAnimation, child) =>
        FadeTransition(opacity: animation, child: child),
  ));
  return finished ?? false;
}

/// 教學最後按「下一步」後的完成畫面：可「重看一次」或「開始使用」。回傳 true 表示要重看一次。
Future<bool> showTourFinish(BuildContext context) async {
  final again = await Navigator.of(context).push<bool>(PageRouteBuilder<bool>(
    opaque: false,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, animation, _) => const _TourFinish(),
    transitionsBuilder: (context, animation, _, child) => FadeTransition(opacity: animation, child: child),
  ));
  return again ?? false;
}

class _TourFinish extends StatelessWidget {
  const _TourFinish();
  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: Stack(children: [
          const Positioned.fill(child: ColoredBox(color: Color(0xB3000000))),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 20, 18, 14),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 6))],
                ),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('就是這些，開始使用吧！', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text('之後打開 App 就不會再出現。', style: TextStyle(fontSize: 14, color: AppColors.muted)),
                  const SizedBox(height: 16),
                  Row(children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      style: TextButton.styleFrom(foregroundColor: AppColors.muted),
                      child: const Text('重看一次'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: FilledButton.styleFrom(minimumSize: const Size(104, 42)),
                      child: const Text('開始使用'),
                    ),
                  ]),
                ]),
              ),
            ),
          ),
        ]),
      );
}

/// 等 [context] 所在的頁面進場動畫跑完、上面的頁面也已經完全退場。
Future<void> _routeSettled(BuildContext context) async {
  final route = ModalRoute.of(context);
  if (route == null) return;
  Future<void> until(Animation<double>? a, AnimationStatus target) {
    if (a == null || a.status == target) return Future.value();
    final done = Completer<void>();
    void listener(AnimationStatus s) {
      if (s == target) {
        a.removeStatusListener(listener);
        done.complete();
      }
    }

    a.addStatusListener(listener);
    return done.future;
  }

  await until(route.animation, AnimationStatus.completed);
  await until(route.secondaryAnimation, AnimationStatus.dismissed);
}

class _Tour extends StatefulWidget {
  const _Tour({required this.steps, required this.lastLabel});
  final List<TourStep> steps;
  final String lastLabel;
  @override
  State<_Tour> createState() => _TourState();
}

class _TourState extends State<_Tour> {
  int _i = 0;
  bool _moving = true; // 正在把目標捲到畫面裡；捲好之前先不畫框和卡片，避免框到錯的地方

  bool get _last => _i == widget.steps.length - 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  Future<void> _next() async {
    if (_moving) return;
    if (_last) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _i++;
      _moving = true;
    });
    await _reveal();
  }

  /// 目標不完整在畫面裡（例如在可以捲動的頁面下方）就先捲到畫面中間，再框出來。
  Future<void> _reveal() async {
    final ctx = widget.steps[_i].target?.currentContext;
    final box = ctx?.findRenderObject();
    if (ctx != null && box is RenderBox && box.attached && box.hasSize) {
      final screen = MediaQuery.sizeOf(context);
      final pad = MediaQuery.paddingOf(context);
      final r = box.localToGlobal(Offset.zero) & box.size;
      final visible = r.top >= pad.top && r.bottom <= screen.height - pad.bottom;
      if (!visible) {
        await Scrollable.ensureVisible(ctx, alignment: 0.5, duration: const Duration(milliseconds: 250));
      }
    }
    if (mounted) setState(() => _moving = false);
  }

  /// 目標在螢幕上的位置，只取螢幕內的部分；找不到就回傳 null，卡片改成置中。
  Rect? _rectOf(GlobalKey? key, Size screen) {
    final box = key?.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    final r = (box.localToGlobal(Offset.zero) & box.size).intersect(Offset.zero & screen);
    return r.width <= 0 || r.height <= 0 ? null : r;
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.steps[_i];
    final screen = MediaQuery.sizeOf(context);
    if (_moving) {
      return const Material(
        type: MaterialType.transparency,
        child: SizedBox.expand(child: ColoredBox(color: Color(0xB3000000))),
      );
    }
    final rect = _rectOf(step.target, screen);
    final hole = rect?.inflate(6);
    // 說明卡片放在目標上方或下方空間比較大的那一邊；兩邊都放不下（目標很大，例如地圖）就疊在螢幕底部
    const cardRoom = 200.0;
    final spaceAbove = hole?.top ?? 0, spaceBelow = hole == null ? 0 : screen.height - hole.bottom;
    final above = spaceAbove > spaceBelow;
    final overlay = hole != null && spaceAbove < cardRoom && spaceBelow < cardRoom;

    final card = _TourCard(
      key: ValueKey(_i),
      step: step,
      nextLabel: _last ? widget.lastLabel : '下一步',
      onNext: _next,
      onSkip: () => Navigator.of(context).pop(false),
    );

    return Material(
      type: MaterialType.transparency,
      child: Stack(children: [
        // 擋住底下畫面的點擊，避免教學中誤觸
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: CustomPaint(painter: _ScrimPainter(hole, circle: step.circle)),
          ),
        ),
        if (hole != null && step.tapTarget)
          Positioned.fromRect(
            rect: hole,
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _next),
          ),
        if (hole == null)
          Center(child: Padding(padding: const EdgeInsets.all(24), child: _switch(card)))
        else if (overlay)
          Positioned(left: 16, right: 16, bottom: 24, child: SafeArea(top: false, child: _switch(card)))
        else
          Positioned(
            left: 16,
            right: 16,
            top: above ? null : hole.bottom + 14,
            bottom: above ? screen.height - hole.top + 14 : null,
            child: SafeArea(top: !above, bottom: above, child: _switch(card)),
          ),
      ]),
    );
  }

  Widget _switch(Widget child) => AnimatedSwitcher(duration: const Duration(milliseconds: 180), child: child);
}

class _TourCard extends StatelessWidget {
  const _TourCard({
    super.key,
    required this.step,
    required this.nextLabel,
    required this.onNext,
    required this.onSkip,
  });
  final TourStep step;
  final String nextLabel;
  final VoidCallback onNext, onSkip;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 14, 12),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 6))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(step.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 6),
          Text(step.body, style: const TextStyle(fontSize: 14, height: 1.45, color: AppColors.ink)),
          if (step.tapTarget) ...[
            const SizedBox(height: 6),
            const Row(children: [
              Icon(Icons.touch_app_outlined, size: 16, color: AppColors.limeInk),
              SizedBox(width: 4),
              Text('點亮起來的按鈕進去看看',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.limeInk)),
            ]),
          ],
          const SizedBox(height: 10),
          Row(children: [
            TextButton(
              onPressed: onSkip,
              style: TextButton.styleFrom(foregroundColor: AppColors.muted),
              child: const Text('略過'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: onNext,
              // 主題的 FilledButton 是整列寬；放在 Row 裡要給固定的最小尺寸
              style: FilledButton.styleFrom(minimumSize: const Size(104, 42)),
              child: Text(nextLabel),
            ),
          ]),
        ]),
      );
}

/// 半透明黑底，目標位置挖一個圓角洞。
class _ScrimPainter extends CustomPainter {
  _ScrimPainter(this.hole, {this.circle = false});
  final Rect? hole;
  final bool circle;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    final h = hole;
    if (h != null) {
      // 圓形按鈕（接近正方形的小目標）畫成圓洞，其他一律圓角方框，不畫成橢圓或膠囊形
      final round = circle || (h.shortestSide <= 72 && (h.width - h.height).abs() <= 4);
      if (round) {
        path.addOval(Rect.fromCircle(center: h.center, radius: h.longestSide / 2));
      } else {
        path.addRRect(RRect.fromRectAndRadius(h, const Radius.circular(22)));
      }
    }
    canvas.drawPath(path, Paint()..color = const Color(0xB3000000));
  }

  @override
  bool shouldRepaint(_ScrimPainter old) => old.hole != hole || old.circle != circle;
}
