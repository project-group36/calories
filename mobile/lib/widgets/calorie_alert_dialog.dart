import 'package:calorie_app/language.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

/// 今日熱量收支提醒的版面。淨熱量由後端提供。
class CalorieAlertDialog extends StatelessWidget {
  const CalorieAlertDialog(
      {super.key, required this.netKcal, this.outOfRange = false});

  final double netKcal;
  final bool outOfRange;

  @override
  Widget build(BuildContext context) {
    final (title, icon) = switch (netKcal) {
      > 0 => (tr.msgCalorieSurplusToday, Icons.trending_up_rounded),
      < 0 => (tr.msgCalorieDeficitToday, Icons.trending_down_rounded),
      _ => (tr.msgBalancedToday, Icons.horizontal_rule_rounded),
    };
    return AlertDialog(
      backgroundColor: context.appColors.card,
      scrollable: true,
      icon: CircleAvatar(
        radius: 24,
        backgroundColor: context.appColors.limeSoft,
        child: Icon(
          icon,
          color: context.appColors.limeInk,
        ),
      ),
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: context.appColors.ground,
              border: Border.all(color: context.appColors.limeSoft),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              tr.msgNetKcal((signedKcal(netKcal)).toString()),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (outOfRange) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: context.appColors.red),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(tr.msgOutsideYourTargetRange,
                        style: TextStyle(color: context.appColors.red))),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text(tr.msgThisEstimateReflectsYour),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr.msgGotIt),
        ),
      ],
    );
  }
}
