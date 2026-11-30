import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'daily_calorie_reminder.dart';
import 'pages/auth_page.dart';
import 'pages/home_page.dart';
import 'pages/profile_page.dart';
import 'theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final hasToken = await Api.instance.loadToken();
  final preferences = await SharedPreferences.getInstance();
  Api.instance.onUnauthorized = () async {
    await Api.instance.logout();
    navigatorKey.currentState?.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthPage()), (_) => false);
  };
  runApp(CalorieApp(loggedIn: hasToken, preferences: preferences));
}

class CalorieApp extends StatefulWidget {
  const CalorieApp({super.key, required this.loggedIn, this.preferences});
  final bool loggedIn;
  final SharedPreferences? preferences;

  @override
  State<CalorieApp> createState() => _CalorieAppState();
}

class _CalorieAppState extends State<CalorieApp> {
  static const _darkModeKey = 'appearance.darkMode';
  late bool _darkMode = widget.preferences?.getBool(_darkModeKey) ?? false;
  DailyCalorieReminder? _reminder;

  @override
  void initState() {
    super.initState();
    final preferences = widget.preferences;
    if (preferences != null) _reminder = DailyCalorieReminder(preferences)..start();
  }

  @override
  void dispose() {
    _reminder?.dispose();
    super.dispose();
  }

  Future<void> _setDarkMode(bool enabled) async {
    setState(() => _darkMode = enabled);
    await widget.preferences?.setBool(_darkModeKey, enabled);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '熱量收支',
        navigatorKey: navigatorKey,
        navigatorObservers: [if (_reminder != null) _reminder!],
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        darkTheme: buildTheme(brightness: Brightness.dark),
        themeMode: _darkMode ? ThemeMode.dark : ThemeMode.light,
        builder: (context, child) => AppearanceSettings(
          onDarkModeChanged: _setDarkMode,
          child: child!,
        ),
        scrollBehavior: const AppScrollBehavior(),
        locale: const Locale('zh', 'TW'),
        supportedLocales: const [Locale('zh', 'TW')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: widget.loggedIn ? const StartGate() : const AuthPage(),
      );
}

/// 已登入時先確認個人資料是否完整；不完整就先填 ⑨，才能算基礎代謝。
class StartGate extends StatelessWidget {
  const StartGate({super.key});

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: Api.instance.me(),
        builder: (context, snap) {
          if (snap.hasError) return const HomePage();
          if (!snap.hasData) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          return snap.data!.complete ? const HomePage() : const ProfilePage(firstTime: true);
        },
      );
}

/// 全 App 的捲動行為：滑到頂／底時直接停住，不使用 Android 12 以後預設的「拉伸」效果（會把頁面拉變形）。
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const ClampingScrollPhysics();
}
