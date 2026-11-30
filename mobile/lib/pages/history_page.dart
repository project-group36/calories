import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';
import '../widgets.dart';

/// ⑩ 歷史紀錄：日／週／月。彙總由後端 /history 計算，這裡只負責畫。
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, this.tour = false});
  /// 新手教學模式：介紹完自動回上一頁。
  final bool tour;
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  static const units = ['day', 'week', 'month'];
  int _unit = 1;
  DateTime _anchor = DateTime.now();
  History? _data;
  Object? _error;
  final _kUnits = GlobalKey();
  final _kChart = GlobalKey();
  final _kSummary = GlobalKey();

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
              TourStep(target: _kUnits, title: '日／週／月', body: '切換用一天、一週或一個月來看。'),
              TourStep(
                target: _kChart,
                title: '收支圖表',
                body: '綠色往上是攝取、紅色往下是消耗，黑點是當天淨熱量。左右箭頭可以換到前後一段時間。',
              ),
              TourStep(target: _kSummary, title: '累計與平均', body: '這段時間累計的淨熱量，以及平均每天多少。'),
            ]),
          ]);
    }
  }

  Future<void> _load() async {
    setState(() {
      _data = null;
      _error = null;
    });
    try {
      final h = await Api.instance.history(units[_unit], _anchor);
      if (mounted) setState(() => _data = h);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _shift(int dir) {
    final a = _anchor;
    _anchor = switch (_unit) {
      0 => a.add(Duration(days: dir)),
      1 => a.add(Duration(days: 7 * dir)),
      // 保留原本的「幾號」（遇到月底較短的月份就取最後一天），這樣換月再換回來、
      // 或從月切回日／週時，仍停在原本那一天，而不是跳到 1 號
      _ => DateTime(a.year, a.month + dir, math.min(a.day, DateTime(a.year, a.month + dir + 1, 0).day)),
    };
    _load();
  }

  String _title(History h) {
    String md(DateTime d) => '${d.month}/${d.day}';
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return switch (h.unit) {
      'day' => '${h.start.year}/${md(h.start)}（${weekdays[h.start.weekday - 1]}）',
      'week' => '${md(h.start)} – ${md(h.end)}',
      _ => '${h.start.year} 年 ${h.start.month} 月',
    };
  }

  @override
  Widget build(BuildContext context) {
    final h = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('歷史紀錄')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Segmented(
          key: _kUnits,
          labels: const ['日', '週', '月'],
          index: _unit,
          onChanged: (i) {
            _unit = i;
            _load();
          },
        ),
        const SizedBox(height: 12),
        AppCard(
          key: _kChart,
          child: Column(children: [
            Row(children: [
              // 已經翻到建立帳號那天（或還在載入）就不能再往前，避免看到一整片空白
              IconButton(
                onPressed: h != null && h.canGoBack ? () => _shift(-1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(h == null ? '' : _title(h),
                    textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ),
              IconButton(onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right)),
            ]),
            if (_error != null)
              Padding(padding: const EdgeInsets.all(16), child: Text('$_error', style: TextStyle(color: context.appColors.red)))
            else if (h == null)
              const Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator())
            else
              switch (h.unit) { 'day' => _day(h), 'week' => _week(h), _ => _month(h) },
          ]),
        ),
        if (h != null && h.unit != 'day') ...[
          const SizedBox(height: 12),
          AppCard(
            key: _kSummary,
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(h.unit == 'week' ? '本週累計淨熱量' : '本月累計淨熱量', style: TextStyle(fontSize: 12, color: context.appColors.muted)),
                  KcalText(h.totalNet, size: 22),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('平均每天', style: TextStyle(fontSize: 12, color: context.appColors.muted)),
                KcalText(h.avgNet),
              ]),
            ]),
          ),
        ],
        // 建立帳號以前的日子沒有明細
        if (h != null && h.dayDetail != null && h.days.first.hasData) ...[
          const SizedBox(height: 16),
          const SectionLabel('當天明細'),
          const SizedBox(height: 8),
          for (final e in [..._computedEntries(h), ...h.dayDetail!.entries])
            Padding(padding: const EdgeInsets.only(bottom: 8), child: EntryTile(entry: e)),
        ],
      ]),
    );
  }

  /// 基礎代謝與走路消耗不是使用者記錄的，但也算在當天消耗裡，所以列在明細最前面。
  List<Entry> _computedEntries(History h) {
    final d = h.dayDetail!;
    final today = DateTime.now();
    final isToday = h.start.year == today.year && h.start.month == today.month && h.start.day == today.day;
    final dayStart = DateTime(h.start.year, h.start.month, h.start.day);
    // 建立帳號當天的基礎代謝從註冊那一刻才開始算，不是全天
    final isSignupDay = dayStart == DateTime(h.signupDate.year, h.signupDate.month, h.signupDate.day);
    final bmrNote = isToday ? '截至目前' : (isSignupDay ? '從註冊起' : '全天');
    return [
      if (d.bmr > 0)
        Entry.computed(kind: 'bmr', name: '基礎代謝', kcal: -d.bmr, time: dayStart, subtitle: bmrNote),
      if (d.walkingSteps > 0 || d.stepsKcal > 0)
        Entry.computed(kind: 'steps', name: '步數', kcal: -d.stepsKcal, time: dayStart, subtitle: '${d.walkingSteps} 步（不含跑步）'),
    ];
  }

  Widget _day(History h) {
    final d = h.days.first;
    if (d.future) return const Padding(padding: EdgeInsets.all(24), child: Text('這一天還沒到'));
    if (d.beforeSignup) return const Padding(padding: EdgeInsets.all(24), child: Text('這一天還沒建立帳號'));
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(children: [
        _line('攝取', KcalText(d.intake!)),
        _line('消耗', KcalText(-d.burn!)),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 20),
          decoration: BoxDecoration(
            color: d.net! >= 0 ? context.appColors.limeSoft : context.appColors.redSoft,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Column(children: [
            Text('淨熱量', style: TextStyle(color: context.appColors.muted)),
            Text(signedKcal(d.net!), style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: kcalColor(d.net!, context.appColors))),
            Text('kcal', style: TextStyle(color: context.appColors.muted)),
          ]),
        ),
      ]),
    );
  }

  Widget _line(String label, Widget value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [Text(label, style: const TextStyle(fontSize: 15)), const Spacer(), value]),
      );

  Widget _week(History h) => Column(children: [
        SizedBox(height: 200, child: CustomPaint(size: Size.infinite, painter: _WeekPainter(h.days, context.appColors))),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _Legend(context.appColors.chartIntake, '攝取'),
          _Legend(context.appColors.chartBurn, '消耗'),
          _Legend(context.appColors.ink, '收支結果', round: true),
        ]),
      ]);

  Widget _month(History h) {
    final lead = h.start.weekday % 7; // 週日開頭
    const heads = ['日', '一', '二', '三', '四', '五', '六'];
    final today = DateTime.now();
    return Column(children: [
      GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        childAspectRatio: 0.85,
        children: [
          for (final w in heads)
            Center(child: Text(w, style: TextStyle(fontSize: 11, color: context.appColors.muted, fontWeight: FontWeight.w600))),
          for (var i = 0; i < lead; i++) const SizedBox(),
          for (final d in h.days) _dayCell(d, today),
        ],
      ),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _Legend(context.appColors.limeSoft, '攝取 > 消耗'),
        _Legend(context.appColors.redSoft, '消耗 > 攝取'),
      ]),
    ]);
  }

  Widget _dayCell(HistoryDay d, DateTime today) {
    final isToday = d.date.year == today.year && d.date.month == today.month && d.date.day == today.day;
    final net = d.net;
    // 未來和建立帳號以前的日子：沒有底色、灰字、不能點
    final bg = !d.hasData || net == null ? Colors.transparent : (net >= 0 ? context.appColors.limeSoft : context.appColors.redSoft);
    final fg = !d.hasData || net == null ? context.appColors.muted : kcalColor(net, context.appColors);
    return GestureDetector(
      onTap: !d.hasData
          ? null
          : () {
              _unit = 0;
              _anchor = d.date;
              _load();
            },
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: isToday ? Border.all(color: context.appColors.ink, width: 2) : d.future ? Border.all(color: context.appColors.line) : null,
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('${d.date.day}', style: TextStyle(fontWeight: FontWeight.w700, color: fg)),
          if (net != null) FittedBox(child: Text(signedKcal(net), style: TextStyle(fontSize: 9, color: fg))),
        ]),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend(this.color, this.label, {this.round = false});
  final Color color;
  final String label;
  final bool round;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(round ? 5 : 3)),
          ),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
        ]),
      );
}

/// 週長條圖：攝取往上（綠）、消耗往下（紅）、黑點為當天收支結果。
class _WeekPainter extends CustomPainter {
  _WeekPainter(this.days, this.colors);
  final AppPalette colors;
  final List<HistoryDay> days;

  @override
  void paint(Canvas canvas, Size size) {
    const labelH = 22.0;
    final chartH = size.height - labelH;
    final mid = chartH / 2;
    final maxV = days.fold<double>(500, (m, d) => math.max(m, math.max(d.intake ?? 0, d.burn ?? 0)));
    final scale = (mid - 6) / maxV;
    final slot = size.width / days.length;
    final barW = math.min(18.0, slot * 0.45);
    canvas.drawLine(Offset(0, mid), Offset(size.width, mid), Paint()..color = colors.ink..strokeWidth = 1);
    const heads = ['日', '一', '二', '三', '四', '五', '六'];
    final now = DateTime.now();

    for (var i = 0; i < days.length; i++) {
      final d = days[i];
      final cx = slot * (i + 0.5);
      final isToday = d.date.year == now.year && d.date.month == now.month && d.date.day == now.day;
      if (d.hasData) { // 未來和建立帳號以前的日子不畫長條
        final up = (d.intake ?? 0) * scale, down = (d.burn ?? 0) * scale;
        final r = Radius.circular(barW / 2.5);
        canvas.drawRRect(RRect.fromLTRBR(cx - barW / 2, mid - up, cx + barW / 2, mid, r),
            Paint()..color = isToday ? AppColors.lime : colors.chartIntake);
        canvas.drawRRect(RRect.fromLTRBR(cx - barW / 2, mid, cx + barW / 2, mid + down, r),
            Paint()..color = isToday ? colors.red : colors.chartBurn);
        canvas.drawCircle(Offset(cx, mid - (d.net ?? 0) * scale), 5, Paint()..color = colors.ink);
      }
      final tp = TextPainter(
        text: TextSpan(
          text: heads[d.date.weekday % 7],
          style: TextStyle(fontSize: 11, color: isToday ? colors.ink : colors.muted, fontWeight: isToday ? FontWeight.w700 : FontWeight.w400),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(cx - tp.width / 2, chartH + 6));
    }
  }

  @override
  bool shouldRepaint(_WeekPainter old) => old.days != days || old.colors != colors;
}
