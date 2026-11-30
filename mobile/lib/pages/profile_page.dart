import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';
import '../widgets.dart';
import 'home_page.dart';

/// ⑨ 個人資料：性別、生日、身高、體重。BMI 與基礎代謝由後端計算後顯示。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.firstTime = false, this.tour = false});
  final bool firstTime;
  /// 新手教學模式：介紹完自動回上一頁。
  final bool tour;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Profile? _profile;
  String? _gender;
  DateTime? _birthday;
  final _height = TextEditingController();
  final _weight = TextEditingController();
  bool _busy = false;
  final _kForm = GlobalKey();
  final _kStats = GlobalKey();
  final _kSave = GlobalKey();

  @override
  void initState() {
    super.initState();
    Api.instance.me().then(_apply).catchError((Object e) {
      if (mounted) showError(context, e);
    });
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
              TourStep(target: _kForm, title: '輸入資料', body: '在這裡填性別、生日、身高和體重。'),
              TourStep(target: _kStats, title: 'BMI 與基礎代謝', body: '依你的資料自動算出 BMI、體位分類和每天的基礎代謝。'),
              TourStep(target: _kSave, title: '儲存', body: '改完按「完成」儲存，首頁的基礎代謝也會跟著更新。'),
            ]),
          ]);
    }
  }

  void _apply(Profile p) {
    if (!mounted) return;
    setState(() {
      _profile = p;
      _gender = p.gender;
      _birthday = p.birthday;
      if (p.heightCm != null) _height.text = p.heightCm!.toStringAsFixed(0);
      if (p.weightKg != null) _weight.text = p.weightKg!.toStringAsFixed(1);
    });
  }

  Future<void> _save() async {
    final height = double.tryParse(_height.text), weight = double.tryParse(_weight.text);
    if (_gender == null || _birthday == null || height == null || weight == null) {
      showError(context, '請填完性別、生日、身高、體重，才能計算基礎代謝');
      return;
    }
    setState(() => _busy = true);
    try {
      final b = _birthday!;
      final p = await Api.instance.updateMe({
        'gender': _gender,
        'birthday': '${b.year}-${b.month.toString().padLeft(2, '0')}-${b.day.toString().padLeft(2, '0')}',
        'height_cm': height,
        'weight_kg': weight,
      });
      _apply(p);
      if (!mounted) return;
      if (widget.firstTime) {
        Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const HomePage()), (_) => false);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已儲存')));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickBirthday() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthday ?? DateTime(2005, 1, 1),
      firstDate: DateTime(1920),
      lastDate: DateTime.now(),
    );
    if (picked != null) setState(() => _birthday = picked);
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    return Scaffold(
      appBar: AppBar(title: const Text('個人資料'), automaticallyImplyLeading: !widget.firstTime),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (widget.firstTime)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('先填個人資料，才能計算你每天的基礎代謝。', style: TextStyle(color: context.appColors.muted)),
          ),
        AppCard(
          key: _kForm,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Column(children: [
            _row('性別', DropdownButton<String>(
              value: _gender,
              hint: const Text('選擇'),
              underline: const SizedBox(),
              items: const [
                DropdownMenuItem(value: 'female', child: Text('女')),
                DropdownMenuItem(value: 'male', child: Text('男')),
              ],
              onChanged: (v) => setState(() => _gender = v),
            )),
            _row('生日', TextButton(
              onPressed: _pickBirthday,
              child: Text(_birthday == null ? '選擇' : '${_birthday!.year}/${_birthday!.month}/${_birthday!.day}'),
            )),
            _row('身高', _numField(_height, 'cm')),
            _row('體重', _numField(_weight, 'kg'), last: true),
          ]),
        ),
        const SizedBox(height: 12),
        Row(key: _kStats, children: [
          Expanded(child: _stat('BMI', p?.bmi?.toStringAsFixed(1) ?? '—', p?.bmiCategory ?? '')),
          const SizedBox(width: 8),
          Expanded(child: _stat('基礎代謝', p?.bmr?.round().toString() ?? '—', 'kcal／天')),
        ]),
        const SizedBox(height: 12),
        Text('年齡由生日自動換算。基礎代謝用 Mifflin-St Jeor 公式計算，可在「詳細資訊」查看。',
            style: TextStyle(fontSize: 12, color: context.appColors.muted)),
        const SizedBox(height: 24),
        FilledButton(key: _kSave, onPressed: _busy ? null : _save, child: const Text('完成')),
      ]),
    );
  }

  Widget _row(String label, Widget field, {bool last = false}) => Container(
        decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: context.appColors.line))),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Text(label, style: TextStyle(color: context.appColors.muted)),
          const Spacer(),
          field,
        ]),
      );

  Widget _numField(TextEditingController c, String unit) => SizedBox(
        width: 120,
        child: TextField(
          controller: c,
          textAlign: TextAlign.right,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            suffixText: unit,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
        ),
      );

  Widget _stat(String label, String value, String sub) => AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontSize: 11, color: context.appColors.muted)),
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          Text(sub, style: TextStyle(fontSize: 11, color: context.appColors.limeInk, fontWeight: FontWeight.w600)),
        ]),
      );
}
