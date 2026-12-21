import 'package:calorie_app/language.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../theme.dart';
import '../widgets.dart';
import 'home_page.dart';
import 'profile_page.dart';

/// ⑨ 登入／註冊。帳號密碼規則由後端驗證，這裡只顯示提示文字和後端回傳的錯誤。
class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  int _mode = 1; // 0 登入、1 註冊
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false; // 點眼睛切換密碼明碼顯示

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      final complete = _mode == 0
          ? await Api.instance.login(_username.text.trim(), _password.text)
          : await Api.instance.register(_name.text.trim(), _username.text.trim(), _password.text);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => complete ? const HomePage() : const ProfilePage(firstTime: true)),
        (_) => false,
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    final register = _mode == 1;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 28, 20, 20), children: [
          const Align(alignment: Alignment.centerRight, child: LanguageButton()),
          Row(children: [
            Container(
              width: 34, height: 34,
              decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.local_fire_department, size: 20),
            ),
            const SizedBox(width: 8),
            Text(tr.msgCalbalance, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 18),
          Text(register ? tr.msgCreateAnAccountNto : tr.msgWelcomeBack,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.25)),
          const SizedBox(height: 18),
          Segmented(labels: [tr.msgSignIn, tr.msgSignUp], index: _mode, onChanged: (i) => setState(() => _mode = i)),
          const SizedBox(height: 18),
          if (register) ...[
            _field(tr.msgName, _name),
            const SizedBox(height: 12),
          ],
          _field(tr.msgUsername, _username, hint: register ? tr.msgCharactersAZAndAlt : null),
          const SizedBox(height: 12),
          _field(tr.msgPassword, _password, isPassword: true, hint: register ? tr.msgCharactersWithLettersAnd : null),
          const SizedBox(height: 28),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: context.appColors.onInk))
                : Text(register ? tr.msgSignUp : tr.msgSignIn),
          ),
        ]),
      ),
    );
  }

  Widget _field(String label, TextEditingController c, {bool isPassword = false, String? hint}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.appColors.muted)),
          const SizedBox(height: 4),
          TextField(
            controller: c,
            // 密碼預設遮起來；點眼睛才顯示明碼
            obscureText: isPassword && !_showPassword,
            autocorrect: false,
            enableSuggestions: !isPassword,
            decoration: isPassword
                ? InputDecoration(
                    suffixIcon: IconButton(
                      icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility, color: context.appColors.muted),
                      tooltip: _showPassword ? tr.msgHidePassword : tr.msgShowPassword,
                      onPressed: () => setState(() => _showPassword = !_showPassword),
                    ),
                  )
                // 不能寫 null：TextField 的 decoration 為 null 會連主題的底色、外框都拿掉，輸入框就看不見
                : const InputDecoration(),
          ),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(hint, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
          ],
        ],
      );
}
