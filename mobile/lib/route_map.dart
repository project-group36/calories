import 'package:calorie_app/language.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'theme.dart';

/// 跑步地圖：淺色底圖（內政部國土測繪中心「臺灣通用電子地圖」不含等高線版，免 API Key、中文地名），
/// 路線依配速上色（紅＝慢、黃＝平均、綠＝快）、白色外框、每公里標示，綠點起點、紅點終點。
class RouteMap extends StatelessWidget {
  const RouteMap({
    super.key,
    required this.segments,
    this.times,
    this.current,
    this.center,
    this.fit = true,
    this.interactive = true,
    this.showEnds = true,
    this.controller,
    this.fitPadding = 28,
  });

  /// 自動縮放到整條路線時，四周留白（縮圖要用很小的值，否則比圖還大會縮放失敗）
  final double fitPadding;

  final List<List<LatLng>> segments;

  /// 每個點的時間（UNIX 秒），和 [segments] 一一對應；有的話路線依配速上色
  final List<List<double>>? times;
  final LatLng? current;
  final LatLng? center;
  final bool fit, interactive, showEnds;
  final MapController? controller;

  static const nthu = LatLng(24.7961, 120.9967);
  /// 配速顏色：連續光譜，越慢越偏黃、越快越偏紅（中間經過橘色）
  static const slow = Color(0xFFF7D046), fast = Color(0xFFE0362C);
  static final mid = paceColor(0.5);
  static const start = Color(0xFF34C759), end = Color(0xFFE5483B), here = Color(0xFF3FA9D9);

  @override
  Widget build(BuildContext context) {
    final all = segments.expand((s) => s).toList();
    final canFit = fit && all.length >= 2;
    final drawn = segments.where((s) => s.length >= 2).toList();
    final colored = _paceLines();
    final width = interactive ? 6.0 : 3.5;
    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        initialCenter: center ?? (all.isNotEmpty ? all.last : nthu),
        initialZoom: 16,
        initialCameraFit: canFit
            ? CameraFit.bounds(bounds: LatLngBounds.fromPoints(all), padding: EdgeInsets.all(fitPadding))
            : null,
        interactionOptions: InteractionOptions(flags: interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://wmts.nlsc.gov.tw/wmts/EMAP6/default/GoogleMapsCompatible/{z}/{y}/{x}',
          maxNativeZoom: 18,
          userAgentPackageName: 'tw.group36.calorie_app',
        ),
        // 白色外框：先畫一條比較粗的白線墊底
        PolylineLayer(polylines: [
          for (final s in drawn)
            Polyline(points: s, strokeWidth: width + 4, color: Colors.white.withValues(alpha: 0.9), strokeCap: StrokeCap.round, strokeJoin: StrokeJoin.round),
        ]),
        PolylineLayer(polylines: [
          if (colored != null)
            ...colored
          else
            for (final s in drawn)
              Polyline(points: s, strokeWidth: width, color: mid, strokeCap: StrokeCap.round, strokeJoin: StrokeJoin.round),
        ]),
        if (interactive) MarkerLayer(markers: _kmMarkers(context.appColors)),
        MarkerLayer(markers: [
          if (showEnds && all.isNotEmpty) _dot(all.first, start),
          if (showEnds && all.length >= 2 && current == null) _dot(all.last, end),
          if (current != null) _dot(current!, here, size: 22),
        ]),
        if (interactive && colored != null)
          const Positioned(left: 10, top: 10, child: _PaceLegend()),
        if (interactive)
          RichAttributionWidget(attributions: [
            TextSourceAttribution(tr.msgTaiwanEMapNlsc),
          ]),
      ],
    );
  }

  /// 依配速切成多條小線段。每段的速度取前後約 [smoothS] 秒的平均，避免 GPS 抖動讓顏色亂跳；
  /// 顏色看「比這次的平均配速快或慢多少」：慢 [spread] 以上全紅、快 [spread] 以上全綠，
  /// 所以配速穩定的跑步整條是黃色，不會因為一點點誤差被放大成紅綠相間。
  static const smoothS = 30.0, spread = 0.25;

  List<Polyline>? _paceLines() {
    final ts = times;
    if (ts == null || ts.length != segments.length) return null;
    const dist = Distance();
    final speeds = <List<double>>[];
    var totalD = 0.0, totalT = 0.0;
    for (var k = 0; k < segments.length; k++) {
      final s = segments[k], t = ts[k];
      if (t.length != s.length) return null;
      final cum = [0.0];
      for (var i = 1; i < s.length; i++) {
        cum.add(cum.last + dist(s[i - 1], s[i]));
      }
      if (s.length >= 2) {
        totalD += cum.last;
        totalT += t.last - t.first;
      }
      speeds.add([
        for (var i = 0; i + 1 < s.length; i++)
          () {
            var a = i, b = i + 1;
            while (t[b] - t[a] < smoothS && (a > 0 || b < s.length - 1)) {
              if (a > 0) a--;
              if (b < s.length - 1 && t[b] - t[a] < smoothS) b++;
            }
            final dt = t[b] - t[a];
            return dt > 0 ? (cum[b] - cum[a]) / dt : double.nan;
          }(),
      ]);
    }
    if (totalT <= 0 || totalD <= 0) return null;
    final avg = totalD / totalT;
    const buckets = 48; // 分很多階，顏色才會連續漸變
    final width = interactive ? 6.0 : 3.5;
    final lines = <Polyline>[];
    for (var k = 0; k < segments.length; k++) {
      final s = segments[k], v = speeds[k];
      var run = <LatLng>[];
      int? cur;
      for (var i = 0; i < v.length; i++) {
        final x = v[i].isFinite ? (0.5 + (v[i] / avg - 1) / (2 * spread)).clamp(0.0, 1.0) : 0.5;
        final bucket = (x * (buckets - 1)).round();
        if (bucket != cur && run.length >= 2) {
          lines.add(_line(run, cur!, buckets, width));
          run = [run.last];
        }
        if (run.isEmpty) run.add(s[i]);
        run.add(s[i + 1]);
        cur = bucket;
      }
      if (run.length >= 2) lines.add(_line(run, cur!, buckets, width));
    }
    return lines;
  }

  static Polyline _line(List<LatLng> pts, int bucket, int buckets, double width) => Polyline(
        points: pts,
        strokeWidth: width,
        color: paceColor(bucket / (buckets - 1)),
        strokeCap: StrokeCap.round,
        strokeJoin: StrokeJoin.round,
      );

  /// 0＝慢（黃）、0.5＝平均（橘）、1＝快（紅）。用色相（HSV）內插，黃 → 橘 → 紅是一條連續的光譜。
  static Color paceColor(double x) =>
      HSVColor.lerp(HSVColor.fromColor(slow), HSVColor.fromColor(fast), x.clamp(0.0, 1.0))!.toColor();

  /// 每滿 1 公里放一個「N 公里」標籤（暫停分段之間不算距離，和後端一致）
  List<Marker> _kmMarkers(AppPalette colors) {
    const dist = Distance();
    final out = <Marker>[];
    var total = 0.0;
    var next = 1000.0;
    for (final s in segments) {
      for (var i = 1; i < s.length; i++) {
        final d = dist(s[i - 1], s[i]);
        while (d > 0 && total + d >= next) {
          final f = (next - total) / d;
          final p = LatLng(s[i - 1].latitude + (s[i].latitude - s[i - 1].latitude) * f,
              s[i - 1].longitude + (s[i].longitude - s[i - 1].longitude) * f);
          out.add(_kmLabel(p, (next / 1000).round(), colors));
          next += 1000;
        }
        total += d;
      }
    }
    return out;
  }

  static Marker _kmLabel(LatLng p, int km, AppPalette colors) => Marker(
        point: p,
        width: 80,
        height: 28,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: colors.card,
              borderRadius: BorderRadius.circular(14),
              boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 1))],
            ),
            child: Text(tr.msgKmAlt((km).toString()), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: colors.ink)),
          ),
        ),
      );

  static Marker _dot(LatLng p, Color c, {double size = 18}) => Marker(
        point: p,
        width: size,
        height: size,
        child: Container(
          decoration: BoxDecoration(
            color: c,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 3, offset: Offset(0, 1))],
          ),
        ),
      );
}

class _PaceLegend extends StatelessWidget {
  const _PaceLegend();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: context.appColors.card.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 4)],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(tr.msgSlow, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
          const SizedBox(width: 6),
          Container(
            width: 64,
            height: 6,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              gradient: LinearGradient(colors: [for (var i = 0; i <= 8; i++) RouteMap.paceColor(i / 8)]),
            ),
          ),
          const SizedBox(width: 6),
          Text(tr.msgFast, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
        ]),
      );
}

List<List<LatLng>> toLatLng(List<List<List<double>>> route) =>
    route.map((seg) => seg.map((p) => LatLng(p[0], p[1])).toList()).toList();

/// 路線每個點的時間；舊資料或缺時間就回傳 null（地圖改用單一顏色）
List<List<double>>? toTimes(List<List<List<double>>> route) =>
    route.every((seg) => seg.every((p) => p.length >= 3)) ? route.map((seg) => seg.map((p) => p[2]).toList()).toList() : null;
