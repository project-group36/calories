import 'dart:async';

import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// 今日步數。
///
/// Android 計步器回傳「開機以來累計步數」，所以每天第一次讀到時記下 baseline，
/// 今日步數 = 目前值 − baseline + 重開機前已累積的步數。
class StepService {
  StepService._();
  static final StepService instance = StepService._();

  StreamSubscription<StepCount>? _sub;
  int _raw = -1;
  int todaySteps = 0;
  bool permissionDenied = false;
  final _controller = StreamController<int>.broadcast();
  Stream<int> get stream => _controller.stream;

  /// 目前的原始累計值（跑步開始／結束時記錄，用來算跑步期間的步數）。
  int get rawCount => _raw;

  Future<void> start() async {
    if (_sub != null) return;
    final status = await Permission.activityRecognition.request();
    if (!status.isGranted) {
      permissionDenied = true;
      return;
    }
    _sub = Pedometer.stepCountStream.listen(_onRaw, onError: (_) {});
  }

  String _todayKey() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  Future<void> _onRaw(StepCount event) async {
    _raw = event.steps;
    final prefs = await SharedPreferences.getInstance();
    final day = _todayKey();
    if (prefs.getString('steps_day') != day) {
      await prefs.setString('steps_day', day);
      await prefs.setInt('steps_base', _raw);
      await prefs.setInt('steps_carry', 0);
    }
    var base = prefs.getInt('steps_base') ?? _raw;
    var carry = prefs.getInt('steps_carry') ?? 0;
    final last = prefs.getInt('steps_last') ?? _raw;
    if (_raw < last) {
      // 手機重開機，累計值歸零：把重開機前今天走的步數保留下來
      carry += last - base;
      base = 0;
      await prefs.setInt('steps_base', base);
      await prefs.setInt('steps_carry', carry);
    }
    await prefs.setInt('steps_last', _raw);
    todaySteps = _raw - base + carry;
    _controller.add(todaySteps);
  }

  /// App 開啟或回到前景時上傳。失敗沒關係，下次再傳（後端只接受變多）。
  Future<void> upload() async {
    if (todaySteps <= 0) return;
    try {
      await Api.instance.putSteps(todaySteps);
    } catch (_) {}
  }
}
