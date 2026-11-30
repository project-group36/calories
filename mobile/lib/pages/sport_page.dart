import 'package:flutter/material.dart';

import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';
import 'run_page.dart';
import 'run_result_page.dart';

/// ⑤ 選擇運動：目前只有跑步。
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
          Material(
            key: _kRun,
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
                child: const Icon(Icons.directions_run, size: 28, color: AppColors.ink),
              ),
              title: const Text('跑步', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              subtitle: const Text('GPS 記錄路線，含校園坡度修正'),
              trailing: const Icon(Icons.chevron_right),
              // 不直接 pushReplacement 跑步頁：那樣開這頁的人（首頁）會在跑步「開始前」就以為回來了而提早刷新，
              // 跑完回首頁看不到這次跑步。改成疊上跑步頁，跑完時跑步頁把結果交回來，
              // 這頁再換成結果頁（此時跑步已存好，首頁刷新就看得到）；沒跑完就返回則一起關掉。
              onTap: () async {
                final nav = Navigator.of(context);
                final run = await nav.push<Activity>(MaterialPageRoute(builder: (_) => const RunPage()));
                if (run == null) {
                  nav.pop();
                } else {
                  nav.pushReplacement(MaterialPageRoute(builder: (_) => RunResultPage(activity: run)));
                }
              },
            ),
          ),
          const SizedBox(height: 12),
          Text('消耗熱量依距離、速度與坡度計算。坡度來自內政部 20 公尺數值地形資料。',
              style: TextStyle(fontSize: 12, color: context.appColors.muted)),
        ]),
      );
}
