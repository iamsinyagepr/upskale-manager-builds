import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers.dart';

/// Makes the device demand attention when an order arrives.
///
/// A kitchen display is not looked at. It sits on a shelf while somebody works
/// — often in another room, often with a fryer going — and the whole point of a
/// live feed is that nobody has to watch it. That only holds if the device is
/// loud enough to fetch someone who is not standing in front of it.
///
/// So this is not a single polite chime. It repeats, at full volume on the
/// media stream, vibrating with each pass, until it has run [repeats] times or
/// somebody acknowledges the order — and how many times is a setting, because
/// a quiet café and a busy kitchen want different answers and neither is wrong.
class OrderAlert {
  OrderAlert(this._prefs);

  final SharedPreferences _prefs;
  final AudioPlayer _player = AudioPlayer();

  static const _enabledKey = 'onln.alert_sound';
  static const _toneKey = 'onln.alert_tone';
  static const _repeatsKey = 'onln.alert_repeats';

  /// The gap between passes. Long enough to be a pattern rather than a drone,
  /// short enough that somebody walking back from the kitchen hears the next
  /// one.
  static const _gap = Duration(milliseconds: 1400);

  /// What the chooser offers. Three is the default: enough to reach the back
  /// of a shop, not so many that a quiet afternoon becomes irritating.
  static const repeatOptions = [1, 3, 5, 10];

  /// Which sound. Stored by name so an asset can be swapped without
  /// invalidating what every shop has already chosen.
  AlertTone get tone => AlertTone.parse(_prefs.getString(_toneKey));

  Future<void> setTone(AlertTone value) =>
      _prefs.setString(_toneKey, value.name);

  Timer? _loop;
  int _remaining = 0;

  /// Whether the current ring ignores [repeats] and goes until [stop] is
  /// called from outside — a driver's offer, which has no fixed count of
  /// chances to be noticed and must keep going for as long as it is still
  /// answerable. Every other caller (a new order arriving on the till) keeps
  /// the ordinary counted ring.
  bool _untilStopped = false;

  bool get enabled => _prefs.getBool(_enabledKey) ?? true;

  Future<void> setEnabled(bool value) async {
    await _prefs.setBool(_enabledKey, value);
    if (!value) stop();
  }

  int get repeats => _prefs.getInt(_repeatsKey) ?? 3;

  Future<void> setRepeats(int value) => _prefs.setInt(_repeatsKey, value);

  /// Whether it is currently ringing — the UI uses this to offer a stop.
  bool get isRinging => _remaining > 0;

  /// Starts the alert.
  ///
  /// Restarts rather than stacking: two orders landing together should make one
  /// noise, not two overlapping ones.
  ///
  /// [untilStopped] ignores [repeats] and keeps ringing every [_gap] until
  /// [stop] is called — a driver's offer counts down on its own card, not on
  /// a fixed number of chimes, and a ring that gave up on its own after three
  /// passes while the offer was still perfectly answerable is the ring going
  /// quiet before the thing it was announcing did.
  Future<void> ring({bool untilStopped = false}) async {
    if (!enabled) return;

    stop();
    _untilStopped = untilStopped;
    _remaining = untilStopped ? 1 : repeats;
    await _pass();

    _loop = Timer.periodic(_gap, (timer) async {
      if (!_untilStopped && _remaining <= 0) {
        stop();
        return;
      }
      await _pass();
    });
  }

  /// Silences it. Called when somebody opens the order, acts on it, or taps
  /// the alert away — the point is to be noticed, not to be endured.
  void stop() {
    _loop?.cancel();
    _loop = null;
    _remaining = 0;
    _untilStopped = false;
    unawaited(_player.stop());
  }

  Future<void> _pass() async {
    if (!_untilStopped) _remaining--;

    try {
      // Full volume on this player specifically. A till whose media volume is
      // half-way down is the normal state of a shared device, and an alert
      // nobody hears is not an alert.
      await _player.setVolume(1);
      await _player.stop();
      await _player.play(AssetSource(tone.asset));
    } catch (_) {
      // No audio device, or audio focus refused. The buzz still helps.
    }

    try {
      // Twice, spaced — one buzz reads as an incidental tap on the table.
      await HapticFeedback.heavyImpact();
      await Future<void>.delayed(const Duration(milliseconds: 180));
      await HapticFeedback.heavyImpact();
    } catch (_) {
      // No vibrator.
    }
  }

  void dispose() {
    stop();
    unawaited(_player.dispose());
  }
}

final orderAlertProvider = Provider<OrderAlert>((ref) {
  final alert = OrderAlert(ref.watch(sharedPreferencesProvider));
  ref.onDispose(alert.dispose);
  return alert;
});

/// The sounds a shop can pick between.
///
/// Five, and they differ in **shape** rather than only in pitch. Two tones that
/// differ by a few hundred hertz are indistinguishable across a room with an
/// extractor fan running, which defeats the point — a shop chooses one so that
/// theirs is not the one the shop next door is using.
enum AlertTone {
  chime,
  knock,
  soft,
  bright,
  low;

  static AlertTone parse(String? raw) => switch (raw) {
    'knock' => knock,
    'soft' => soft,
    'bright' => bright,
    'low' => low,
    _ => chime,
  };

  String get asset => 'sounds/$name.wav';

  String get label => switch (this) {
    chime => 'Chime',
    knock => 'Knock',
    soft => 'Soft',
    bright => 'Bright',
    low => 'Low',
  };

  /// Which room it suits, which is the thing somebody is actually choosing on.
  String get detail => switch (this) {
    chime => 'Two rising notes. The default.',
    knock => 'Three flat taps. Cuts through kitchen noise best.',
    soft => 'A long fall. For a quiet room.',
    bright => 'Four notes climbing. Carries furthest.',
    low => 'Two low notes. A signal, not a jingle.',
  };
}
