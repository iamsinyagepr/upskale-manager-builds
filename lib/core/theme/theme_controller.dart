import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers.dart';

/// Light, dark, or whatever the device says.
///
/// **Persisted, because a till is not a phone.** A shop's device sits in one
/// place under one set of lights, and the person who decided the screen was too
/// bright at 6am should not have to decide again after every restart. Following
/// the system alone got that wrong twice a day on a device nobody carries
/// outside.
///
/// System stays the default, and stays available: a tablet that dims itself in
/// the evening is doing the right thing for a counter by a window.
class ThemeController extends StateNotifier<ThemeMode> {
  ThemeController(this._prefs) : super(_read(_prefs));

  final SharedPreferences _prefs;
  static const _key = 'onln.theme_mode';

  static ThemeMode _read(SharedPreferences prefs) =>
      switch (prefs.getString(_key)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        // Anything else, including nothing, means nobody has chosen.
        _ => ThemeMode.system,
      };

  Future<void> set(ThemeMode mode) async {
    if (mode == state) return;
    state = mode;
    await _prefs.setString(_key, mode.name);
  }

  /// The next mode in the cycle, for a single button that walks all three.
  ///
  /// Light, dark, system, and round again: three states on one control, which
  /// is what an app bar has room for. The icon says which is current.
  ThemeMode get next => switch (state) {
    ThemeMode.system => ThemeMode.light,
    ThemeMode.light => ThemeMode.dark,
    ThemeMode.dark => ThemeMode.system,
  };
}

final themeControllerProvider =
    StateNotifierProvider<ThemeController, ThemeMode>(
      (ref) => ThemeController(ref.watch(sharedPreferencesProvider)),
    );

/// What each mode looks like on a button.
extension ThemeModeLabel on ThemeMode {
  IconData get icon => switch (this) {
    ThemeMode.system => Icons.brightness_auto_outlined,
    ThemeMode.light => Icons.light_mode_outlined,
    ThemeMode.dark => Icons.dark_mode_outlined,
  };

  String get label => switch (this) {
    ThemeMode.system => 'Follows the device',
    ThemeMode.light => 'Light',
    ThemeMode.dark => 'Dark',
  };
}
