import 'package:calorie_app/language.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../route_map.dart';
import '../theme.dart';
import '../widgets.dart';

/// ⑫ 運動結果。跑完直接帶入 [activity]；從列表或首頁明細進來時用 [activityId] 讀取。
class RunResultPage extends StatefulWidget {
  const RunResultPage({super.key, this.activity, this.activityId})
      : assert(activity != null || activityId != null);
  final Activity? activity;
  final int? activityId;

  @override
  State<RunResultPage> createState() => _RunResultPageState();
}

class _RunResultPageState extends State<RunResultPage> {
  final _kStats = GlobalKey();
  final _kMap = GlobalKey();

  Activity? get activity => widget.activity;
  int? get activityId => widget.activityId;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(tr.msgWorkoutSummary),
          // 剛跑完：返回直接回首頁 ①（跑步已加入明細）；從列表進來：回上一頁
          leading: BackButton(
            onPressed: () => activity != null
                ? Navigator.of(context).popUntil((r) => r.isFirst)
                : Navigator.of(context).pop(),
          ),
        ),
        body: activity != null
            ? _Body(activity!, statsKey: _kStats, mapKey: _kMap)
            : FutureBuilder(
                future: Api.instance.run(activityId!),
                builder: (context, snap) {
                  if (snap.hasError) return Center(child: Text('${snap.error}'));
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  return _Body(snap.data!, statsKey: _kStats, mapKey: _kMap);
                },
              ),
      );
}

class _Body extends StatelessWidget {
  const _Body(this.a, {this.statsKey, this.mapKey});
  final Activity a;
  final Key? statsKey, mapKey;

  @override
  Widget build(BuildContext context) {
    final t = a.startedAt;
    final weekdays = [tr.msgMon, tr.msgTue, tr.msgWed, tr.msgThu, tr.msgFri, tr.msgSat, tr.msgSun];
    final swim = a.type == 'swim';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr.msgWorkoutStart((a.typeName).toString(), (t.year).toString(), (t.month).toString(), (t.day).toString(), (weekdays[t.weekday - 1]).toString(), (hhmm(t)).toString()),
            style: TextStyle(color: context.appColors.muted)),
        Divider(color: context.appColors.line),
        Column(key: statsKey, crossAxisAlignment: CrossAxisAlignment.start, children: [
          // 游泳有填距離就以公尺為主，沒填就以時間為主；跑步、騎車以公里為主
          if (swim && a.distanceKm <= 0) ...[
            Text(duration(a.durationS),
                style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, height: 1)),
            Text(tr.msgTime, style: TextStyle(color: context.appColors.muted)),
          ] else if (swim) ...[
            Text('${(a.distanceKm * 1000).round()}',
                style: const TextStyle(fontSize: 60, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, height: 1)),
            Text(tr.msgM, style: TextStyle(color: context.appColors.muted)),
          ] else ...[
            Text(a.distanceKm.toStringAsFixed(2),
                style: const TextStyle(fontSize: 60, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, height: 1)),
            Text(tr.kilometers, style: TextStyle(color: context.appColors.muted)),
          ],
          const SizedBox(height: 12),
          Row(children: [
            _stat(context, duration(a.durationS), tr.msgTime),
            _stat(context, '${a.kcal.round()}', tr.msgCalories, color: context.appColors.red),
            if (swim)
              _stat(context, a.intensityName ?? '—', tr.msgIntensity)
            else
              _stat(context, '${a.elevationGainM.round()} m', tr.msgElevationGain),
          ]),
        ]),
        const SizedBox(height: 14),
        if (swim)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr.msgSwimmingEstimatesUseIntensity, style: TextStyle(fontSize: 12, color: context.appColors.muted)),
          )
        else
          Expanded(
            key: mapKey,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: a.route.isEmpty
                  ? Container(
                      color: context.appColors.soft,
                      alignment: Alignment.center,
                      child: Text(tr.msgNoValidGpsRoute, style: TextStyle(color: context.appColors.muted)),
                    )
                  : RouteMap(segments: toLatLng(a.route), times: toTimes(a.route)),
            ),
          ),
      ]),
    );
  }

  Widget _stat(BuildContext context, String value, String label, {Color? color}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color ?? context.appColors.ink)),
          Text(label, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
        ]),
      );
}
