import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';
import '../widgets.dart';
import 'account_page.dart';
import 'advice_page.dart';
import 'auth_page.dart';
import 'formulas_page.dart';
import 'history_page.dart';
import 'profile_page.dart';

/// ② 功能選單：個人資料／歷史紀錄／詳細資訊（公式）／登出。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.tour = false});
  /// 新手教學模式：介紹完這頁的按鈕就自動回首頁。
  final bool tour;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Profile? _me;
  final _kAccount = GlobalKey();
  final _kProfile = GlobalKey();
  final _kHistory = GlobalKey();
  final _kAdvice = GlobalKey();
  final _kFormulas = GlobalKey();
  final _kLogout = GlobalKey();

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
              TourStep(target: _kAccount, tapTarget: true, title: '帳號設定', body: '換頭像、改帳號名稱和密碼。'),
            ], open: () => const AccountPage(tour: true)),
            TourPart([
              TourStep(target: _kProfile, tapTarget: true, title: '個人資料', body: '性別、生日、身高、體重，用來計算基礎代謝和 BMI。'),
            ], open: () => const ProfilePage(tour: true)),
            TourPart([
              TourStep(target: _kHistory, tapTarget: true, title: '歷史紀錄', body: '用日／週／月查看過去的熱量收支。'),
            ], open: () => const HistoryPage(tour: true)),
            TourPart([
              TourStep(target: _kFormulas, tapTarget: true, title: '詳細資訊', body: 'App 用到的所有計算公式都列在這裡。'),
            ], open: () => const FormulasPage(tour: true)),
            TourPart([
              TourStep(target: _kLogout, title: '登出', body: '登出目前的帳號。介紹到這裡，開始使用吧！'),
            ], lastLabel: '開始使用'),
          ]);
    }
  }

  Future<void> _load() async {
    try {
      final me = await Api.instance.me();
      if (mounted) setState(() => _me = me);
    } catch (_) {}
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

  @override
  Widget build(BuildContext context) {
    final me = _me;
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        // 點頭像這一欄 → 帳號設定（換頭像、改帳號密碼）
        Material(
          key: _kAccount,
          color: AppColors.card,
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
                    Text(me == null ? '' : '@${me.username}', style: const TextStyle(color: AppColors.muted)),
                  ]),
                ),
                const Text('帳號設定', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                const Icon(Icons.chevron_right, color: AppColors.muted),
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
              const Divider(height: 1, color: AppColors.line),
              _item(Icons.bar_chart, '歷史紀錄', () => _go(const HistoryPage()), key: _kHistory),
              const Divider(height: 1, color: AppColors.line),
              _item(Icons.restaurant_outlined, '飲食建議', () => _go(const AdvicePage()), key: _kAdvice),
              const Divider(height: 1, color: AppColors.line),
              _item(Icons.info_outline, '詳細資訊（計算公式）', () => _go(const FormulasPage()), key: _kFormulas),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: _kLogout,
              leading: const IconTile(Icons.logout, positive: false),
              title: const Text('登出', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w600)),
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
        trailing: const Icon(Icons.chevron_right, color: AppColors.muted),
        onTap: onTap,
      );
}
