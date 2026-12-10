import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'widgets/calorie_alert_dialog.dart';

class DailyReminderSettings {
  const DailyReminderSettings(
      {required this.deficit, required this.surplus, required this.minute});

  final int deficit, surplus, minute;

  static String _key(String userId) => 'dailyReminder.$apiBase.$userId';

  static DailyReminderSettings? read(SharedPreferences prefs, String userId) {
    final values = prefs.getStringList(_key(userId));
    if (values == null || values.length != 3) return null;
    final deficit = int.tryParse(values[0]);
    final surplus = int.tryParse(values[1]);
    final minute = int.tryParse(values[2]);
    if (deficit == null ||
        surplus == null ||
        minute == null ||
        deficit < 0 ||
        surplus < 0 ||
        minute < 0 ||
        minute >= 1440) {
      return null;
    }
    return DailyReminderSettings(
        deficit: deficit, surplus: surplus, minute: minute);
  }

  Future<bool> save(SharedPreferences prefs, String userId) =>
      prefs.setStringList(_key(userId), ['$deficit', '$surplus', '$minute']);

  static Future<bool> disable(SharedPreferences prefs, String userId) =>
      prefs.remove(_key(userId));

  bool outOfRange(double netKcal) => netKcal < -deficit || netKcal > surplus;
}

/// 在 App 前景時排程。回到前景會重新核對台北日期，跨日即作廢。
class DailyCalorieReminder extends NavigatorObserver
    with WidgetsBindingObserver {
  DailyCalorieReminder(this.preferences,
      {DateTime Function()? now,
      Future<Summary> Function()? loadSummary,
      String? Function()? currentUserId})
      : _now = now ?? DateTime.now,
        _loadSummary = loadSummary ?? Api.instance.today,
        _currentUserId = currentUserId ?? (() => Api.instance.userId);

  final SharedPreferences preferences;
  final DateTime Function() _now;
  final Future<Summary> Function() _loadSummary;
  final String? Function() _currentUserId;
  Timer? _timer;
  bool _checking = false;
  bool _disposed = false;

  static const _taipeiOffset = Duration(hours: 8);
  static const _retry = Duration(minutes: 1);

  DateTime get _taipeiNow => _now().toUtc().add(_taipeiOffset);
  bool get _foreground =>
      !_disposed &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  static String _day(DateTime taipei) =>
      taipei.toIso8601String().substring(0, 10);

  void start() => WidgetsBinding.instance.addObserver(this);

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeTop(
          Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) =>
      _schedule();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _schedule();

  void _schedule([Duration delay = Duration.zero]) {
    _timer?.cancel();
    if (_foreground) _timer = Timer(delay, _check);
  }

  Future<void> _check() async {
    if (!_foreground || _checking) return;
    final user = _currentUserId();
    final nav = navigator;
    if (user == null || nav == null) return;
    final settings = DailyReminderSettings.read(preferences, user);
    if (settings == null) return;

    final now = _taipeiNow;
    final day = _day(now);
    final due = DateTime.utc(now.year, now.month, now.day)
        .add(Duration(minutes: settings.minute));
    final shownKey = 'dailyReminderLastShown.$apiBase.$user';
    if ((preferences.getString(shownKey) ?? '').compareTo(day) >= 0) {
      _schedule(due.add(const Duration(days: 1)).difference(now));
      return;
    }
    if (now.isBefore(due)) {
      _schedule(due.difference(now));
      return;
    }

    _checking = true;
    var nextCheck = Duration.zero;
    try {
      final summary = await _loadSummary();
      final checkedAt = _taipeiNow;
      if (!_foreground ||
          !nav.mounted ||
          _currentUserId() != user ||
          _day(checkedAt) != day ||
          checkedAt.isBefore(due)) {
        return;
      }
      final latest = DailyReminderSettings.read(preferences, user);
      if (latest == null || latest.minute != settings.minute) return;
      if (summary.date != day) {
        nextCheck = _retry;
        return;
      }

      // 在開窗前先更新已提醒日期，防止切頁或重返前景時重複顯示。
      final saved = preferences.setString(shownKey, day);
      unawaited(showDialog<void>(
        context: nav.overlay!.context,
        builder: (_) => CalorieAlertDialog(
            netKcal: summary.net, outOfRange: latest.outOfRange(summary.net)),
      ));
      await saved;
    } catch (_) {
      nextCheck = _retry;
    } finally {
      _checking = false;
      _schedule(nextCheck);
    }
  }
}
