// 步數來源（lib/steps.dart）的測試：用假的 Health Connect 和假的計步感測器，不需要手機。
import 'dart:async';

import 'package:calorie_app/steps.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假的 Health Connect：回應 health 套件透過 'flutter_health' channel 發出的呼叫。
class FakeHealthConnect {
  int sdkStatus = HealthConnectSdkStatus.sdkAvailable.nativeValue;
  bool granted = true;
  bool grantOnRequest = false; // 跳授權畫面時使用者按「允許」
  int todaySteps = 0;
  int intervalSteps = 0; // 跑步期間（非今天 0 點起算）的查詢結果
  bool throwOnRead = false;
  int requestCount = 0;
  int readCount = 0;
  int installCount = 0; // 打開 Play 商店幾次

  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'getHealthConnectSdkStatus':
        return sdkStatus;
      case 'installHealthConnect':
        installCount++;
        return null;
      case 'hasPermissions':
        return granted;
      case 'requestAuthorization':
        requestCount++;
        granted = grantOnRequest;
        return granted;
      case 'getTotalStepsInInterval':
        readCount++;
        if (throwOnRead) throw PlatformException(code: 'SecurityException');
        final start = DateTime.fromMillisecondsSinceEpoch(call.arguments['startTime'] as int);
        final now = DateTime.now();
        final isMidnight = start == DateTime(now.year, now.month, now.day);
        return isMidnight ? todaySteps : intervalSteps;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_health');
  late FakeHealthConnect hc;
  late StreamController<int> sensor;
  late StepService service;

  StepService make({bool sensorAllowed = true, bool isAndroid = true}) => service = StepService.test(
        health: Health(),
        isAndroid: isAndroid,
        askSensorPermission: () async => sensorAllowed,
        sensorStream: () => sensor.stream,
      );

  // 等感測器事件、SharedPreferences 這些非同步工作跑完
  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    hc = FakeHealthConnect();
    sensor = StreamController<int>.broadcast(); // 同一個測試可能建立兩次 StepService（模擬重開 App）
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, hc.handle);
  });

  tearDown(() async {
    await service.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('Health Connect 有全天步數時，用它（包含打開 App 前走的）', () async {
    hc.todaySteps = 5000;
    await make().start();
    // 感測器：今天第一次讀到 10000（當作起點），之後走了 300 步
    sensor.add(10000);
    await settle();
    sensor.add(10300);
    await settle();
    expect(service.usingHealthConnect, isTrue);
    expect(service.todaySteps, 5000);
    expect(service.permissionDenied, isFalse);
  });

  test('Health Connect 還沒同步、比感測器少時，用感測器', () async {
    hc.todaySteps = 100;
    await make().start();
    sensor.add(10000);
    await settle();
    sensor.add(10800);
    await settle();
    expect(service.todaySteps, 800);
  });

  test('重新讀取時會拿到 Health Connect 的新數字，並送出變化', () async {
    hc.todaySteps = 1000;
    await make().start();
    final seen = <int>[];
    final sub = service.stream.listen(seen.add);
    hc.todaySteps = 1500;
    await service.refresh();
    await settle();
    expect(service.todaySteps, 1500);
    expect(seen, [1500]);
    await sub.cancel();
  });

  test('感測器偵測到走路時順便讀 Health Connect，但最多 30 秒一次', () async {
    hc.todaySteps = 1000;
    await make().start(); // start 時讀一次
    final reads = hc.readCount;
    hc.todaySteps = 1200;
    sensor.add(10000);
    await settle();
    sensor.add(10010);
    await settle();
    expect(hc.readCount, reads, reason: '剛讀過，30 秒內不再讀');
    expect(service.todaySteps, 1000);
  });

  test('手機沒有 Health Connect 時只用感測器，不跳授權', () async {
    hc.sdkStatus = HealthConnectSdkStatus.sdkUnavailable.nativeValue;
    await make().start();
    sensor.add(2000);
    await settle();
    sensor.add(2450);
    await settle();
    expect(service.usingHealthConnect, isFalse);
    expect(hc.requestCount, 0);
    expect(hc.readCount, 0);
    expect(service.todaySteps, 450);
    expect(service.permissionDenied, isFalse);
  });

  test('沒有權限時只跳一次授權畫面；使用者拒絕後，下次開 App 不會再跳', () async {
    hc.granted = false;
    await make().start();
    expect(hc.requestCount, 1);
    expect(service.usingHealthConnect, isFalse);
    await service.dispose();

    await make().start(); // 模擬下次打開 App（SharedPreferences 保留）
    expect(hc.requestCount, 1);
    expect(service.usingHealthConnect, isFalse);
  });

  test('使用者在授權畫面按允許，就開始讀 Health Connect', () async {
    hc
      ..granted = false
      ..grantOnRequest = true
      ..todaySteps = 3200;
    await make().start();
    expect(hc.requestCount, 1);
    expect(service.usingHealthConnect, isTrue);
    expect(service.todaySteps, 3200);
  });

  test('感測器和 Health Connect 都不能用時，顯示未授權', () async {
    hc.granted = false;
    await make(sensorAllowed: false).start();
    expect(service.permissionDenied, isTrue);
    expect(service.todaySteps, 0);
  });

  test('只有 Health Connect（感測器被拒）時不算未授權', () async {
    hc.todaySteps = 4200;
    await make(sensorAllowed: false).start();
    expect(service.permissionDenied, isFalse);
    expect(service.todaySteps, 4200);
  });

  test('讀 Health Connect 出錯（例如 App 在背景）時保留上次的數字，不會壞掉', () async {
    hc.todaySteps = 2500;
    await make().start();
    hc.throwOnRead = true;
    await service.refresh();
    expect(service.todaySteps, 2500);
  });

  test('不是 Android（例如 iOS）就不碰 Health Connect', () async {
    hc.todaySteps = 9999;
    await make(isAndroid: false).start();
    expect(hc.readCount, 0);
    expect(service.usingHealthConnect, isFalse);
    expect(service.todaySteps, 0);
  });

  group('提醒安裝 Health Connect', () {
    test('沒裝（Android 9～13）時要提醒；按去安裝會打開商店', () async {
      hc.sdkStatus = HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired.nativeValue;
      await make().start();
      expect(service.healthConnectInstallable, isTrue);
      expect(await service.shouldAskInstall(), isTrue);
      await service.openInstallPage();
      expect(hc.installCount, 1);
    });

    test('按「先不要」後不再自動提醒，步數繼續用感測器', () async {
      hc.sdkStatus = HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired.nativeValue;
      await make().start();
      await service.declineInstall();
      expect(await service.shouldAskInstall(), isFalse);
      expect(service.healthConnectInstallable, isTrue); // 點「今日步數」卡片仍可再打開提醒
      sensor.add(5000);
      await settle();
      sensor.add(5600);
      await settle();
      expect(service.todaySteps, 600);
      await service.dispose();

      await make().start(); // 下次開 App
      expect(await service.shouldAskInstall(), isFalse);
    });

    test('裝不了的舊手機（Android 8）不提醒', () async {
      hc.sdkStatus = HealthConnectSdkStatus.sdkUnavailable.nativeValue;
      await make().start();
      expect(service.healthConnectInstallable, isFalse);
      expect(await service.shouldAskInstall(), isFalse);
    });

    test('已經有 Health Connect 就不提醒', () async {
      await make().start();
      expect(service.healthConnectInstallable, isFalse);
      expect(await service.shouldAskInstall(), isFalse);
    });

    test('從商店裝好回到 App：跳授權畫面，之後改讀 Health Connect', () async {
      hc
        ..sdkStatus = HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired.nativeValue
        ..granted = false
        ..grantOnRequest = true
        ..todaySteps = 6100;
      await make().start();
      expect(service.usingHealthConnect, isFalse);

      hc.sdkStatus = HealthConnectSdkStatus.sdkAvailable.nativeValue; // 使用者裝好了
      await service.reconnectHealthConnect();
      await service.refresh();
      expect(hc.requestCount, 1);
      expect(service.usingHealthConnect, isTrue);
      expect(service.healthConnectInstallable, isFalse);
      expect(service.todaySteps, 6100);
    });
  });

  group('跑步期間的步數', () {
    test('感測器可用時用感測器的差值（即時）', () async {
      hc.intervalSteps = 50; // Health Connect 還沒同步完
      await make().start();
      sensor.add(10000);
      await settle();
      final startRaw = service.rawCount;
      sensor.add(13000);
      await settle();
      final during = await service.stepsDuring(startRaw: startRaw, from: DateTime.now().subtract(const Duration(minutes: 20)));
      expect(during, 3000);
    });

    test('感測器不能用時改查 Health Connect 這段時間', () async {
      hc.intervalSteps = 2800;
      await make(sensorAllowed: false).start();
      final during = await service.stepsDuring(startRaw: -1, from: DateTime.now().subtract(const Duration(minutes: 20)));
      expect(during, 2800);
    });

    test('兩個都不能用時是 0', () async {
      hc.granted = false;
      await make(sensorAllowed: false).start();
      expect(await service.stepsDuring(startRaw: -1, from: DateTime.now()), 0);
    });
  });
}
