import 'package:calorie_app/language.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

enum _SwimState { idle, running, paused }

/// ⑧ 游泳。沒有 GPS：開始前選強度，運動中用碼表計時並即時估熱量，
/// 結束時可選填總距離，由後端換算實際游泳時間重新計算（見後端 calc.swim_kcal）。
class SwimPage extends StatefulWidget {
  const SwimPage({super.key});
  @override
  State<SwimPage> createState() => _SwimPageState();
}

class _SwimPageState extends State<SwimPage> {
  // 強度 → MET（和後端 calc.SWIM_MET 一致），只用來即時估熱量；正式熱量由後端算
  static const _met = {'light': 6.0, 'moderate': 8.3, 'vigorous': 9.8};

  _SwimState _state = _SwimState.idle;
  String _intensity = 'moderate';
  int? _activityId;
  double? _weight; // 用來即時估熱量；拿不到就只顯示時間
  final _clock = Stopwatch();
  Timer? _tick;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Api.instance.me().then((p) {
      if (mounted) setState(() => _weight = p.weightKg);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  double get _elapsedS => _clock.elapsed.inMilliseconds / 1000;

  /// 運動中的即時熱量估計：假設整段都在游（和「沒填距離」的算法一致）。
  double get _liveKcal => _weight == null ? 0 : _met[_intensity]! * _weight! * (_elapsedS / 3600);

  Future<void> _start() async {
    setState(() => _busy = true);
    try {
      final a = await Api.instance.startActivity(type: 'swim', intensity: _intensity);
      _activityId = a.id;
      _clock.start();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
      setState(() => _state = _SwimState.running);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _togglePause() {
    setState(() {
      if (_state == _SwimState.running) {
        _clock.stop();
        _state = _SwimState.paused;
      } else {
        _clock.start();
        _state = _SwimState.running;
      }
    });
  }

  Future<void> _finish() async {
    final id = _activityId;
    if (id == null) return;
    // 先問距離（必填）。按「取消」就回去繼續游，碼表不中斷。
    final distance = await _askDistance();
    if (distance == null || !mounted) return;
    _clock.stop();
    _tick?.cancel();
    setState(() => _busy = true);
    try {
      final a = await Api.instance.finishSwim(id, _elapsedS, distance);
      if (mounted) Navigator.of(context).pop(a); // 交回選擇運動頁，換成結果頁
    } catch (e) {
      if (mounted) {
        // 失敗：碼表繼續走，可以再按一次完成
        _clock.start();
        _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
        showError(context, tr.msgTapFinishToRetry((e).toString()));
        setState(() => _busy = false);
      }
    }
  }

  /// 結束時詢問總距離（公尺）。必填：輸入正整數才能完成；按「取消」回去繼續游。
  Future<double?> _askDistance() async {
    final controller = TextEditingController();
    return showDialog<double?>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) {
          final valid = (double.tryParse(controller.text) ?? 0) > 0;
          return AlertDialog(
            title: Text(tr.msgHowFarDidYou),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(tr.msgEnterTotalDistanceFor,
                  style: TextStyle(fontSize: 13, color: context.appColors.muted)),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setDialog(() {}),
                decoration: InputDecoration(labelText: tr.msgTotalDistance, suffixText: tr.msgM, isDense: true),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, null), child: Text(tr.msgCancel)),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(context, double.parse(controller.text)) : null,
                child: Text(tr.msgFinish),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = _state != _SwimState.idle;
    return PopScope(
      canPop: !active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) showError(context, tr.msgTapFinishBeforeLeavingAlt);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(tr.msgSwimming), automaticallyImplyLeading: !active),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: active ? _liveView() : _idleView(),
        ),
      ),
    );
  }

  Widget _idleView() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr.msgChooseIntensity, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(tr.msgSwimmingUsesIntensityInstead,
            style: TextStyle(fontSize: 12, color: context.appColors.muted)),
        const SizedBox(height: 16),
        for (final e in [
          ('light', tr.msgLight, tr.msgEasyPaceFrequentBreaks),
          ('moderate', tr.msgModerate, tr.msgSteadyPace),
          ('vigorous', tr.msgVigorous, tr.msgFastAndIntense),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: _intensity == e.$1 ? context.appColors.limeSoft : context.appColors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: _intensity == e.$1 ? AppColors.lime : context.appColors.line, width: 2),
              ),
              child: ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                title: Text(e.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(e.$3),
                trailing: _intensity == e.$1 ? Icon(Icons.check_circle, color: context.appColors.ink) : null,
                onTap: () => setState(() => _intensity = e.$1),
              ),
            ),
          ),
        const Spacer(),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _busy ? null : _start,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.lime,
              foregroundColor: AppColors.ink,
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
            child: _busy
                ? const CircularProgressIndicator(color: AppColors.ink)
                : Text(tr.msgStartSwimming, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          ),
        ),
      ]);

  Widget _liveView() => Column(children: [
        const SizedBox(height: 24),
        Text(Activity.intensityNames[_intensity]!, style: TextStyle(fontSize: 16, color: context.appColors.muted)),
        const SizedBox(height: 8),
        Text(duration(_elapsedS), style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w900)),
        Text(tr.msgTime, style: TextStyle(color: context.appColors.muted)),
        const SizedBox(height: 24),
        Text('${_liveKcal.round()}',
            style: TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: context.appColors.red)),
        Text(tr.msgEstimatedKcal, style: TextStyle(fontSize: 12, color: context.appColors.muted)),
        if (_state == _SwimState.paused) ...[
          const SizedBox(height: 8),
          Text(tr.msgPaused, style: TextStyle(color: context.appColors.red, fontWeight: FontWeight.w700)),
        ],
        const Spacer(),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _round(context.appColors.card, Icon(_state == _SwimState.running ? Icons.pause : Icons.play_arrow, size: 30), _togglePause),
          const SizedBox(width: 28),
          _round(AppColors.red,
              _busy
                  ? const CircularProgressIndicator(color: Colors.white)
                  : Text(tr.msgFinish, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              _busy ? null : _finish),
        ]),
        const SizedBox(height: 24),
      ]);

  Widget _round(Color bg, Widget child, VoidCallback? onTap) => Material(
        color: bg,
        shape: const CircleBorder(),
        elevation: 6,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 68, height: 68, child: Center(child: child)),
        ),
      );
}
