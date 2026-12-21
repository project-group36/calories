import 'package:calorie_app/language.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../route_map.dart';
import '../theme.dart';
import '../widgets.dart';
import 'run_result_page.dart';

/// ⑬ 運動紀錄列表，點一筆進入 ⑫。
class RunListPage extends StatelessWidget {
  const RunListPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr.msgRecentWorkouts)),
        body: FutureBuilder<List<Activity>>(
          future: Api.instance.runs(),
          builder: (context, snap) {
            if (snap.hasError) return Center(child: Text('${snap.error}'));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final runs = snap.data!;
            if (runs.isEmpty) {
              return Center(child: Text(tr.msgNoWorkoutsYet, style: TextStyle(color: context.appColors.muted)));
            }
            return ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: runs.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, i) => _RunCard(runs[i]),
            );
          },
        ),
      );
}

class _RunCard extends StatelessWidget {
  const _RunCard(this.a);
  final Activity a;

  @override
  Widget build(BuildContext context) {
    final t = a.startedAt;
    final weekdays = [tr.msgMon, tr.msgTue, tr.msgWed, tr.msgThu, tr.msgFri, tr.msgSat, tr.msgSun];
    return Material(
      color: context.appColors.card,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RunResultPage(activityId: a.id))),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: a.route.isEmpty
                      ? Container(
                          color: context.appColors.soft,
                          child: Icon(_icon(a.type), color: context.appColors.muted),
                        )
                      : IgnorePointer(child: RouteMap(segments: toLatLng(a.route), times: toTimes(a.route), interactive: false, showEnds: false, fitPadding: 4)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${a.typeName} · ${t.year}/${t.month}/${t.day}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(tr.msgWorkoutDate((weekdays[t.weekday - 1]).toString(), (hhmm(t)).toString()), style: TextStyle(fontSize: 11, color: context.appColors.muted)),
                ]),
              ),
              Icon(Icons.chevron_right, color: context.appColors.muted),
            ]),
            Divider(color: context.appColors.line),
            Row(children: [
              // 游泳有距離顯示公尺、沒距離顯示「—」；跑步、騎車顯示公里
              if (a.type == 'swim')
                _stat(context, a.distanceKm > 0 ? '${(a.distanceKm * 1000).round()}' : '—', a.distanceKm > 0 ? tr.msgM : tr.msgDistance)
              else
                _stat(context, a.distanceKm.toStringAsFixed(2), tr.kilometers),
              _stat(context, '${a.kcal.round()}', tr.msgCalories, color: context.appColors.red),
              _stat(context, duration(a.durationS), tr.msgTime),
            ]),
          ]),
        ),
      ),
    );
  }

  IconData _icon(String type) => switch (type) {
        'cycle' => Icons.directions_bike,
        'swim' => Icons.pool,
        _ => Icons.directions_run,
      };

  Widget _stat(BuildContext context, String v, String label, {Color? color}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(v, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color ?? context.appColors.ink)),
          Text(label, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
        ]),
      );
}
