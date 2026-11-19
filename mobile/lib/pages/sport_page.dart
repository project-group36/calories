import 'package:flutter/material.dart';

import '../theme.dart';
import 'run_page.dart';

/// ⑤ 選擇運動：目前只有跑步。
class SportPage extends StatelessWidget {
  const SportPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('選擇運動')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('今天想做\n什麼運動？', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.25)),
          const SizedBox(height: 16),
          Material(
            color: AppColors.card,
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
              // 不用 pushReplacement：那樣開這頁的人（首頁）會在跑步「開始前」就以為回來了而提早刷新，
              // 跑完回首頁看不到這次跑步。改成疊上跑步頁，回來時再把這頁一起關掉。
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RunPage()));
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ),
          const SizedBox(height: 12),
          const Text('消耗熱量依距離、速度與坡度計算。坡度來自內政部 20 公尺數值地形資料。',
              style: TextStyle(fontSize: 12, color: AppColors.muted)),
        ]),
      );
}
