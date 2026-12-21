import 'package:calorie_app/language.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

/// 飲食建議：按「分析」才呼叫 AI（省額度），分析近 7 天的飲食給具體建議。
class AdvicePage extends StatefulWidget {
  const AdvicePage({super.key});
  @override
  State<AdvicePage> createState() => _AdvicePageState();
}

class _AdvicePageState extends State<AdvicePage> {
  DietAdviceResult? _result;
  bool _busy = false;
  Object? _error;

  Future<void> _analyze() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await Api.instance.dietAdvice();
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr.msgNutritionTips)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(tr.msgReviewTheLastDays, style: TextStyle(color: AppColors.muted)),
        const SizedBox(height: 4),
        Text(tr.msgAiSuggestionsAreFor, style: TextStyle(fontSize: 12, color: AppColors.muted)),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _analyze,
          icon: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.auto_awesome),
          label: Text(_busy ? tr.msgAnalyzing : (_result == null ? tr.msgAnalyze : tr.msgAnalyzeAgain)),
        ),
        if (_busy) ...[
          const SizedBox(height: 12),
          Text(tr.msgAiIsReviewingYour, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.muted)),
        ],
        if (_error != null) ...[
          const SizedBox(height: 16),
          AppCard(child: Text('$_error', style: const TextStyle(color: AppColors.red))),
        ],
        if (_result != null) ...[
          const SizedBox(height: 16),
          if (!_result!.hasData)
            AppCard(child: Text(_result!.message ?? tr.msgNotEnoughMealRecords, style: const TextStyle(color: AppColors.muted)))
          else
            ..._content(_result!),
        ],
      ]),
    );
  }

  List<Widget> _content(DietAdviceResult r) => [
        // 本週摘要
        AppCard(
          color: AppColors.limeSoft,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr.msgLastDays, style: TextStyle(fontSize: 12, color: AppColors.muted)),
            const SizedBox(height: 6),
            Row(children: [
              _stat(tr.msgAvgIntake, '${r.avgIntake}', AppColors.limeInk),
              _stat(tr.msgAvgBurn, '${r.avgBurn}', AppColors.red),
              _stat(tr.msgAvgNet, signedKcal(r.avgNet.toDouble()), kcalColor(r.avgNet.toDouble())),
            ]),
            const SizedBox(height: 4),
            Text(tr.msgDaysLogged((r.loggedDays).toString()) + (r.topFoods.isEmpty ? '' : tr.msgTopFoods(r.topFoods.take(3).join(', '))),
                style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          ]),
        ),
        const SizedBox(height: 16),
        if (r.overview.isNotEmpty) ...[
          Text(r.overview, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
        ],
        SectionLabel(tr.msgSuggestions),
        const SizedBox(height: 8),
        for (final s in r.suggestions) _bullet(Icons.check_circle, AppColors.limeInk, s),
        if (r.cautions.isNotEmpty) ...[
          const SizedBox(height: 12),
          SectionLabel(tr.msgWatchFor),
          const SizedBox(height: 8),
          for (final c in r.cautions) _bullet(Icons.error_outline, AppColors.red, c),
        ],
      ];

  Widget _stat(String label, String value, Color color) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color)),
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );

  Widget _bullet(IconData icon, Color color, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(height: 1.4))),
          ]),
        ),
      );
}
