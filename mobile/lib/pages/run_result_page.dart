import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../route_map.dart';
import '../theme.dart';
import '../widgets.dart';

/// ⑫ 運動結果。跑完直接帶入 [activity]；從列表或首頁明細進來時用 [activityId] 讀取。
class RunResultPage extends StatelessWidget {
  const RunResultPage({super.key, this.activity, this.activityId}) : assert(activity != null || activityId != null);
  final Activity? activity;
  final int? activityId;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('運動結果'),
          // 剛跑完：返回直接回首頁 ①（跑步已加入明細）；從列表進來：回上一頁
          leading: BackButton(
            onPressed: () => activity != null
                ? Navigator.of(context).popUntil((r) => r.isFirst)
                : Navigator.of(context).pop(),
          ),
        ),
        body: activity != null
            ? _Body(activity!)
            : FutureBuilder(
                future: Api.instance.run(activityId!),
                builder: (context, snap) {
                  if (snap.hasError) return Center(child: Text('${snap.error}'));
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  return _Body(snap.data!);
                },
              ),
      );
}

class _Body extends StatelessWidget {
  const _Body(this.a);
  final Activity a;

  @override
  Widget build(BuildContext context) {
    final t = a.startedAt;
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${t.year}/${t.month}/${t.day}（${weekdays[t.weekday - 1]}）${hhmm(t)} 開始',
            style: const TextStyle(color: AppColors.muted)),
        const Divider(color: AppColors.line),
        Text(a.distanceKm.toStringAsFixed(2),
            style: const TextStyle(fontSize: 60, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, height: 1)),
        const Text('公里', style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 12),
        Row(children: [
          _stat(duration(a.durationS), '時間'),
          _stat('${a.kcal.round()}', '卡路里', color: AppColors.red),
          _stat('${a.elevationGainM.round()} m', '累計爬升'),
        ]),
        const SizedBox(height: 14),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: a.route.isEmpty
                ? Container(
                    color: AppColors.soft,
                    alignment: Alignment.center,
                    child: const Text('這次沒有記錄到有效的 GPS 路線', style: TextStyle(color: AppColors.muted)),
                  )
                : RouteMap(segments: toLatLng(a.route), times: toTimes(a.route)),
          ),
        ),
      ]),
    );
  }

  Widget _stat(String value, String label, {Color color = AppColors.ink}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );
}
