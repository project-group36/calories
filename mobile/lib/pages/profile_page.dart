import 'package:calorie_app/language.dart';
import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'home_page.dart';

/// ⑨ 個人資料：性別、生日、身高、體重。BMI 與基礎代謝由後端計算後顯示。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.firstTime = false});
  final bool firstTime;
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
      showError(context, tr.msgFillInSexBirthday);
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr.msgSaved)));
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
      appBar: AppBar(title: Text(tr.msgProfile), automaticallyImplyLeading: !widget.firstTime),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (widget.firstTime)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(tr.msgCompleteYourProfileToAlt, style: TextStyle(color: context.appColors.muted)),
          ),
        AppCard(
          key: _kForm,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Column(children: [
            _row(tr.msgSex, DropdownButton<String>(
              value: _gender,
              hint: Text(tr.msgSelect),
              underline: const SizedBox(),
              items: [
                DropdownMenuItem(value: 'female', child: Text(tr.msgFemale)),
                DropdownMenuItem(value: 'male', child: Text(tr.msgMale)),
              ],
              onChanged: (v) => setState(() => _gender = v),
            )),
            _row(tr.msgBirthday, TextButton(
              onPressed: _pickBirthday,
              child: Text(_birthday == null ? tr.msgSelect : '${_birthday!.year}/${_birthday!.month}/${_birthday!.day}'),
            )),
            _row(tr.msgHeight, _numField(_height, 'cm')),
            _row(tr.msgWeight, _numField(_weight, 'kg'), last: true),
          ]),
        ),
        const SizedBox(height: 12),
        Row(key: _kStats, children: [
          Expanded(child: _stat('BMI', p?.bmi?.toStringAsFixed(1) ?? '—', p?.bmiCategory ?? '')),
          const SizedBox(width: 8),
          Expanded(child: _stat(tr.msgBasalMetabolism, p?.bmr?.round().toString() ?? '—', tr.msgKcalDay)),
        ]),
        const SizedBox(height: 12),
        Text(tr.msgAgeIsCalculatedFrom,
            style: TextStyle(fontSize: 12, color: context.appColors.muted)),
        const SizedBox(height: 24),
        FilledButton(key: _kSave, onPressed: _busy ? null : _save, child: Text(tr.msgFinish)),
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
