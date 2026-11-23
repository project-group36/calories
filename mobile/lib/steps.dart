import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:health/health.dart';
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// 今日步數。資料有兩個來源，今日步數取兩者中較大的那個：
///
/// 1. **Health Connect**（主要來源，Android 的健康資料中心）
///    可以拿到「今天 0 點到現在」的全天步數，App 沒打開的時候走的也算；
///    手機、手錶、Samsung Health 等多個來源同時有資料時，Health Connect 會自動去掉重複。
///    但它不是即時的：資料要等手機或健康 App 寫進去，可能晚幾分鐘；
///    手機上若沒有任何 App 往裡面寫步數，讀到的就是 0。
///
/// 2. **手機計步感測器**（備用來源，原本的做法）
///    即時，但只能從「今天第一次打開 App」開始算，之前走的會漏掉。
///
/// 兩個來源都只會「少算」不會「多算」，所以取較大的那個最接近實際步數。
/// 沒有 Health Connect（Android 13 以下沒安裝）時，首頁會提醒使用者去安裝（見 home_page.dart）；
/// 使用者不安裝、或不允許讀步數時，就只用感測器，行為和改版前一樣。
class StepService {
  StepService._(this._health, this._isAndroid, this._askSensorPermission, this._sensorStream);

  static final StepService instance = StepService._(
    Health(),
    Platform.isAndroid,
    () async => (await Permission.activityRecognition.request()).isGranted,
    () => Pedometer.stepCountStream.map((e) => e.steps),
  );

  /// 測試用：換掉 Health Connect、感測器權限和感測器資料，不需要真的手機。
  @visibleForTesting
  factory StepService.test({
    required Health health,
    bool isAndroid = true,
    required Future<bool> Function() askSensorPermission,
    required Stream<int> Function() sensorStream,
  }) =>
      StepService._(health, isAndroid, askSensorPermission, sensorStream);

  final Health _health;
  final bool _isAndroid;
  final Future<bool> Function() _askSensorPermission;
  final Stream<int> Function() _sensorStream;

  /// 只讀步數，不讀其他健康資料。
  static const _types = [HealthDataType.STEPS];

  /// 記錄「已經跳過 Health Connect 授權畫面」，避免使用者拒絕後每次開 App 都再跳一次。
  /// 之後使用者若在 Health Connect 設定裡自己打開權限，下次 start() 會偵測到。
  static const _kHealthAsked = 'health_connect_asked';

  /// 記錄「使用者在安裝提醒按了先不要」，之後開 App 不再自動跳提醒（點首頁「今日步數」仍可再打開）。
  static const _kInstallDeclined = 'health_connect_install_declined';

  /// Health Connect 每分鐘讀一次（它沒有「步數變了就通知」的功能，只能自己去問）。
  static const pollInterval = Duration(minutes: 1);

  StreamSubscription<int>? _sub;
  Timer? _poll;
  bool _started = false;
  bool _sensorReady = false; // 計步感測器權限已允許
  bool _healthReady = false; // Health Connect 可用且已允許讀步數
  bool _healthInstallable = false; // 手機沒裝 Health Connect（或版本太舊），但可以從 Play 商店安裝

  int _raw = -1; // 感測器原始值（開機以來累計）
  int _sensorSteps = 0; // 感測器算出的今日步數
  String? _sensorDay; // _sensorSteps 是哪一天的
  int _healthSteps = 0; // Health Connect 的今日步數
  String? _healthDay; // _healthSteps 是哪一天的
  int _lastEmitted = -1;
  DateTime _lastHealthRead = DateTime.fromMillisecondsSinceEpoch(0);

  /// 感測器偵測到在走路時，最快每 30 秒順便讀一次 Health Connect（不用等每分鐘的定時讀取）。
  static const healthReadOnStepsInterval = Duration(seconds: 30);

  final _controller = StreamController<int>.broadcast();

  /// 今日步數有變化時送出新值（首頁用它決定何時上傳）。
  Stream<int> get stream => _controller.stream;

  /// 兩個來源都不能用（感測器權限被拒，也沒有 Health Connect 權限）。首頁會顯示「未授權」。
  bool get permissionDenied => _started && !_sensorReady && !_healthReady;

  /// 目前是否有從 Health Connect 讀步數（給畫面或除錯用）。
  bool get usingHealthConnect => _healthReady;

  /// 手機沒有 Health Connect、但可以安裝（Android 9～13 沒裝，或需要更新）。
  /// 首頁會依這個提醒使用者去安裝；Android 8 以下裝不了，這裡是 false，就直接用感測器。
  bool get healthConnectInstallable => _healthInstallable;

  /// 開 App 時要不要自動跳「安裝 Health Connect」提醒：可以安裝，而且使用者沒按過「先不要」。
  Future<bool> shouldAskInstall() async {
    if (!_healthInstallable) return false;
    final prefs = await SharedPreferences.getInstance();
    return !(prefs.getBool(_kInstallDeclined) ?? false);
  }

  /// 使用者按「先不要」：記下來，之後不再自動提醒，步數繼續用感測器算。
  Future<void> declineInstall() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kInstallDeclined, true);
  }

  /// 打開 Play 商店的 Health Connect 頁面。裝好回到 App 時，首頁會呼叫 [reconnectHealthConnect]。
  Future<void> openInstallPage() async {
    try {
      await _health.installHealthConnect();
    } catch (_) {}
  }

  /// 回到 App 時再檢查一次 Health Connect（例如使用者剛從商店裝好，或剛到設定裡打開權限）。
  /// 只檢查 Health Connect，不會重問計步感測器權限，避免每次回到 App 都跳權限視窗。
  Future<void> reconnectHealthConnect() async {
    if (!_started || _healthReady) return;
    await _connectHealth();
    if (_healthReady) _poll ??= Timer.periodic(pollInterval, (_) => refresh());
  }

  /// 目前的感測器原始累計值（跑步開始時記錄，用來算跑步期間的步數）。
  int get rawCount => _raw;

  /// 今日步數 = 兩個來源中較大的那個。不是今天的舊數字（例如過了午夜還沒更新）不算。
  int get todaySteps {
    final day = _todayKey();
    final sensor = _sensorDay == day ? _sensorSteps : 0;
    final health = _healthDay == day ? _healthSteps : 0;
    return math.max(sensor, health);
  }

  /// 開始讀步數。首頁打開時呼叫；可以重複呼叫，已經就緒的來源不會重做。
  Future<void> start() async {
    _started = true;

    // 1. 計步感測器（即時；跑步期間的步數也靠它算）
    if (!_sensorReady && await _askSensorPermission()) {
      _sensorReady = true;
      _sub = _sensorStream().listen(_onRaw, onError: (_) {});
    }

    // 2. Health Connect（全天步數）
    if (!_healthReady) await _connectHealth();

    // 3. 定時讀 Health Connect。只有在可用時才需要。
    if (_healthReady) _poll ??= Timer.periodic(pollInterval, (_) => refresh());

    await refresh();
  }

  /// 檢查 Health Connect 能不能用、有沒有權限；沒權限的話跳一次授權畫面。
  Future<void> _connectHealth() async {
    if (!_isAndroid) return; // Health Connect 只有 Android 有
    try {
      // health 套件規定使用前先呼叫（只是取得裝置 id）；失敗也不影響讀步數
      try {
        await _health.configure();
      } catch (_) {}
      final status = await _health.getHealthConnectSdkStatus();
      // sdkUnavailableProviderUpdateRequired：Android 9～13 沒裝 Health Connect，或版本太舊 → 可以去商店安裝
      // sdkUnavailable：Android 8 以下等裝不了的手機 → 只能用感測器
      _healthInstallable = status == HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired;
      // 還不能用時先用感測器；要不要提醒安裝由首頁決定（見 shouldAskInstall）
      if (status != HealthConnectSdkStatus.sdkAvailable) return;

      var granted = await _health.hasPermissions(_types) ?? false;
      if (!granted) {
        final prefs = await SharedPreferences.getInstance();
        if (!(prefs.getBool(_kHealthAsked) ?? false)) {
          await prefs.setBool(_kHealthAsked, true);
          granted = await _health.requestAuthorization(_types);
        }
      }
      _healthReady = granted;
    } catch (_) {
      // 任何錯誤（例如外掛沒有正確設定）都退回只用感測器，不讓首頁壞掉
      _healthReady = false;
    }
  }

  /// 重新讀一次 Health Connect 的今日步數，有變化就送出。
  Future<void> refresh() async {
    if (_healthReady) {
      try {
        final now = DateTime.now();
        _lastHealthRead = now;
        final midnight = DateTime(now.year, now.month, now.day);
        final steps = await _health.getTotalStepsInInterval(midnight, now);
        if (steps != null) {
          _healthSteps = steps;
          _healthDay = _todayKey();
        }
      } catch (_) {
        // App 在背景時 Health Connect 不給讀，或使用者剛關掉權限：保留舊值，下次再試
      }
    }
    _emit();
  }

  /// App 開啟或回到前景時上傳。先讀最新的 Health Connect 步數再傳。
  /// 失敗沒關係，下次再傳（後端只接受變多）。
  Future<void> upload() async {
    await refresh();
    final steps = todaySteps;
    if (steps <= 0) return;
    try {
      await Api.instance.putSteps(steps);
    } catch (_) {}
  }

  /// 跑步期間走了幾步（後端會把這些步數從「走路熱量」扣掉，避免和跑步熱量重複算）。
  ///
  /// 優先用感測器：它是即時的，按下完成時就有正確數字。
  /// 感測器不能用時才查 Health Connect 這段時間的步數；它可能還沒同步完，會偏少。
  Future<int> stepsDuring({required int startRaw, required DateTime from}) async {
    if (startRaw >= 0 && _raw >= startRaw) return _raw - startRaw;
    if (_healthReady) {
      try {
        return await _health.getTotalStepsInInterval(from, DateTime.now()) ?? 0;
      } catch (_) {}
    }
    return 0;
  }

  String _todayKey() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  /// 感測器回傳「開機以來累計步數」，所以每天第一次讀到時記下 baseline，
  /// 今日步數 = 目前值 − baseline + 重開機前已累積的步數。（和改版前相同）
  Future<void> _onRaw(int raw) async {
    _raw = raw;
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
    _sensorSteps = _raw - base + carry;
    _sensorDay = day;
    _emit();
    // 正在走路：健康 App 也可能剛寫入新步數，順便讀 Health Connect（最多 30 秒一次）
    if (_healthReady && DateTime.now().difference(_lastHealthRead) >= healthReadOnStepsInterval) {
      await refresh();
    }
  }

  void _emit() {
    final steps = todaySteps;
    if (steps == _lastEmitted) return;
    _lastEmitted = steps;
    _controller.add(steps);
  }

  /// 測試用：停掉計時器與感測器。
  @visibleForTesting
  Future<void> dispose() async {
    _poll?.cancel();
    await _sub?.cancel();
  }
}
