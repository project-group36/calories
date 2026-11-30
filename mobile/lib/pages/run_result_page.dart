import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
import '../route_map.dart';
import '../theme.dart';
import '../widgets.dart';

/// ⑫ 運動結果。跑完直接帶入 [activity]；從列表或首頁明細進來時用 [activityId] 讀取。
class RunResultPage extends StatefulWidget {
  const RunResultPage({super.key, this.activity, this.activityId, this.tour = false})
      : assert(activity != null || activityId != null);
  final Activity? activity;
  final int? activityId;
  /// 新手教學模式：介紹完自動回上一頁。
  final bool tour;

  @override
  State<RunResultPage> createState() => _RunResultPageState();
}

class _RunResultPageState extends State<RunResultPage> {
  final _kStats = GlobalKey();
  final _kMap = GlobalKey();

  Activity? get activity => widget.activity;
  int? get activityId => widget.activityId;

  @override
  void initState() {
    super.initState();
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
              TourStep(
                target: _kStats,
                title: '運動結果（範例）',
                body: '距離、時間、消耗熱量和累計爬升，上坡會多算熱量。跑完也會自動加進首頁明細。',
              ),
              TourStep(target: _kMap, title: '路線地圖', body: '路線依配速上色：越慢越偏黃、越快越偏紅，並標出每公里。'),
            ]),
          ], backToHome: true); // 跑步介紹完直接回首頁，不一頁一頁退回去
    }
  }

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
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    final swim = a.type == 'swim';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${a.typeName}・${t.year}/${t.month}/${t.day}（${weekdays[t.weekday - 1]}）${hhmm(t)} 開始',
            style: TextStyle(color: context.appColors.muted)),
        Divider(color: context.appColors.line),
        Column(key: statsKey, crossAxisAlignment: CrossAxisAlignment.start, children: [
          // 游泳有填距離就以公尺為主，沒填就以時間為主；跑步、騎車以公里為主
          if (swim && a.distanceKm <= 0) ...[
            Text(duration(a.durationS),
                style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, height: 1)),
            Text('時間', style: TextStyle(color: context.appColors.muted)),
          ] else if (swim) ...[
            Text('${(a.distanceKm * 1000).round()}',
                style: const TextStyle(fontSize: 60, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, height: 1)),
            Text('公尺', style: TextStyle(color: context.appColors.muted)),
          ] else ...[
            Text(a.distanceKm.toStringAsFixed(2),
                style: const TextStyle(fontSize: 60, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, height: 1)),
            Text('公里', style: TextStyle(color: context.appColors.muted)),
          ],
          const SizedBox(height: 12),
          Row(children: [
            _stat(context, duration(a.durationS), '時間'),
            _stat(context, '${a.kcal.round()}', '卡路里', color: context.appColors.red),
            if (swim)
              _stat(context, a.intensityName ?? '—', '強度')
            else
              _stat(context, '${a.elevationGainM.round()} m', '累計爬升'),
          ]),
        ]),
        const SizedBox(height: 14),
        if (swim)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('游泳依強度與距離估算；沒有 GPS 地圖。', style: TextStyle(fontSize: 12, color: context.appColors.muted)),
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
                      child: Text('這次沒有記錄到有效的 GPS 路線', style: TextStyle(color: context.appColors.muted)),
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
