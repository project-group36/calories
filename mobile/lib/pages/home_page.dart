import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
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
  // 「還要運動多少才消耗完」目前選的運動種類與游泳強度
  String _eqType = 'run'; // run | cycle | swim
  String _swimIntensity = 'moderate';
  StreamSubscription<int>? _stepsSub;
  Timer? _stepsDebounce;
  bool _tourChecked = false;
  final _kSettings = GlobalKey();
  final _kRing = GlobalKey();
  final _kDaily = GlobalKey();
  final _kList = GlobalKey();
  final _kCamera = GlobalKey();
  final _kAdd = GlobalKey();
  final _kSport = GlobalKey();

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
    if (state == AppLifecycleState.resumed) {
      // 回到 App 時先重新檢查 Health Connect（使用者可能剛從商店裝好），再上傳步數
      StepService.instance.reconnectHealthConnect().then((_) => _refresh(uploadSteps: true));
    }
  }

  /// 手機沒有 Health Connect 時，提醒使用者去安裝。按「先不要」就繼續用手機計步器。
  /// [auto] 為 true 是開 App 時自動提醒：使用者按過「先不要」就不再跳；
  /// 點「今日步數」卡片打開時（auto = false）則一定會顯示。
  Future<void> _askInstallHealthConnect({bool auto = true}) async {
    final steps = StepService.instance;
    if (auto ? !await steps.shouldAskInstall() : !steps.healthConnectInstallable) return;
    if (!mounted) return;
    final install = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('安裝 Health Connect？'),
        content: const Text(
          '安裝 Google 的「Health Connect」後，App 可以讀到你一整天的步數，'
          '包含沒打開 App 時走的路。\n\n'
          '不安裝的話，步數只會從每天第一次打開 App 開始計算。'
          '之後想安裝，點首頁的「今日步數」就可以。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('先不要')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('去安裝')),
        ],
      ),
    );
    if (install == true) {
      await steps.openInstallPage(); // 打開 Play 商店；裝好回來時由 didChangeAppLifecycleState 接手
    } else {
      await steps.declineInstall();
    }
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
        _maybeStartTour();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// 第一次進首頁、資料載入完成後才開始教學，這樣圓環和明細都已經畫好，可以框出位置。
  Future<void> _maybeStartTour() async {
    if (_tourChecked) return;
    _tourChecked = true;
    if (!mounted) return;
    if (!await Onboarding.shouldShow()) {
      // 沒有新手教學要跑：直接提醒安裝 Health Connect（如果需要）
      _askInstallHealthConnect();
      return;
    }
    // 有新手教學：等教學結束再提醒，避免兩個畫面疊在一起
    WidgetsBinding.instance.addPostFrameCallback((_) => _runTour());
  }

  /// 首頁介紹完，依序帶使用者點進拍照、新增、運動、設定，各頁介紹完自動回到首頁。
  /// 任何一步按「略過」或返回鍵就結束；不論看完或略過都記錄為已看過。
  Future<void> _runTour() async {
    if (!mounted) return;
    await runTourParts(context, [
      TourPart([
        const TourStep(title: '歡迎使用 Calories App', body: '花 30 秒認識一下各個按鈕。'),
        TourStep(target: _kRing, title: '今日收支', body: '綠色是攝取、紅色是消耗，中間是淨熱量。吃多了會提示約要跑幾公里才消耗完。'),
        TourStep(target: _kDaily, title: '基礎代謝與步數', body: '身體一整天自然消耗的熱量會隨時間累加，走路的步數也會自動換算成熱量。'),
        TourStep(target: _kList, title: '明細', body: '今天的每一筆紀錄。點一下可以修改（跑步紀錄會打開運動結果），向左滑可以刪除。'),
        TourStep(target: _kCamera, tapTarget: true, title: '拍照辨識', body: '拍下餐點，AI 會估算品名和熱量。'),
      ], open: () => const RecognizePage(tour: true)),
      TourPart([
        TourStep(target: _kAdd, tapTarget: true, title: '手動新增', body: '自己輸入吃了什麼，或運動消耗了多少熱量。'),
      ], open: () => const EntryPage(initialTab: 0, tour: true)),
      TourPart([
        TourStep(target: _kSport, tapTarget: true, title: '去運動', body: '開始記錄一次運動。'),
      ], open: () => const SportPage(tour: true)),
      TourPart([
        TourStep(target: _kSettings, tapTarget: true, title: '設定', body: '個人資料、歷史紀錄和帳號都在這裡。'),
      ], open: () => const SettingsPage(tour: true)),
    ]);
    await Onboarding.markDone();
    _refresh();
    await _askInstallHealthConnect(); // 教學結束後才提醒安裝 Health Connect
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
            key: _kCamera,
            heroTag: 'home-camera',
            tooltip: '拍照辨識',
            backgroundColor: context.appColors.ink,
            foregroundColor: context.appColors.onInk,
            shape: const CircleBorder(),
            onPressed: () => _open(const RecognizePage()),
            child: const Icon(Icons.photo_camera_outlined),
          ),
          FloatingActionButton(
            key: _kAdd,
            heroTag: 'home-add',
            tooltip: '新增',
            backgroundColor: AppColors.lime,
            foregroundColor: AppColors.ink,
            shape: const CircleBorder(),
            onPressed: () => _open(const EntryPage(initialTab: 0)),
            child: const Icon(Icons.add, size: 28),
          ),
          FloatingActionButton(
            key: _kSport,
            heroTag: 'home-sport',
            tooltip: '去運動',
            backgroundColor: context.appColors.redSoft,
            foregroundColor: context.appColors.red,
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
                    style: TextStyle(color: context.appColors.muted)),
              ),
              IconButton.outlined(
                key: _kSettings,
                onPressed: () => _open(const SettingsPage()),
                icon: const Icon(Icons.settings_outlined),
                style: IconButton.styleFrom(backgroundColor: context.appColors.card, side: BorderSide(color: context.appColors.line)),
              ),
            ]),
            const Text('今日熱量收支', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            if (_error != null && s == null)
              AppCard(child: Text('$_error', style: TextStyle(color: context.appColors.red)))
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
          key: _kRing,
          color: context.appColors.limeSoft,
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              _side('${s.intake.round()}', '攝取 kcal', context.appColors.limeInk, CrossAxisAlignment.start),
              BalanceRing(intake: s.intake, burn: s.burn, net: s.net),
              _side('${s.burn.round()}', '消耗 kcal', context.appColors.red, CrossAxisAlignment.end),
            ]),
            if (s.equivalentRunKm > 0) ...[
              const SizedBox(height: 10),
              // 點一下可選運動種類（跑步／騎車／游泳）
              Material(
                color: context.appColors.card.withValues(alpha: .75),
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _pickEquivalent(s),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(children: [
                      Icon(_eqIcon(_eqType), size: 16),
                      const SizedBox(width: 6),
                      Expanded(child: _eqText(s)),
                      Icon(Icons.unfold_more, size: 18, color: context.appColors.muted),
                    ]),
                  ),
                ),
              ),
            ],
          ]),
        ),
        const SizedBox(height: 10),
        Row(key: _kDaily, children: [
          Expanded(child: _mini('累計基礎代謝', signedKcal(-s.bmr), 'kcal · 依時間累加', context.appColors.red)),
          const SizedBox(width: 8),
          Expanded(
            // 手機還沒裝 Health Connect 時，點這張卡片可以再打開安裝提醒
            child: GestureDetector(
              onTap: StepService.instance.healthConnectInstallable ? () => _askInstallHealthConnect(auto: false) : null,
              child: _mini(
                '今日步數',
                StepService.instance.permissionDenied ? '未授權' : '${s.steps} 步',
                '${signedKcal(-s.stepsKcal)} kcal',
                context.appColors.ink,
              ),
            ),
          ),
        ]),
        if (!s.profileComplete)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('個人資料未填完，基礎代謝和步數熱量暫時是 0。', style: TextStyle(color: context.appColors.red, fontSize: 12)),
          ),
        const SizedBox(height: 16),
        // 包成一塊，新手教學才能框出「明細」整區
        Column(key: _kList, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionLabel('明細'),
          const SizedBox(height: 8),
          if (s.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('今天還沒有紀錄。按下方 ＋ 新增，或用左下拍照、右下去運動。',
                  textAlign: TextAlign.center, style: TextStyle(color: context.appColors.muted)),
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
        ]),
      ];

  IconData _eqIcon(String type) => switch (type) {
        'cycle' => Icons.directions_bike,
        'swim' => Icons.pool,
        _ => Icons.directions_run,
      };

  /// 「約要跑步 X km 才消耗完」那行文字，依目前選的運動顯示。
  Widget _eqText(Summary s) {
    final bold = TextStyle(fontWeight: FontWeight.w700, color: context.appColors.limeInk);
    switch (_eqType) {
      case 'cycle':
        return Text.rich(TextSpan(children: [
          const TextSpan(text: '約要騎車 '),
          TextSpan(text: '${s.equivalentCycleKm.toStringAsFixed(1)} km', style: bold),
          const TextSpan(text: ' 才消耗完'),
        ]));
      case 'swim':
        final min = (s.equivalentSwimMin[_swimIntensity] ?? 0).round();
        return Text.rich(TextSpan(children: [
          TextSpan(text: '約要游泳（${Activity.intensityNames[_swimIntensity]}）'),
          TextSpan(text: '$min 分鐘', style: bold),
          const TextSpan(text: ' 才消耗完'),
        ]));
      default:
        return Text.rich(TextSpan(children: [
          const TextSpan(text: '約要跑步 '),
          TextSpan(text: '${s.equivalentRunKm.toStringAsFixed(1)} km', style: bold),
          const TextSpan(text: ' 才消耗完'),
        ]));
    }
  }

  Future<void> _pickEquivalent(Summary s) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _EquivalentSheet(
        summary: s,
        onPick: (type, intensity) {
          setState(() {
            _eqType = type;
            if (intensity != null) _swimIntensity = intensity;
          });
          Navigator.of(context).pop();
        },
      ),
    );
  }

  Widget _side(String value, String label, Color color, CrossAxisAlignment align) => SizedBox(
        width: 72,
        child: Column(crossAxisAlignment: align, children: [
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
          Text(label, style: TextStyle(fontSize: 10, color: context.appColors.muted)),
        ]),
      );

  Widget _mini(String label, String value, String sub, Color color) => AppCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
          Text(sub, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
        ]),
      );
}

/// 選擇要用哪種運動換算的半透明選單（毛玻璃，仿 iOS 長按選單）。
/// 第一層：跑步／騎車／游泳；點游泳進第二層選強度。
class _EquivalentSheet extends StatefulWidget {
  const _EquivalentSheet({required this.summary, required this.onPick});
  final Summary summary;
  final void Function(String type, String? intensity) onPick; // intensity 僅游泳

  @override
  State<_EquivalentSheet> createState() => _EquivalentSheetState();
}

class _EquivalentSheetState extends State<_EquivalentSheet> {
  bool _swimLayer = false; // false：選運動；true：選游泳強度

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24), // 毛玻璃
            child: Container(
              color: context.appColors.card.withValues(alpha: .82),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _header(),
                Divider(height: 1, color: context.appColors.line),
                if (!_swimLayer) ...[
                  _option(Icons.directions_run, '跑步', '約 ${s.equivalentRunKm.toStringAsFixed(1)} km',
                      onTap: () => widget.onPick('run', null)),
                  Divider(height: 1, color: context.appColors.line),
                  _option(Icons.directions_bike, '騎車', '約 ${s.equivalentCycleKm.toStringAsFixed(1)} km',
                      onTap: () => widget.onPick('cycle', null)),
                  Divider(height: 1, color: context.appColors.line),
                  _option(Icons.pool, '游泳', '選強度', trailing: Icons.chevron_right,
                      onTap: () => setState(() => _swimLayer = true)),
                ] else
                  for (final k in const ['light', 'moderate', 'vigorous']) ...[
                    _option(Icons.pool, Activity.intensityNames[k]!,
                        '約 ${(s.equivalentSwimMin[k] ?? 0).round()} 分鐘',
                        onTap: () => widget.onPick('swim', k)),
                    if (k != 'vigorous') Divider(height: 1, color: context.appColors.line),
                  ],
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() => Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 16, 10),
        child: Row(children: [
          if (_swimLayer)
            IconButton(onPressed: () => setState(() => _swimLayer = false), icon: const Icon(Icons.arrow_back, size: 20))
          else
            const SizedBox(width: 12),
          Expanded(
            child: Text(_swimLayer ? '游泳強度' : '換算成哪種運動？',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          ),
        ]),
      );

  Widget _option(IconData icon, String label, String value, {IconData? trailing, required VoidCallback onTap}) =>
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(children: [
            Icon(icon, size: 22, color: context.appColors.ink),
            const SizedBox(width: 14),
            Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(value, style: TextStyle(color: context.appColors.muted)),
            if (trailing != null) ...[
              const SizedBox(width: 4),
              Icon(trailing, size: 20, color: context.appColors.muted),
            ],
          ]),
        ),
      );
}
