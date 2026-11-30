import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';
import '../widgets.dart';

/// 帳號設定：點頭像換頭像，下方列出帳號、密碼，點進去可以修改。
/// 規則比照 Instagram（後端 schemas.py 會再檢查一次，這裡只是即時提示）。
class AccountPage extends StatefulWidget {
  const AccountPage({super.key, this.tour = false});
  /// 新手教學模式：介紹完自動回上一頁。
  final bool tour;
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  Profile? _me;
  bool _uploading = false;
  final _kAvatar = GlobalKey();
  final _kRows = GlobalKey();

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
              TourStep(target: _kAvatar, circle: true, title: '換頭像', body: '點頭像可以從相簿選擇或拍照，換成自己的頭像。'),
              TourStep(target: _kRows, title: '帳號與密碼', body: '點進去可以修改帳號名稱和密碼。'),
            ]),
          ]);
    }
  }

  Future<void> _load() async {
    try {
      final me = await Api.instance.me();
      if (mounted) setState(() => _me = me);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _changeAvatar() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('從相簿選擇'),
              onTap: () => Navigator.pop(context, 'gallery')),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('拍照'),
              onTap: () => Navigator.pop(context, 'camera')),
          if (_me?.avatarVersion != null)
            ListTile(
              leading: Icon(Icons.delete_outline, color: context.appColors.red),
              title: Text('移除頭像', style: TextStyle(color: context.appColors.red)),
              onTap: () => Navigator.pop(context, 'remove'),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (choice == null) return;
    setState(() => _uploading = true);
    try {
      Profile me;
      if (choice == 'remove') {
        me = await Api.instance.deleteAvatar();
      } else {
        // 縮到 512px、轉 JPEG 再上傳，後端限制 1 MB
        final file = await ImagePicker().pickImage(
          source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 512,
          maxHeight: 512,
          imageQuality: 85,
          preferredCameraDevice: CameraDevice.front,
        );
        if (file == null) return;
        me = await Api.instance.uploadAvatar(await file.readAsBytes());
      }
      if (mounted) setState(() => _me = me);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _open(Widget page) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => page));
    if (changed == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
    return Scaffold(
      appBar: AppBar(title: const Text('帳號設定')),
      body: me == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 24, 16, 16), children: [
              Center(
                child: Semantics(
                  button: true,
                  label: '變更頭像',
                  child: GestureDetector(
                    key: _kAvatar,
                    onTap: _uploading ? null : _changeAvatar,
                    child: Stack(children: [
                      UserAvatar(profile: me, radius: 56),
                      if (_uploading)
                        const Positioned.fill(
                          child: CircleAvatar(backgroundColor: Color(0x99FFFFFF), child: CircularProgressIndicator()),
                        ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: context.appColors.ink,
                            shape: BoxShape.circle,
                            border: Border.all(color: context.appColors.ground, width: 3),
                          ),
                          child: Icon(Icons.photo_camera, size: 16, color: context.appColors.onInk),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text('點頭像可變更頭像', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: context.appColors.muted)),
              const SizedBox(height: 12),
              Text(me.displayName, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              Text('@${me.username}', textAlign: TextAlign.center, style: TextStyle(color: context.appColors.muted)),
              const SizedBox(height: 24),
              AppCard(
                key: _kRows,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                // 透明 Material：讓 ListTile 的點擊水波紋不被 AppCard 的底色蓋住
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(children: [
                    _row(Icons.alternate_email, '帳號', me.username, () => _open(UsernameEditPage(current: me.username))),
                    Divider(height: 1, indent: 60, color: context.appColors.line),
                    _row(Icons.lock_outline, '密碼', '••••••••', () => _open(const PasswordEditPage())),
                  ]),
                ),
              ),
            ]),
    );
  }

  Widget _row(IconData icon, String label, String value, VoidCallback onTap) => ListTile(
        leading: IconTile(icon, positive: true),
        title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(value, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.appColors.muted)),
          ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, color: context.appColors.muted),
        ]),
        onTap: onTap,
      );
}

// ---------- 規則（與後端 schemas.py 一致） ----------
String? usernameProblem(String raw) {
  final v = raw.trim().toLowerCase();
  if (v.isEmpty) return '請輸入帳號';
  if (v.length > 30) return '帳號最多 30 個字元';
  if (!RegExp(r'^[a-z0-9._]+$').hasMatch(v)) return '只能使用英文、數字、. 和 _';
  if (v.startsWith('.') || v.endsWith('.')) return '不能以 . 開頭或結尾';
  if (v.contains('..')) return '不能有連續的 .';
  return null;
}

class UsernameEditPage extends StatefulWidget {
  const UsernameEditPage({super.key, required this.current});
  final String current;
  @override
  State<UsernameEditPage> createState() => _UsernameEditPageState();
}

class _UsernameEditPageState extends State<UsernameEditPage> {
  late final _c = TextEditingController(text: widget.current);
  bool _busy = false;
  String? _serverError;

  Future<void> _save() async {
    if (usernameProblem(_c.text) != null) return;
    setState(() {
      _busy = true;
      _serverError = null;
    });
    try {
      await Api.instance.changeUsername(_c.text.trim().toLowerCase());
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) setState(() => _serverError = e.message);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final problem = _c.text == widget.current ? null : usernameProblem(_c.text);
    final canSave = !_busy && problem == null && _c.text.trim().toLowerCase() != widget.current;
    return Scaffold(
      appBar: AppBar(title: const Text('帳號')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: _c,
          autofocus: true,
          enabled: !_busy,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.visiblePassword, // 英數鍵盤，不跳出中文輸入法
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9._]')),
            LengthLimitingTextInputFormatter(30),
          ],
          onChanged: (_) => setState(() => _serverError = null),
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: '帳號',
            prefixText: '@',
            counterText: '${_c.text.length}/30',
            errorText: problem ?? _serverError,
          ),
        ),
        const SizedBox(height: 8),
        Text('1–30 個字元，可用英文、數字、句點（.）和底線（_），不分大小寫；不能以句點開頭或結尾，也不能連續兩個句點。'
            '改完之後請用新帳號登入。',
            style: TextStyle(fontSize: 12, color: context.appColors.muted)),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: canSave ? _save : null,
          child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('儲存'),
        ),
      ]),
    );
  }
}

class PasswordEditPage extends StatefulWidget {
  const PasswordEditPage({super.key});
  @override
  State<PasswordEditPage> createState() => _PasswordEditPageState();
}

class _PasswordEditPageState extends State<PasswordEditPage> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _show = false, _busy = false;
  String? _serverError;

  Map<String, bool> get _rules {
    final p = _next.text;
    return {
      '8–64 個字元': p.length >= 8 && p.length <= 64,
      '包含英文字母': RegExp(r'[A-Za-z]').hasMatch(p),
      '包含數字': RegExp(r'\d').hasMatch(p),
      '不含空白': p.isNotEmpty && !RegExp(r'\s').hasMatch(p),
      '和目前的密碼不同': p.isNotEmpty && p != _current.text,
      '兩次輸入相同': p.isNotEmpty && p == _confirm.text,
    };
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _serverError = null;
    });
    try {
      await Api.instance.changePassword(_current.text, _next.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('密碼已更新')));
      Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) setState(() => _serverError = e.message);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rules;
    final canSave = !_busy && _current.text.isNotEmpty && rules.values.every((ok) => ok);
    return Scaffold(
      appBar: AppBar(title: const Text('變更密碼')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        _field('目前的密碼', _current, autofocus: true, error: _serverError),
        const SizedBox(height: 12),
        _field('新密碼', _next),
        const SizedBox(height: 12),
        _field('再輸入一次新密碼', _confirm),
        const SizedBox(height: 12),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final r in rules.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Icon(r.value ? Icons.check_circle : Icons.radio_button_unchecked,
                      size: 18, color: r.value ? context.appColors.limeInk : context.appColors.muted),
                  const SizedBox(width: 8),
                  Text(r.key, style: TextStyle(color: r.value ? context.appColors.ink : context.appColors.muted)),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: canSave ? _save : null,
          child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('更新密碼'),
        ),
      ]),
    );
  }

  Widget _field(String label, TextEditingController c, {bool autofocus = false, String? error}) => TextField(
        controller: c,
        autofocus: autofocus,
        enabled: !_busy,
        obscureText: !_show,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.visiblePassword,
        inputFormatters: [LengthLimitingTextInputFormatter(64)],
        onChanged: (_) => setState(() => _serverError = error == null ? _serverError : null),
        decoration: InputDecoration(
          labelText: label,
          errorText: error,
          // 點眼睛切換三個密碼欄位的明碼顯示（共用同一個開關）
          suffixIcon: IconButton(
            icon: Icon(_show ? Icons.visibility_off : Icons.visibility, color: context.appColors.muted),
            tooltip: _show ? '隱藏密碼' : '顯示密碼',
            onPressed: () => setState(() => _show = !_show),
          ),
        ),
      );
}
