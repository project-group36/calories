import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../steps.dart';
import '../theme.dart';
import '../widgets.dart';
import 'entry_page.dart';
import 'recognize_page.dart';
import 'run_result_page.dart';
import 'settings_page.dart';
import 'sport_page.dart';

/// ① 首頁：收支圓環、基礎代謝、步數、明細。所有數字都來自 /summary/today。
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  Summary? _summary;
  Object? _error;
  StreamSubscription<int>? _stepsSub;
  Timer? _stepsDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    StepService.instance.start().then((_) => _refresh(uploadSteps: true));
    // 步數變化時，等走路停下 30 秒再上傳並重新整理，避免一直打 API
    _stepsSub = StepService.instance.stream.listen((_) {
      _stepsDebounce?.cancel();
      _stepsDebounce = Timer(const Duration(seconds: 30), () => _refresh(uploadSteps: true));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stepsSub?.cancel();
    _stepsDebounce?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh(uploadSteps: true);
  }

  Future<void> _refresh({bool uploadSteps = false}) async {
    if (uploadSteps) await StepService.instance.upload();
    try {
      final s = await Api.instance.today();
      if (mounted) {
        setState(() {
          _summary = s;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _refresh();
  }

  void _onTapEntry(Entry e) {
    if (e.kind == 'run') {
      _open(RunResultPage(activityId: e.id));
    } else if (e.editable) {
      _open(EntryPage(initialTab: e.kind == 'food' ? 0 : 1, editing: e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return Scaffold(
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          FloatingActionButton(
            heroTag: 'home-camera',
            tooltip: '拍照辨識',
            backgroundColor: AppColors.ink,
            foregroundColor: Colors.white,
            shape: const CircleBorder(),
            onPressed: () => _open(const RecognizePage()),
            child: const Icon(Icons.photo_camera_outlined),
          ),
          FloatingActionButton(
            heroTag: 'home-add',
            tooltip: '新增',
            backgroundColor: AppColors.lime,
            foregroundColor: AppColors.ink,
            shape: const CircleBorder(),
            onPressed: () => _open(const EntryPage(initialTab: 0)),
            child: const Icon(Icons.add, size: 28),
          ),
          FloatingActionButton(
            heroTag: 'home-sport',
            tooltip: '去運動',
            backgroundColor: AppColors.redSoft,
            foregroundColor: AppColors.red,
            shape: const CircleBorder(),
            onPressed: () => _open(const SportPage()),
            child: const Icon(Icons.directions_run),
          ),
        ]),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => _refresh(uploadSteps: true),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
            Row(children: [
              Expanded(
                child: Text('${now.month} 月 ${now.day} 日 星期${weekdays[now.weekday - 1]}',
                    style: const TextStyle(color: AppColors.muted)),
              ),
              IconButton.outlined(
                onPressed: () => _open(const SettingsPage()),
                icon: const Icon(Icons.settings_outlined),
                style: IconButton.styleFrom(backgroundColor: AppColors.card, side: const BorderSide(color: AppColors.line)),
              ),
            ]),
            const Text('今日熱量收支', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            if (_error != null && s == null)
              AppCard(child: Text('$_error', style: const TextStyle(color: AppColors.red)))
            else if (s == null)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
            else
              ..._content(s),
          ]),
        ),
      ),
    );
  }

  List<Widget> _content(Summary s) => [
        AppCard(
          color: AppColors.limeSoft,
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              _side('${s.intake.round()}', '攝取 kcal', AppColors.limeInk, CrossAxisAlignment.start),
              BalanceRing(intake: s.intake, burn: s.burn, net: s.net),
              _side('${s.burn.round()}', '消耗 kcal', AppColors.red, CrossAxisAlignment.end),
            ]),
            if (s.equivalentRunKm > 0) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: .75), borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  const Icon(Icons.directions_run, size: 16),
                  const SizedBox(width: 6),
                  const Text('約要跑步 '),
                  Text('${s.equivalentRunKm.toStringAsFixed(1)} km',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.limeInk)),
                  const Text(' 才消耗完'),
                ]),
              ),
            ],
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _mini('累計基礎代謝', signedKcal(-s.bmr), 'kcal · 依時間累加', AppColors.red)),
          const SizedBox(width: 8),
          Expanded(
            child: _mini(
              '今日步數',
              StepService.instance.permissionDenied ? '未授權' : '${s.steps} 步',
              '${signedKcal(-s.stepsKcal)} kcal',
              AppColors.ink,
            ),
          ),
        ]),
        if (!s.profileComplete)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('個人資料未填完，基礎代謝和步數熱量暫時是 0。', style: TextStyle(color: AppColors.red, fontSize: 12)),
          ),
        const SizedBox(height: 16),
        const SectionLabel('明細'),
        const SizedBox(height: 8),
        if (s.entries.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('今天還沒有紀錄。按下方 ＋ 新增，或用左下拍照、右下去運動。',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
          ),
        for (final e in s.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: EntryTile(
              entry: e,
              onTap: () => _onTapEntry(e),
              onDelete: () async {
                await Api.instance.deleteEntry(e);
                _refresh();
              },
            ),
          ),
      ];

  Widget _side(String value, String label, Color color, CrossAxisAlignment align) => SizedBox(
        width: 72,
        child: Column(crossAxisAlignment: align, children: [
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
          Text(label, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        ]),
      );

  Widget _mini(String label, String value, String sub, Color color) => AppCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
          Text(sub, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );
}
