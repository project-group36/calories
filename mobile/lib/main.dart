import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'api.dart';
import 'pages/auth_page.dart';
import 'pages/home_page.dart';
import 'pages/profile_page.dart';
import 'theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final hasToken = await Api.instance.loadToken();
  Api.instance.onUnauthorized = () async {
    await Api.instance.logout();
    navigatorKey.currentState?.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthPage()), (_) => false);
  };
  runApp(CalorieApp(loggedIn: hasToken));
}

class CalorieApp extends StatelessWidget {
  const CalorieApp({super.key, required this.loggedIn});
  final bool loggedIn;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '熱量收支',
        navigatorKey: navigatorKey,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        scrollBehavior: const AppScrollBehavior(),
        locale: const Locale('zh', 'TW'),
        supportedLocales: const [Locale('zh', 'TW')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: loggedIn ? const StartGate() : const AuthPage(),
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
