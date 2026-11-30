import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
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

/// 教學的一段：先依序介紹 [steps]；有 [open] 的話，接著打開那一頁（教學模式），等它介紹完再回到這裡。
class TourPart {
  const TourPart(this.steps, {this.open, this.lastLabel = '下一步'});
  final List<TourStep> steps;
  final Widget Function()? open;
  final String lastLabel;
}

/// 教學途中打開、還沒關掉的頁面（由外到內）。「直接回首頁」時一次全部移除。
final _openTourPages = <Route<bool>>[];

/// 依序跑完 [parts]。回傳 true 表示全部看完，false 表示中途按了「略過」或返回鍵。
Future<bool> runTourParts(BuildContext context, List<TourPart> parts) async {
  for (final part in parts) {
    if (!context.mounted) return false;
    if (!await showOnboardingTour(context, part.steps, lastLabel: part.lastLabel)) return false;
    final open = part.open;
    if (open == null) continue;
    if (!context.mounted) return false;
    final route = MaterialPageRoute<bool>(builder: (_) => open());
    _openTourPages.add(route);
    final ok = await Navigator.of(context).push(route);
    _openTourPages.remove(route);
    if (ok != true) return false;
  }
  return true;
}

/// 給「點進去看看」的頁面用：畫面出來後自動跑 [parts]，結束時關閉這頁，回傳是否繼續教學。
/// [backToHome] 為 true 時，看完直接回到首頁（中間經過的頁面一次移除，不會一頁一頁退回去）。
void startPageTour(State state, List<TourPart> Function() parts, {bool backToHome = false}) {
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    if (!state.mounted) return;
    final ctx = state.context;
    final ok = await runTourParts(ctx, parts());
    if (!ctx.mounted) return;
    final route = ModalRoute.of(ctx);
    if (route == null || !route.isActive) return; // 已經被「直接回首頁」一起移除了
    final nav = Navigator.of(ctx);
    if (ok && backToHome) {
      // 同一個時間點全部移除，外層頁面等待的結果都是 true，教學會在首頁接著進行
      for (final r in _openTourPages.reversed.toList()) {
        if (r.isActive) nav.removeRoute(r, true);
      }
      return;
    }
    if (route.isCurrent) {
      nav.pop(ok);
    } else {
      nav.removeRoute(route, ok);
    }
  });
}

/// 教學用的範例跑步：清大校園一圈，繞成功湖再經過校園中間回來（路線取自 OpenStreetMap 的校內道路）。
/// 前段暖身慢、中段加速、最後衝刺，地圖的配速顏色才看得出變化。數字用 tools/gps_simulator.py 算出
/// （52 kg、160 cm、女性），不會存進資料庫。
Activity sampleRun() => Activity.fromJson({
      'id': 0,
      'started_at': DateTime.now().toUtc().subtract(const Duration(minutes: 30)).toIso8601String().replaceAll('Z', ''),
      'duration_s': 602,
      'distance_km': 1.62,
      'elevation_gain_m': 11,
      'kcal': 86,
      'route': [_sampleRoute],
    });

const _sampleRoute = [
  [24.793801, 120.996579, 0],
  [24.793856, 120.996477, 5],
  [24.793910, 120.996374, 11],
  [24.793964, 120.996271, 16],
  [24.794018, 120.996168, 21],
  [24.794073, 120.996066, 26],
  [24.794127, 120.995963, 32],
  [24.794175, 120.995856, 37],
  [24.794210, 120.995744, 42],
  [24.794241, 120.995631, 47],
  [24.794270, 120.995516, 52],
  [24.794294, 120.995401, 57],
  [24.794287, 120.995282, 62],
  [24.794278, 120.995164, 67],
  [24.794266, 120.995046, 72],
  [24.794311, 120.995076, 76],
  [24.794379, 120.995168, 81],
  [24.794446, 120.995262, 86],
  [24.794506, 120.995361, 90],
  [24.794563, 120.995461, 95],
  [24.794614, 120.995445, 100],
  [24.794693, 120.995487, 104],
  [24.794779, 120.995559, 109],
  [24.794865, 120.995630, 113],
  [24.794951, 120.995702, 118],
  [24.795037, 120.995774, 122],
  [24.795123, 120.995846, 126],
  [24.795209, 120.995918, 131],
  [24.795295, 120.995990, 135],
  [24.795381, 120.996062, 140],
  [24.795467, 120.996134, 144],
  [24.795553, 120.996206, 149],
  [24.795638, 120.996278, 153],
  [24.795722, 120.996332, 157],
  [24.795787, 120.996237, 162],
  [24.795851, 120.996141, 166],
  [24.795916, 120.996046, 170],
  [24.795981, 120.995951, 175],
  [24.796045, 120.995856, 179],
  [24.796110, 120.995761, 183],
  [24.796175, 120.995666, 188],
  [24.796239, 120.995570, 192],
  [24.796304, 120.995475, 196],
  [24.796369, 120.995380, 201],
  [24.796435, 120.995286, 205],
  [24.796500, 120.995192, 209],
  [24.796566, 120.995097, 213],
  [24.796631, 120.995003, 218],
  [24.796697, 120.994908, 222],
  [24.796760, 120.994812, 226],
  [24.796824, 120.994716, 230],
  [24.796830, 120.994607, 234],
  [24.796765, 120.994513, 239],
  [24.796696, 120.994421, 243],
  [24.796628, 120.994330, 247],
  [24.796558, 120.994239, 251],
  [24.796475, 120.994164, 255],
  [24.796391, 120.994088, 259],
  [24.796308, 120.994013, 263],
  [24.796225, 120.993937, 266],
  [24.796141, 120.993861, 270],
  [24.796055, 120.993790, 274],
  [24.795968, 120.993721, 278],
  [24.795880, 120.993651, 282],
  [24.795793, 120.993581, 286],
  [24.795706, 120.993511, 290],
  [24.795618, 120.993441, 294],
  [24.795534, 120.993368, 298],
  [24.795467, 120.993274, 302],
  [24.795392, 120.993212, 306],
  [24.795287, 120.993238, 310],
  [24.795181, 120.993249, 314],
  [24.795073, 120.993241, 318],
  [24.794966, 120.993230, 322],
  [24.794885, 120.993152, 326],
  [24.794804, 120.993074, 330],
  [24.794722, 120.992995, 334],
  [24.794655, 120.992903, 339],
  [24.794572, 120.992830, 343],
  [24.794477, 120.992773, 347],
  [24.794460, 120.992673, 352],
  [24.794411, 120.992643, 356],
  [24.794303, 120.992646, 361],
  [24.794195, 120.992649, 365],
  [24.794087, 120.992653, 370],
  [24.793979, 120.992656, 375],
  [24.793950, 120.992560, 379],
  [24.793930, 120.992462, 384],
  [24.793822, 120.992464, 389],
  [24.793714, 120.992465, 394],
  [24.793606, 120.992467, 399],
  [24.793519, 120.992519, 403],
  [24.793448, 120.992609, 408],
  [24.793438, 120.992701, 413],
  [24.793348, 120.992734, 418],
  [24.793292, 120.992832, 423],
  [24.793292, 120.992951, 427],
  [24.793291, 120.993070, 432],
  [24.793291, 120.993189, 437],
  [24.793291, 120.993308, 441],
  [24.793232, 120.993378, 446],
  [24.793129, 120.993412, 450],
  [24.793025, 120.993446, 455],
  [24.792996, 120.993544, 460],
  [24.793012, 120.993661, 464],
  [24.792980, 120.993773, 468],
  [24.792924, 120.993875, 473],
  [24.792869, 120.993977, 477],
  [24.792838, 120.994075, 482],
  [24.792916, 120.994157, 486],
  [24.792994, 120.994239, 490],
  [24.793076, 120.994316, 495],
  [24.793065, 120.994399, 499],
  [24.792991, 120.994485, 503],
  [24.792906, 120.994545, 507],
  [24.792802, 120.994567, 511],
  [24.792711, 120.994629, 516],
  [24.792650, 120.994727, 520],
  [24.792621, 120.994841, 524],
  [24.792628, 120.994958, 528],
  [24.792664, 120.995070, 532],
  [24.792731, 120.995163, 536],
  [24.792798, 120.995256, 540],
  [24.792855, 120.995357, 543],
  [24.792904, 120.995463, 547],
  [24.792981, 120.995542, 551],
  [24.793068, 120.995613, 555],
  [24.793137, 120.995702, 558],
  [24.793187, 120.995806, 562],
  [24.793188, 120.995923, 566],
  [24.793153, 120.996035, 569],
  [24.793111, 120.996144, 573],
  [24.793118, 120.996259, 576],
  [24.793180, 120.996349, 580],
  [24.793280, 120.996394, 584],
  [24.793381, 120.996436, 587],
  [24.793484, 120.996472, 591],
  [24.793588, 120.996502, 594],
  [24.793692, 120.996533, 598],
  [24.793794, 120.996574, 602],
  [24.793801, 120.996579, 602],
];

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
          color: context.appColors.card,
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 6))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(step.title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: context.appColors.ink)),
          const SizedBox(height: 6),
          Text(step.body, style: TextStyle(fontSize: 14, height: 1.45, color: context.appColors.ink)),
          if (step.tapTarget) ...[
            const SizedBox(height: 6),
            Row(children: [
              Icon(Icons.touch_app_outlined, size: 16, color: context.appColors.limeInk),
              const SizedBox(width: 4),
              Text('點亮起來的按鈕進去看看',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.appColors.limeInk)),
            ]),
          ],
          const SizedBox(height: 10),
          Row(children: [
            TextButton(
              onPressed: onSkip,
              style: TextButton.styleFrom(foregroundColor: context.appColors.muted),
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
