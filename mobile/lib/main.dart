import 'package:calorie_app/language.dart';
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
  language.value = preferences.getString('language') == 'en' ? const Locale('en') : const Locale('zh', 'TW');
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
  late Future<void> _ready = Api.instance.warmUp();
  DailyCalorieReminder? _reminder;

  @override
  void initState() {
    super.initState();
    language.addListener(_refreshLocale);
    final preferences = widget.preferences;
    if (preferences != null) _reminder = DailyCalorieReminder(preferences)..start();
  }

  void _refreshLocale() => setState(() {});

  @override
  void dispose() {
    language.removeListener(_refreshLocale);
    _reminder?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: tr.msgCalbalance,
        navigatorKey: navigatorKey,
        navigatorObservers: [if (_reminder != null) _reminder!],
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        scrollBehavior: const AppScrollBehavior(),
        locale: language.value,
        supportedLocales: const [Locale('zh', 'TW'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: FutureBuilder<void>(
          future: _ready,
          builder: (context, state) {
            if (state.connectionState == ConnectionState.done && !state.hasError) {
              return widget.loggedIn ? const StartGate() : const AuthPage();
            }
            return Scaffold(body: Center(child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(state.hasError ? state.error.toString() : tr.connecting,
                    textAlign: TextAlign.center),
                const SizedBox(height: 16),
                if (state.hasError)
                  FilledButton(
                    onPressed: () => setState(() { _ready = Api.instance.warmUp(); }),
                    child: Text(tr.retryConnection),
                  )
                else
                  const CircularProgressIndicator(),
              ]),
            )));
          },
        ),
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
