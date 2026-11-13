import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../api.dart';
import '../route_map.dart';
import '../steps.dart';
import '../theme.dart';
import '../widgets.dart';
import 'run_list_page.dart';
import 'run_result_page.dart';

enum _RunState { idle, running, paused }

/// ⑧ 跑步。手機只負責收集 GPS 點並每 10 秒上傳；距離與熱量由後端計算後回傳。
/// 螢幕關掉時以前景服務（通知列常駐）繼續記錄。
class RunPage extends StatefulWidget {
  const RunPage({super.key});
  @override
  State<RunPage> createState() => _RunPageState();
}

class _RunPageState extends State<RunPage> {
  _RunState _state = _RunState.idle;
  int? _activityId;
  int _seg = 0;
  int _startSteps = -1;
  final List<Map<String, dynamic>> _buffer = [];
  final List<List<LatLng>> _route = [[]];
  LatLng? _here;
  double _km = 0, _kcal = 0;
  final _clock = Stopwatch();
  Timer? _tick, _flush;
  StreamSubscription<Position>? _gps;
  final _map = MapController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _locateOnce();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _flush?.cancel();
    _gps?.cancel();
    super.dispose();
  }

  Future<bool> _ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      if (mounted) showError(context, '請先開啟手機定位');
      return false;
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
      if (mounted) showError(context, '需要定位權限才能記錄跑步路線');
      return false;
    }
    return true;
  }

  Future<void> _locateOnce() async {
    if (!await _ensurePermission()) return;
    try {
      final pos = await Geolocator.getCurrentPosition();
      if (!mounted) return;
      setState(() => _here = LatLng(pos.latitude, pos.longitude));
      _map.move(_here!, 16);
    } catch (_) {}
  }

  Future<void> _start() async {
    if (!await _ensurePermission()) return;
    setState(() => _busy = true);
    try {
      final a = await Api.instance.startRun();
      _activityId = a.id;
      _startSteps = StepService.instance.rawCount;
      _clock.start();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
      _flush = Timer.periodic(const Duration(seconds: 10), (_) => _upload());
      _gps = Geolocator.getPositionStream(
        locationSettings: AndroidSettings(
          accuracy: LocationAccuracy.best,
          distanceFilter: 5,
          intervalDuration: const Duration(seconds: 2),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: '熱量收支',
            notificationText: '正在記錄跑步路線',
            enableWakeLock: true,
          ),
        ),
      ).listen(_onPosition);
      setState(() => _state = _RunState.running);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onPosition(Position pos) {
    final p = LatLng(pos.latitude, pos.longitude);
    setState(() => _here = p);
    if (_state != _RunState.running) return;
    _buffer.add({
      'lat': pos.latitude,
      'lng': pos.longitude,
      'acc': pos.accuracy,
      't': pos.timestamp.millisecondsSinceEpoch / 1000,
      'seg': _seg,
    });
    setState(() => _route.last.add(p));
    _map.move(p, _map.camera.zoom);
  }

  Future<void> _upload() async {
    final id = _activityId;
    if (id == null || _buffer.isEmpty) return;
    final batch = List<Map<String, dynamic>>.of(_buffer);
    try {
      final a = await Api.instance.addPoints(id, batch);
      _buffer.removeRange(0, batch.length); // 成功才移除；斷線時保留，下次一起補送
      if (mounted) {
        setState(() {
          _km = a.distanceKm;
          _kcal = a.kcal;
        });
      }
    } catch (_) {}
  }

  void _togglePause() {
    setState(() {
      if (_state == _RunState.running) {
        _state = _RunState.paused;
        _clock.stop();
      } else {
        _state = _RunState.running;
        _clock.start();
        _seg += 1; // 暫停前後分成兩段，後端不會把兩段連起來算距離
        _route.add([]);
      }
    });
  }

  Future<void> _finish() async {
    final id = _activityId;
    if (id == null) return;
    setState(() => _busy = true);
    _clock.stop();
    _gps?.cancel();
    _tick?.cancel();
    _flush?.cancel();
    final raw = StepService.instance.rawCount;
    final stepsDuring = (_startSteps >= 0 && raw >= _startSteps) ? raw - _startSteps : 0;
    try {
      final a = await Api.instance.finishRun(id, List.of(_buffer), stepsDuring);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => RunResultPage(activity: a)));
    } catch (e) {
      if (mounted) {
        showError(context, '$e（資料還在手機上，可以再按一次完成）');
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _state != _RunState.idle;
    return PopScope(
      canPop: !active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) showError(context, '跑步記錄中，請先按「完成」');
      },
      child: Scaffold(
        body: Stack(fit: StackFit.expand, children: [
          Positioned.fill(
            child: RouteMap(segments: _route, current: _here, center: _here, fit: false, showEnds: active, controller: _map),
          ),
          Positioned(top: 0, left: 0, right: 0, child: active ? _livePanel() : _idleTop()),
          Positioned(
            left: 0,
            right: 0,
            bottom: 36,
            child: SafeArea(child: active ? _controls() : _startButton()),
          ),
        ]),
      ),
    );
  }

  Widget _idleTop() => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            _pill(Row(children: [
              IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back)),
              const Text('跑步', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(width: 12),
            ])),
            const Spacer(),
            _pill(TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RunListPage())),
              child: const Text('運動紀錄', style: TextStyle(color: AppColors.ink)),
            )),
          ]),
        ),
      );

  Widget _pill(Widget child) =>
      Container(decoration: BoxDecoration(color: Colors.white.withValues(alpha: .92), borderRadius: BorderRadius.circular(999)), child: child);

  Widget _livePanel() => Container(
        padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 12, 20, 14),
        decoration: const BoxDecoration(
          color: AppColors.ground,
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(26)),
          boxShadow: [BoxShadow(blurRadius: 18, color: Color(0x33000000))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_km.toStringAsFixed(2), style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w800)),
            const Text(' km', style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            Text('${_kcal.round()}', style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w800, color: AppColors.red)),
            const Text(' kcal', style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.red)),
          ]),
          Row(children: [
            Text(duration(_clock.elapsed.inMilliseconds / 1000),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.muted)),
            if (_state == _RunState.paused) ...[
              const SizedBox(width: 10),
              const Text('已暫停', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700)),
            ],
          ]),
          const Text('距離與熱量每 10 秒更新', style: TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );

  Widget _startButton() => Center(
        child: GestureDetector(
          onTap: _busy ? null : _start,
          child: Container(
            width: 116,
            height: 116,
            decoration: BoxDecoration(
              color: AppColors.lime,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: AppColors.lime.withValues(alpha: .35), spreadRadius: 12)],
            ),
            alignment: Alignment.center,
            child: _busy
                ? const CircularProgressIndicator(color: AppColors.ink)
                : const Text('開始', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          ),
        ),
      );

  Widget _controls() => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _round(Colors.white, Icon(_state == _RunState.running ? Icons.pause : Icons.play_arrow, size: 30), _togglePause),
        const SizedBox(width: 28),
        _round(AppColors.red,
            _busy
                ? const CircularProgressIndicator(color: Colors.white)
                : const Text('完成', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            _busy ? null : _finish),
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
