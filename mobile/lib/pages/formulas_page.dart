import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';

/// ⑪ 公式列表。內容由後端 /formulas 提供。
class FormulasPage extends StatefulWidget {
  const FormulasPage({super.key, this.tour = false});
  /// 新手教學模式：介紹完自動回上一頁。
  final bool tour;
  @override
  State<FormulasPage> createState() => _FormulasPageState();
}

class _FormulasPageState extends State<FormulasPage> {
  final _future = Api.instance.formulas();
  final _kFirst = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
              TourStep(
                target: _kFirst,
                title: '計算公式',
                body: 'BMI、基礎代謝、步數和跑步熱量，每個數字怎麼算的都列在這裡，往下滑可以看全部。',
              ),
            ]),
          ]);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('計算公式')),
        body: FutureBuilder<List<Formula>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) return Center(child: Text('${snap.error}'));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            return ListView(padding: const EdgeInsets.all(16), children: [
              for (final (i, f) in snap.data!.indexed)
                Container(
                  key: i == 0 ? _kFirst : null,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: context.appColors.card, borderRadius: BorderRadius.circular(16)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (f.formula.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: context.appColors.soft, borderRadius: BorderRadius.circular(8)),
                        child: Text(f.formula, style: const TextStyle(fontSize: 13, height: 1.5)),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(f.note, style: TextStyle(fontSize: 12, color: context.appColors.muted, height: 1.5)),
                  ]),
                ),
            ]);
          },
        ),
      );
}
