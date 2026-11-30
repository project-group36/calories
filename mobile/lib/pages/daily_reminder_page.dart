import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../daily_calorie_reminder.dart';
import '../widgets.dart';

class DailyReminderPage extends StatefulWidget {
  const DailyReminderPage(
      {super.key, required this.preferences, required this.userId});

  final SharedPreferences preferences;
  final String userId;

  @override
  State<DailyReminderPage> createState() => _DailyReminderPageState();
}

class _DailyReminderPageState extends State<DailyReminderPage> {
  final _form = GlobalKey<FormState>();
  late final _saved =
      DailyReminderSettings.read(widget.preferences, widget.userId);
  late final _deficit = TextEditingController(text: _saved?.deficit.toString());
  late final _surplus = TextEditingController(text: _saved?.surplus.toString());
  late TimeOfDay? _time = _saved == null
      ? null
      : TimeOfDay(hour: _saved!.minute ~/ 60, minute: _saved!.minute % 60);
  bool _saving = false;

  @override
  void dispose() {
    _deficit.dispose();
    _surplus.dispose();
    super.dispose();
  }

  Future<void> _write(Future<bool> Function() action) async {
    setState(() => _saving = true);
    try {
      if (!await action()) throw StateError('無法儲存提醒設定');
      if (!mounted) return;
      final route = ModalRoute.of(context)!;
      if (route.isCurrent) {
        Navigator.of(context).pop();
      } else {
        Navigator.of(context).removeRoute(route);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showError(context, '無法儲存提醒設定，請再試一次。');
    }
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final time = _time!;
    final settings = DailyReminderSettings(
      deficit: int.parse(_deficit.text),
      surplus: int.parse(_surplus.text),
      minute: time.hour * 60 + time.minute,
    );
    _write(() => settings.save(widget.preferences, widget.userId));
  }

  Widget _limit(String label, TextEditingController controller) =>
      TextFormField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label, suffixText: 'kcal'),
        validator: (value) =>
            int.tryParse(value ?? '') == null ? '請輸入 0 或正整數' : null,
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('每日熱量提醒')),
        body: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('設定你希望每日淨熱量落在的區間。超出區間時，提醒會加上警示。'),
              const SizedBox(height: 16),
              _limit('赤字上限（−）', _deficit),
              const SizedBox(height: 12),
              _limit('盈餘上限（＋）', _surplus),
              const SizedBox(height: 16),
              FormField<TimeOfDay>(
                initialValue: _time,
                validator: (value) => value == null ? '請選擇提醒時間' : null,
                builder: (field) => InputDecorator(
                  decoration: InputDecoration(
                      labelText: '提醒時間（台北時間）', errorText: field.errorText),
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_time?.format(context) ?? '選擇時間'),
                    trailing: const Icon(Icons.schedule),
                    onTap: _saving
                        ? null
                        : () async {
                            final picked = await showTimePicker(
                                context: context,
                                initialTime: _time ?? TimeOfDay.now());
                            if (picked == null || !mounted) return;
                            setState(() => _time = picked);
                            field.didChange(picked);
                          },
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text('每天在 App 內提醒一次。錯過時間會在當天再次開啟時顯示。'),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: _saving ? null : _save, child: const Text('儲存提醒')),
              if (_saved != null)
                TextButton(
                  onPressed: _saving
                      ? null
                      : () => _write(() => DailyReminderSettings.disable(
                          widget.preferences, widget.userId)),
                  child: const Text('停用提醒'),
                ),
            ],
          ),
        ),
      );
}
