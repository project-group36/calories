import 'package:calorie_app/language.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';

/// ⑪ 公式列表。內容由後端 /formulas 提供。
class FormulasPage extends StatefulWidget {
  const FormulasPage({super.key});
  @override
  State<FormulasPage> createState() => _FormulasPageState();
}

class _FormulasPageState extends State<FormulasPage> {
  final _future = Api.instance.formulas();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr.msgFormulas)),
        body: FutureBuilder<List<Formula>>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) return Center(child: Text('${snap.error}'));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            return ListView(padding: const EdgeInsets.all(16), children: [
              for (final (_, f) in snap.data!.indexed)
                Container(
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
