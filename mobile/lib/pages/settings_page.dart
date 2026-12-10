import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';
import '../widgets.dart';
import 'account_page.dart';
import 'advice_page.dart';
import 'auth_page.dart';
import 'daily_reminder_page.dart';
import 'formulas_page.dart';
import 'history_page.dart';
import 'profile_page.dart';

/// ② 功能選單：個人資料／歷史紀錄／飲食建議／詳細資訊（公式）／登出。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.tour = false});
  /// 新手教學：介紹完這頁的選項就自動回首頁（教學的最後一層）。
  final bool tour;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Profile? _me;
  bool _tourStarted = false;
  final _kAccount = GlobalKey();
  final _kProfile = GlobalKey();
  final _kHistory = GlobalKey();
  final _kAdvice = GlobalKey();
  final _kFormulas = GlobalKey();
  final _kDailyReminder = GlobalKey();
  final _kLogout = GlobalKey();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final me = await Api.instance.me();
      if (mounted) setState(() => _me = me);
      // 等資料載入、選項畫出來後才開始教學，才量得到位置
      if (widget.tour && mounted && !_tourStarted) {
        _tourStarted = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _runTour());
      }
    } catch (_) {}
  }

  /// 新手教學的最後一層：把設定頁各選項亮出來簡短介紹，最後一步按「開始使用」結束、回首頁。
  Future<void> _runTour() async {
    if (!mounted) return;
    await showOnboardingTour(context, [
      TourStep(target: _kAccount, title: '帳號設定', body: '換頭像、改帳號名稱和密碼。'),
      TourStep(target: _kProfile, title: '個人資料', body: '填性別、生日、身高、體重，用來算基礎代謝。'),
      TourStep(target: _kHistory, title: '歷史紀錄', body: '用日／週／月看過去的熱量收支。'),
      TourStep(target: _kAdvice, title: '飲食建議', body: '分析近 7 天飲食，給你具體建議。'),
      TourStep(target: _kFormulas, title: '詳細資訊', body: 'App 用到的所有計算公式都在這裡。'),
    ], lastLabel: '開始使用');
    if (mounted) Navigator.of(context).pop(); // 回首頁，教學結束
  }

  Future<void> _go(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _load();
  }

  Future<void> _logout() async {
    await Api.instance.logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthPage()), (_) => false);
  }

  Future<void> _openDailyReminder(String userId) async {
    final preferences = await SharedPreferences.getInstance();
    if (!mounted || Api.instance.userId != userId) return;
    await _go(DailyReminderPage(preferences: preferences, userId: userId));
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    final userId = Api.instance.userId;
    final appearance = AppearanceSettings.maybeOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        // 點頭像這一欄 → 帳號設定（換頭像、改帳號密碼）
        Material(
          key: _kAccount,
          color: context.appColors.card,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => _go(const AccountPage()),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                UserAvatar(profile: me),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(me?.displayName ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    Text(me == null ? '' : '@${me.username}', style: TextStyle(color: context.appColors.muted)),
                  ]),
                ),
                Text('帳號設定', style: TextStyle(fontSize: 12, color: context.appColors.muted)),
                Icon(Icons.chevron_right, color: context.appColors.muted),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 16),
        const SectionLabel('帳號'),
        const SizedBox(height: 8),
        // ListTile 的點擊水波紋畫在最近的 Material 上；AppCard 的底色會蓋住它，所以包一層透明 Material
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Material(
            type: MaterialType.transparency,
            child: Column(children: [
              _item(Icons.person_outline, '個人資料', () => _go(const ProfilePage()), key: _kProfile),
              Divider(height: 1, color: context.appColors.line),
              _item(Icons.bar_chart, '歷史紀錄', () => _go(const HistoryPage()), key: _kHistory),
              Divider(height: 1, color: context.appColors.line),
              _item(Icons.restaurant_outlined, '飲食建議', () => _go(const AdvicePage()), key: _kAdvice),
              Divider(height: 1, color: context.appColors.line),
              _item(Icons.info_outline, '詳細資訊（計算公式）', () => _go(const FormulasPage()), key: _kFormulas),
              if (userId != null) ...[
                Divider(height: 1, color: context.appColors.line),
                _item(Icons.notifications_outlined, '每日熱量提醒', () => _openDailyReminder(userId), key: _kDailyReminder),
              ],
            ]),
          ),
        ),
        if (appearance != null) ...[
          const SizedBox(height: 16),
          const SectionLabel('外觀'),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                secondary: const IconTile(Icons.dark_mode_outlined, positive: true),
                title: const Text('深色模式', style: TextStyle(fontWeight: FontWeight.w600)),
                value: Theme.of(context).brightness == Brightness.dark,
                onChanged: appearance.onDarkModeChanged,
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: _kLogout,
              leading: const IconTile(Icons.logout, positive: false),
              title: Text('登出', style: TextStyle(color: context.appColors.red, fontWeight: FontWeight.w600)),
              onTap: _logout,
            ),
          ),
        ),
      ]),
    );
  }

  Widget _item(IconData icon, String label, VoidCallback onTap, {Key? key}) => ListTile(
        key: key,
        leading: IconTile(icon, positive: true),
        title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        trailing: Icon(Icons.chevron_right, color: context.appColors.muted),
        onTap: onTap,
      );
}
