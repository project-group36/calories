import 'dart:async';

import 'package:health/health.dart';
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// 今日步數，有兩個來源，取較大的那個：
///
/// 1. Health Connect（優先）：Samsung Health、Google Fit 等健康 App 都會把步數寫進去，
///    可以直接讀「今天 0 點到現在」的完整步數，和那些 App 顯示的一致。
///    手機沒有 Health Connect 或使用者不授權時就跳過。
/// 2. 手機的計步感測器：回傳「開機以來累計步數」，所以每天第一次讀到時記下 baseline，
///    今日步數 = 目前值 − baseline + 重開機前已累積的步數。只算得到當天打開 App 之後的步數。
///    跑步頁也用這個原始累計值計算跑步期間的步數。
class StepService {
  StepService._();
  static final StepService instance = StepService._();

  StreamSubscription<StepCount>? _sub;
  int _raw = -1;
  int _sensorSteps = 0;
  int _healthSteps = 0;
  int todaySteps = 0;
  bool permissionDenied = false;
  final _controller = StreamController<int>.broadcast();
  Stream<int> get stream => _controller.stream;

  final _health = Health();
  bool _useHealth = false;
  DateTime _lastHealthRead = DateTime.fromMillisecondsSinceEpoch(0);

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
    await _startHealth();
  }

  /// 連 Health Connect。只在第一次請求授權，之後使用者在 Health Connect 裡自己開關。
  Future<void> _startHealth() async {
    try {
      await _health.configure();
      final sdk = await _health.getHealthConnectSdkStatus();
      if (sdk != HealthConnectSdkStatus.sdkAvailable) return;
      const types = [HealthDataType.STEPS];
      var granted = await _health.hasPermissions(types) ?? false;
      final prefs = await SharedPreferences.getInstance();
      if (!granted && !(prefs.getBool('health_connect_asked') ?? false)) {
        await prefs.setBool('health_connect_asked', true);
        granted = await _health.requestAuthorization(types);
      }
      if (!granted) return;
      _useHealth = true;
      await _readHealth(force: true);
      // 健康 App 同步到 Health Connect 有延遲，定期再讀一次
      Timer.periodic(const Duration(minutes: 1), (_) => _readHealth());
    } catch (_) {
      _useHealth = false;
    }
  }

  /// 讀 Health Connect 今天的總步數。感測器每走一步都會觸發，所以最多 30 秒讀一次。
  Future<void> _readHealth({bool force = false}) async {
    if (!_useHealth) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastHealthRead) < const Duration(seconds: 30)) return;
    _lastHealthRead = now;
    try {
      final steps = await _health.getTotalStepsInInterval(DateTime(now.year, now.month, now.day), now);
      _healthSteps = steps ?? 0;
      _emit();
    } catch (_) {}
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
      _healthSteps = 0; // 過了午夜，昨天的 Health Connect 步數不算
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
    _sensorSteps = _raw - base + carry;
    _emit();
    _readHealth();
  }

  void _emit() {
    final steps = _healthSteps > _sensorSteps ? _healthSteps : _sensorSteps;
    if (steps == todaySteps) return;
    todaySteps = steps;
    _controller.add(todaySteps);
  }

  /// App 開啟或回到前景時上傳。失敗沒關係，下次再傳（後端只接受變多）。
  Future<void> upload() async {
    await _readHealth(force: true);
    if (todaySteps <= 0) return;
    try {
      await Api.instance.putSteps(todaySteps);
    } catch (_) {}
  }
}
