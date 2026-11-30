import 'package:flutter/material.dart';

import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';
import 'run_page.dart';
import 'run_result_page.dart';
import 'swim_page.dart';

/// ⑤ 選擇運動：跑步、騎車（都有 GPS 地圖）、游泳（計時 + 強度）。
class SportPage extends StatefulWidget {
  const SportPage({super.key, this.tour = false});
  /// 新手教學模式：介紹完就自動回首頁，不會開始跑步。
  final bool tour;
  @override
  State<SportPage> createState() => _SportPageState();
}

class _SportPageState extends State<SportPage> {
  final _kRun = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
              TourStep(target: _kRun, tapTarget: true, title: '跑步', body: '用 GPS 記錄跑步路線，並依距離、速度和坡度計算消耗。'),
            ], open: () => const RunPage(tour: true)),
          ]);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('選擇運動')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('今天想做\n什麼運動？', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.25)),
          const SizedBox(height: 16),
          _tile(
            tileKey: _kRun,
            icon: Icons.directions_run,
            title: '跑步',
            subtitle: 'GPS 記錄路線，全台都有坡度修正',
            open: () => const RunPage(),
          ),
          const SizedBox(height: 12),
          _tile(
            icon: Icons.directions_bike,
            title: '騎車',
            subtitle: 'GPS 記錄路線，全台都有坡度修正',
            open: () => const RunPage(type: 'cycle'),
          ),
          const SizedBox(height: 12),
          _tile(
            icon: Icons.pool,
            title: '游泳',
            subtitle: '選強度計時，可輸入距離（無地圖）',
            open: () => const SwimPage(),
          ),
          const SizedBox(height: 12),
          Text('跑步、騎車依距離、速度與坡度計算；坡度來自內政部 20 公尺數值地形，全台皆可。游泳依強度與距離計算。',
              style: TextStyle(fontSize: 12, color: context.appColors.muted)),
        ]),
      );

  Widget _tile({
    Key? tileKey,
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget Function() open,
  }) =>
      Material(
        key: tileKey,
        color: context.appColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.lime, width: 2),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.all(14),
          leading: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(14)),
            child: Icon(icon, size: 28, color: AppColors.ink),
          ),
          title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          // 不直接 pushReplacement 運動頁：那樣開這頁的人（首頁）會在開始前就以為回來了而提早刷新，
          // 做完回首頁看不到這次運動。改成疊上運動頁，做完時運動頁把結果交回來，
          // 這頁再換成結果頁（此時運動已存好，首頁刷新就看得到）；沒做完就返回則一起關掉。
          onTap: () async {
            final nav = Navigator.of(context);
            final done = await nav.push<Activity>(MaterialPageRoute(builder: (_) => open()));
            if (done == null) {
              nav.pop();
            } else {
              nav.pushReplacement(MaterialPageRoute(builder: (_) => RunResultPage(activity: done)));
            }
          },
        ),
      );
}
