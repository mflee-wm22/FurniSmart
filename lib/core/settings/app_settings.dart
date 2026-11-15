import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Languages the app ships. `null` locale = follow the phone's language.
const supportedAppLocales = <Locale>[
  Locale('en'),
  Locale('ms'),
  Locale('zh'),
  Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
];

/// Native names, shown in the language picker regardless of current language.
String localeLabel(Locale locale) => switch ((locale.languageCode, locale.scriptCode)) {
      ('ms', _) => 'Bahasa Melayu',
      ('zh', 'Hant') => '繁體中文',
      ('zh', _) => '简体中文',
      _ => 'English',
    };

class AppSettings {
  const AppSettings({this.locale, this.themeMode = ThemeMode.system});
  final Locale? locale;
  final ThemeMode themeMode;
}

/// Language + theme, stored on the device with SharedPreferences.
/// Overridden in main.dart with the instance loaded at start-up.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError());

class AppSettingsController extends Notifier<AppSettings> {
  static const _localeKey = 'settings.locale';
  static const _themeKey = 'settings.theme';

  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  @override
  AppSettings build() {
    final tag = _prefs.getString(_localeKey);
    final theme = _prefs.getString(_themeKey);
    return AppSettings(
      locale: tag == null ? null : _fromTag(tag),
      themeMode: ThemeMode.values.firstWhere((m) => m.name == theme, orElse: () => ThemeMode.system),
    );
  }

  Future<void> setLocale(Locale? locale) async {
    state = AppSettings(locale: locale, themeMode: state.themeMode);
    if (locale == null) {
      await _prefs.remove(_localeKey);
    } else {
      await _prefs.setString(_localeKey, locale.toLanguageTag());
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = AppSettings(locale: state.locale, themeMode: mode);
    await _prefs.setString(_themeKey, mode.name);
  }

  static Locale? _fromTag(String tag) {
    for (final l in supportedAppLocales) {
      if (l.toLanguageTag() == tag) return l;
    }
    return null;
  }
}

final appSettingsProvider = NotifierProvider<AppSettingsController, AppSettings>(AppSettingsController.new);
