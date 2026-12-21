import 'package:calorie_app/language.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'models.dart';
import 'theme.dart';

/// 熱量文字：正數綠色加「+」，負數紅色加「−」。全 App 共用同一規則。
String signedKcal(num v) => v.round() > 0
    ? '+${v.round()}'
    : v.round() < 0
        ? '−${v.abs().round()}'
        : '0';
Color kcalColor(num v, [AppPalette colors = AppPalette.light]) => v.round() > 0
    ? colors.limeInk
    : v.round() < 0
        ? colors.red
        : colors.muted;

String hhmm(DateTime t) {
  final h = t.hour, m = t.minute.toString().padLeft(2, '0');
  final period = h < 11 ? tr.msgAm : h < 13 ? tr.msgNoon : h < 18 ? tr.msgPm : tr.msgEvening;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$period $h12:$m';
}

String duration(double seconds) {
  final s = seconds.round();
  return '${s ~/ 3600}:${(s % 3600 ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
}

void showError(BuildContext context, Object e) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));

class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(14), this.color});
  final Widget child;
  final EdgeInsets padding;
  final Color? color;
  @override
  Widget build(BuildContext context) =>
      Container(padding: padding, decoration: BoxDecoration(color: color ?? context.appColors.card, borderRadius: BorderRadius.circular(18)), child: child);
}

class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, required this.positive, this.size = 34});
  final IconData icon;
  final bool positive;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: positive ? context.appColors.limeSoft : context.appColors.redSoft,
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: Icon(icon, size: size * 0.55, color: positive ? context.appColors.limeInk : context.appColors.red),
      );
}

IconData entryIcon(String kind) => switch (kind) {
      'food' => Icons.restaurant,
      'run' => Icons.directions_run,
      'steps' => Icons.directions_walk,
      'bmr' => Icons.favorite_border,
      _ => Icons.local_fire_department,
    };

/// 明細的一筆（① ③ ④ 共用）。可刪除的項目左滑刪除。
class EntryTile extends StatelessWidget {
  const EntryTile({super.key, required this.entry, this.onTap, this.onDelete});
  final Entry entry;
  final VoidCallback? onTap;
  final Future<void> Function()? onDelete;

  @override
  Widget build(BuildContext context) {
    final tile = Material(
      color: context.appColors.card,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            IconTile(entryIcon(entry.kind), positive: entry.kcal >= 0),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(entry.name, style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(entry.subtitle ?? hhmm(entry.time), style: TextStyle(fontSize: 11, color: context.appColors.muted)),
              ]),
            ),
            KcalText(entry.kcal),
          ]),
        ),
      ),
    );
    if (!entry.deletable || onDelete == null) return tile;
    return Dismissible(
      key: ValueKey('${entry.kind}-${entry.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(color: AppColors.red, borderRadius: BorderRadius.circular(16)),
        child: Text(tr.msgDelete, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      ),
      confirmDismiss: (_) async {
        try {
          await onDelete!();
          return true;
        } catch (e) {
          if (context.mounted) showError(context, e);
          return false;
        }
      },
      child: tile,
    );
  }
}

class KcalText extends StatelessWidget {
  const KcalText(this.kcal, {super.key, this.size = 14});
  final num kcal;
  final double size;
  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          TextSpan(text: signedKcal(kcal), style: TextStyle(fontSize: size, fontWeight: FontWeight.w700)),
          TextSpan(text: ' kcal', style: TextStyle(fontSize: size * 0.72, fontWeight: FontWeight.w500)),
        ]),
        style: TextStyle(color: kcalColor(kcal, context.appColors), fontFeatures: const [FontFeature.tabularFigures()]),
      );
}

/// 膠囊形切換（③④ 攝取／消耗、⑨ 登入／註冊、⑩ 日週月）。
class Segmented extends StatelessWidget {
  const Segmented({super.key, required this.labels, required this.index, required this.onChanged});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: context.appColors.soft, borderRadius: BorderRadius.circular(999)),
        child: Row(children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: i == index ? context.appColors.ink : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(labels[i],
                      textAlign: TextAlign.center,
                      style: TextStyle(fontWeight: FontWeight.w600, color: i == index ? context.appColors.onInk : context.appColors.muted)),
                ),
              ),
            ),
        ]),
      );
}

/// ③④ 共用數字鍵盤。左下角鍵由 [leftKey] 決定（拍照或去運動）。
class NumberPad extends StatelessWidget {
  const NumberPad({super.key, required this.onKey, required this.onOk, required this.leftKey});
  final ValueChanged<String> onKey; // '0'-'9' '.' 'del' 'ac'
  final VoidCallback onOk;
  final Widget leftKey;

  Widget _key(BuildContext context, String label, {Color? bg, Widget? child, VoidCallback? onTap}) => Material(
        color: bg ?? context.appColors.card,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap ?? () => onKey(label),
          child: Center(child: child ?? Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const gap = 8.0;
    Widget row(List<Widget> keys) => Expanded(
          child: Row(children: [for (final k in keys) ...[Expanded(child: k), if (k != keys.last) const SizedBox(width: gap)]]),
        );
    return SizedBox(
      height: 4 * 46 + 3 * gap,
      child: Row(children: [
        Expanded(
          flex: 3,
          child: Column(children: [
            row([_key(context, '7'), _key(context, '8'), _key(context, '9')]),
            const SizedBox(height: gap),
            row([_key(context, '4'), _key(context, '5'), _key(context, '6')]),
            const SizedBox(height: gap),
            row([_key(context, '1'), _key(context, '2'), _key(context, '3')]),
            const SizedBox(height: gap),
            row([leftKey, _key(context, '0'), _key(context, '.')]),
          ]),
        ),
        const SizedBox(width: gap),
        Expanded(
          child: Column(children: [
            Expanded(child: _key(context, 'del', bg: context.appColors.soft, child: const Icon(Icons.backspace_outlined, size: 20))),
            const SizedBox(height: gap),
            Expanded(child: _key(context, 'ac', bg: context.appColors.soft, child: const Text('AC', style: TextStyle(fontWeight: FontWeight.w700)))),
            const SizedBox(height: gap),
            Expanded(
              flex: 2,
              child: _key(context, 'ok', bg: AppColors.lime, onTap: onOk,
                  child: const Text('OK', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink))),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// 首頁圓環：綠色弧為攝取、紅色弧為消耗的比例，中間顯示淨熱量。
class BalanceRing extends StatelessWidget {
  const BalanceRing({super.key, required this.intake, required this.burn, required this.net});
  final double intake, burn, net;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 120,
        height: 120,
        child: CustomPaint(
          painter: _RingPainter(intake, burn, context.appColors),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(signedKcal(net), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kcalColor(net, context.appColors))),
              Text(tr.msgNetKcalAlt, style: TextStyle(fontSize: 10, color: context.appColors.muted)),
            ]),
          ),
        ),
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.intake, this.burn, this.colors);
  final AppPalette colors;
  final double intake, burn;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final ring = rect.deflate(8);
    Paint p(Color c) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(ring, 0, math.pi * 2, false, p(colors.card));
    final total = intake + burn;
    if (total <= 0) return;
    const gap = 0.12;
    final sweepIn = math.max(0.0, math.pi * 2 * intake / total - gap);
    final sweepOut = math.max(0.0, math.pi * 2 * burn / total - gap);
    const start = -math.pi / 2;
    if (sweepIn > 0) canvas.drawArc(ring, start + gap / 2, sweepIn, false, p(AppColors.lime));
    if (sweepOut > 0) canvas.drawArc(ring, start + gap / 2 + sweepIn + gap, sweepOut, false, p(colors.red));
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.intake != intake || old.burn != burn || old.colors != colors;
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(text,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.appColors.muted, letterSpacing: .5));
}

/// 使用者頭像：有上傳就顯示照片，沒有就顯示名字最後一個字。
class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.profile, this.radius = 26});
  final Profile? profile;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final initial = p == null || p.displayName.isEmpty ? '' : p.displayName.characters.last;
    final fallback = CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.lime,
      child: Text(initial, style: TextStyle(fontSize: radius * 0.7, fontWeight: FontWeight.w800, color: AppColors.ink)),
    );
    if (p?.avatarVersion == null) return fallback;
    return FutureBuilder(
      key: ValueKey(p!.avatarVersion),
      future: Api.instance.avatar(p.avatarVersion),
      initialData: Api.instance.cachedAvatar(p.avatarVersion), // 已下載過就不閃一下預設頭像
      builder: (context, snap) => snap.data == null
          ? fallback
          : CircleAvatar(radius: radius, backgroundColor: context.appColors.soft, backgroundImage: MemoryImage(snap.data!)),
    );
  }
}
