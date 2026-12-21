import 'package:calorie_app/language.dart';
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
      : TimeOfDay(hour: _saved.minute ~/ 60, minute: _saved.minute % 60);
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
      if (!await action()) throw StateError(tr.msgCouldNotSaveReminder);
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
      showError(context, tr.msgCouldNotSaveReminderAlt);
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
            int.tryParse(value ?? '') == null ? tr.msgEnterAWholeNumber : null,
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr.msgDailyCalorieReminder)),
        body: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(tr.msgSetADailyNet),
              const SizedBox(height: 16),
              _limit(tr.msgDeficitLimit, _deficit),
              const SizedBox(height: 12),
              _limit(tr.msgSurplusLimit, _surplus),
              const SizedBox(height: 16),
              FormField<TimeOfDay>(
                initialValue: _time,
                validator: (value) => value == null ? tr.msgSelectATime : null,
                builder: (field) => InputDecorator(
                  decoration: InputDecoration(
                      labelText: tr.msgReminderTimeTaipei, errorText: field.errorText),
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_time?.format(context) ?? tr.msgChooseTime),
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
              Text(tr.msgMissedRemindersAppearWhen),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: _saving ? null : _save, child: Text(tr.msgSaveReminder)),
              if (_saved != null)
                TextButton(
                  onPressed: _saving
                      ? null
                      : () => _write(() => DailyReminderSettings.disable(
                          widget.preferences, widget.userId)),
                  child: Text(tr.msgDisableReminder),
                ),
            ],
          ),
        ),
      );
}
