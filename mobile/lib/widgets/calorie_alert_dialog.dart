import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

/// 今日熱量收支提醒的版面。呼叫端在符合提醒條件時傳入後端算出的淨熱量。
///
/// Week 13 門檻設計：台北時間 20:00 起，個人資料完整且當日至少有
/// 一筆飲食紀錄時，使用後端當日淨熱量（已記攝取減截至目前的消耗）。
/// 淨熱量 ≥ 500 kcal 為盈餘，≤ −500 kcal 為赤字，含門檻值。
/// 判斷採原始數值，四捨五入僅用於顯示。每帳號每個台北日期最多提醒一次。
class CalorieAlertDialog extends StatelessWidget {
  const CalorieAlertDialog({super.key, required this.netKcal});

  final double netKcal;

  @override
  Widget build(BuildContext context) {
    final surplus = netKcal > 0;
    return AlertDialog(
      backgroundColor: AppColors.card,
      scrollable: true,
      icon: CircleAvatar(
        radius: 24,
        backgroundColor: AppColors.limeSoft,
        child: Icon(
          surplus ? Icons.trending_up_rounded : Icons.trending_down_rounded,
          color: AppColors.limeInk,
        ),
      ),
      title: Text(surplus ? '今日熱量收支為盈餘' : '今日熱量收支為赤字'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.ground,
              border: Border.all(color: AppColors.limeSoft),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '淨熱量 ${signedKcal(netKcal)} kcal',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 8),
          const Text('這是截至目前的估算。你可以回首頁看看今天的飲食和活動是否已記完整。'),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
    );
  }
}
