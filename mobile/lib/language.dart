import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n/generated/app_localizations.dart';

final language = ValueNotifier(const Locale('zh', 'TW'));
final _translations = {
  for (final locale in AppLocalizations.supportedLocales)
    locale.languageCode: lookupAppLocalizations(locale),
};
AppLocalizations get tr => _translations[language.value.languageCode]!;

class LanguageButton extends StatelessWidget {
  const LanguageButton({super.key});

  @override
  Widget build(BuildContext context) {
    final english = Localizations.localeOf(context).languageCode == 'en';
    return TextButton.icon(
      icon: const Icon(Icons.language),
      label: Text(english ? '繁體中文' : 'English'),
      onPressed: () async {
        final next = english ? const Locale('zh', 'TW') : const Locale('en');
        language.value = next;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('language', next.languageCode);
      },
    );
  }
}
