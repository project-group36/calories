import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../api.dart';
import '../onboarding.dart';
import '../route_map.dart';
import '../steps.dart';
import '../theme.dart';
import '../widgets.dart';
import 'run_list_page.dart';
import 'run_result_page.dart';

enum _RunState { idle, running, paused }

/// ⑧ 跑步／騎車。手機只負責收集 GPS 點並每 10 秒上傳；距離與熱量由後端計算後回傳。
/// 螢幕關掉時以前景服務（通知列常駐）繼續記錄。騎車和跑步畫面相同，只差熱量公式（後端依 type 決定）。
class RunPage extends StatefulWidget {
  const RunPage({super.key, this.tour = false, this.type = 'run'});
  /// 新手教學模式：不要求定位、不會開始記錄，介紹完自動回上一頁。
  final bool tour;
  final String type; // run | cycle
  @override
  State<RunPage> createState() => _RunPageState();
}

class _RunPageState extends State<RunPage> {
  _RunState _state = _RunState.idle;
  int? _activityId;
  int _seg = 0;
  int _startSteps = -1;
  DateTime? _startedAt;
  final List<Map<String, dynamic>> _buffer = [];
  final List<List<LatLng>> _route = [[]];
  LatLng? _here;
  Position? _lastPos; // 最後收到的定位；暫停時也會持續更新
  double _km = 0, _kcal = 0;
  final _clock = Stopwatch();
  Timer? _tick, _flush;
  StreamSubscription<Position>? _gps;
  StreamSubscription<ServiceStatus>? _gpsStatus;
  bool _gpsLost = false;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _gpsLostBar;
  final _map = MapController();
  bool _busy = false;
  final _kRecords = GlobalKey();
  final _kStart = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
              TourStep(target: _kRecords, title: '運動紀錄', body: '以前每一次跑步的結果都在這裡。'),
              TourStep(
                target: _kStart,
                tapTarget: true,
                circle: true,
                title: '開始跑步',
                body: '按「開始」記錄路線，跑步中可以暫停、繼續；按「完成」就會看到這次的運動結果。',
              ),
            ], open: () => RunResultPage(activity: sampleRun(), tour: true)),
          ]);
      return;
    }
    _locateOnce();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _flush?.cancel();
    _gps?.cancel();
    _gpsStatus?.cancel();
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
      final a = await Api.instance.startActivity(type: widget.type);
      _activityId = a.id;
      _startedAt = DateTime.now();
      _startSteps = StepService.instance.rawCount;
      _clock.start();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
      _flush = Timer.periodic(const Duration(seconds: 10), (_) => _upload());
      _listenGps();
      // 定位被關掉再打開時，自動重新接上 GPS
      _gpsStatus = Geolocator.getServiceStatusStream().listen((s) {
        if (s == ServiceStatus.enabled && _gpsLost) _listenGps();
        if (s == ServiceStatus.disabled) _onGpsLost();
      }, onError: (_) {});
      setState(() => _state = _RunState.running);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _listenGps() {
    _gps?.cancel();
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
    ).listen(_onPosition, onError: (_) => _onGpsLost());
    if (_gpsLost && mounted) {
      setState(() {
        _gpsLost = false;
        // 中斷期間沒有點，另起一段，後端不會用直線把斷掉的兩端連起來
        _seg += 1;
        _route.add([]);
      });
      _closeGpsLostBar(); // 定位恢復：收掉「定位中斷」提示
    }
  }

  void _closeGpsLostBar() {
    final bar = _gpsLostBar;
    _gpsLostBar = null;
    try {
      bar?.close();
    } catch (_) {} // 提示剛好在這時自己消失也沒關係
  }

  /// 定位串流出錯（例如手機定位被關閉）時，原本的串流會直接結束。
  /// 這裡標記成中斷並提示使用者，等定位恢復再由 _gpsStatus 重新接上。
  void _onGpsLost() {
    if (_gpsLost || _state == _RunState.idle) return;
    _gps?.cancel();
    _gps = null;
    _lastPos = null; // 定位中斷後這個位置可能已經過時，不能拿來當起點
    if (!mounted) return;
    setState(() => _gpsLost = true);
    final bar = ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('定位中斷，請開啟手機定位，恢復後會自動繼續記錄')),
    );
    _gpsLostBar = bar;
    // 提示自己消失後就不要再 close()，否則 Flutter 會丟 "Bad state: No element"
    bar.closed.then((_) {
      if (identical(_gpsLostBar, bar)) _gpsLostBar = null;
    });
  }

  void _onPosition(Position pos) {
    // 定位剛開始時常先給一個按「開始」之前的舊快取位置，不算進這次跑步
    final started = _startedAt;
    if (started != null && pos.timestamp.isBefore(started.subtract(const Duration(seconds: 2)))) return;
    final p = LatLng(pos.latitude, pos.longitude);
    _lastPos = pos;
    setState(() => _here = p);
    if (_state != _RunState.running) return;
    _record(pos, pos.timestamp);
    _map.move(p, _map.camera.zoom);
  }

  void _record(Position pos, DateTime at) {
    _buffer.add({
      'lat': pos.latitude,
      'lng': pos.longitude,
      'acc': pos.accuracy,
      't': at.millisecondsSinceEpoch / 1000,
      'seg': _seg,
    });
    setState(() => _route.last.add(LatLng(pos.latitude, pos.longitude)));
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
          _syncRoute(a.route, batch.lastWhere((b) => b['seg'] == _seg, orElse: () => const {}));
        });
      }
    } catch (_) {}
  }

  /// 地圖上的黑線改用後端清理過的路線（已去掉跳點、錯誤起點），
  /// 再接上還沒上傳的點，避免一開始的錯誤點在地圖上拉出一條直線。
  /// [lastSent] 是剛上傳、屬於目前分段的最後一點；伺服器路線若結束在這點，代表是同一段，新點直接接上去。
  void _syncRoute(List<List<List<double>>> server, Map<String, dynamic> lastSent) {
    final live = _buffer
        .where((b) => b['seg'] == _seg)
        .map((b) => LatLng(b['lat'] as double, b['lng'] as double))
        .toList();
    final segs = server.map((s) => s.map((p) => LatLng(p[0], p[1])).toList()).toList();
    final end = segs.isNotEmpty && segs.last.isNotEmpty ? segs.last.last : null;
    final sameSeg = end != null && end.latitude == lastSent['lat'] && end.longitude == lastSent['lng'];
    _route
      ..clear()
      ..addAll(segs);
    if (sameSeg) {
      _route.last.addAll(live);
    } else {
      _route.add(live); // 目前分段還沒有被伺服器採用的點：另起一段，不和別段連線
    }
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
    // 按繼續時站著不動，GPS 要移動 5 m 才會再給新點，新段起點就會晚 5~8 m。
    // 所以用「現在的位置」（暫停中也持續更新）當新段第一點，時間記為按下繼續的時刻。
    // 暫停中帶著手機移動也沒問題：這個位置就是按繼續時人所在的地方。
    final pos = _lastPos;
    if (_state == _RunState.running && pos != null && !_gpsLost) _record(pos, DateTime.now());
  }

  Future<void> _finish() async {
    final id = _activityId;
    if (id == null) return;
    setState(() => _busy = true);
    _clock.stop();
    _gps?.cancel();
    _gpsStatus?.cancel();
    _closeGpsLostBar();
    _tick?.cancel();
    _flush?.cancel();
    // 跑步期間的步數：優先用感測器的即時數字，感測器不能用時改查 Health Connect（見 steps.dart）
    final stepsDuring = await StepService.instance.stepsDuring(startRaw: _startSteps, from: _startedAt ?? DateTime.now());
    try {
      final a = await Api.instance.finishRun(id, List.of(_buffer), stepsDuring, _clock.elapsed.inMilliseconds / 1000);
      if (!mounted) return;
      // 把結果交回開這頁的人（選擇運動頁），由它換成結果頁。
      // 不能在這裡 pushReplacement：那會讓選擇運動頁以為跑步頁已關閉，接著把剛開的結果頁一起關掉。
      Navigator.of(context).pop(a);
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
              Text(widget.type == 'cycle' ? '騎車' : '跑步', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(width: 12),
            ])),
            const Spacer(),
            _pill(TextButton(
              key: _kRecords,
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RunListPage())),
              child: Text('運動紀錄', style: TextStyle(color: context.appColors.ink)),
            )),
          ]),
        ),
      );

  Widget _pill(Widget child) =>
      Container(decoration: BoxDecoration(color: context.appColors.card.withValues(alpha: .92), borderRadius: BorderRadius.circular(999)), child: child);

  Widget _livePanel() => Container(
        padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 12, 20, 14),
        decoration: BoxDecoration(
          color: context.appColors.ground,
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(26)),
          boxShadow: const [BoxShadow(blurRadius: 18, color: Color(0x33000000))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(_km.toStringAsFixed(2), style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w800)),
            const Text(' km', style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            Text('${_kcal.round()}', style: TextStyle(fontSize: 38, fontWeight: FontWeight.w800, color: context.appColors.red)),
            Text(' kcal', style: TextStyle(fontWeight: FontWeight.w600, color: context.appColors.red)),
          ]),
          Row(children: [
            Text(duration(_clock.elapsed.inMilliseconds / 1000),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.appColors.muted)),
            if (_state == _RunState.paused) ...[
              const SizedBox(width: 10),
              Text('已暫停', style: TextStyle(color: context.appColors.red, fontWeight: FontWeight.w700)),
            ],
            if (_gpsLost) ...[
              const SizedBox(width: 10),
              Text('定位中斷', style: TextStyle(color: context.appColors.red, fontWeight: FontWeight.w700)),
            ],
          ]),
          Text('距離與熱量每 10 秒更新', style: TextStyle(fontSize: 11, color: context.appColors.muted)),
        ]),
      );

  Widget _startButton() => Center(
        child: GestureDetector(
          onTap: _busy ? null : _start,
          child: Container(
            key: _kStart,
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
        _round(context.appColors.card, Icon(_state == _RunState.running ? Icons.pause : Icons.play_arrow, size: 30), _togglePause),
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
