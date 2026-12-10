import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data' show Int64List;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../orders/order_alert.dart';
import '../driver/jobs_controller.dart';

/// **Two channels, because two of these are work and one is news.**
///
/// A driver being offered a delivery and a shop with an order in its queue both
/// have sixty seconds to act; a customer-style status update does not. Android
/// lets a person mute a channel, and putting all three on one means somebody
/// silencing the chatter also silences the thing they are paid to answer.
///
/// **`_v2`, not `onln_urgent`.** A channel's sound, vibration and audio
/// usage are fixed the moment Android first creates it — changing this
/// file's own [AndroidNotificationChannel] afterwards does nothing on a
/// device that already has the old one, which is exactly the bug that
/// shipped this comment: `onln_urgent` went out with the platform's own
/// generic ping and a single default buzz, and every phone that had
/// already seen a notification on it was stuck there for good. A new
/// channel id is the only way Android lets a later version actually change
/// this. The old id is simply abandoned; Android does not need it deleted.
const _urgentChannel = 'onln_urgent_v2';
const _urgentName = 'Orders and offers';
const _urgentDescription =
    'A new order to accept, or a delivery you are being offered. Rings on '
    'the alarm volume, not the notification one, because the sixty seconds '
    'to answer run out whether you noticed a quiet ping or not.';

const _quietChannel = 'onln_updates';
const _quietName = 'Updates';
const _quietDescription = 'Everything else.';

/// [_urgentChannel]'s silent twin — same importance, no sound or vibration
/// of its own.
///
/// Used only by [_onForeground]'s local notification. That path exists so an
/// offer still lands in the notification drawer while the app is open and on
/// screen; the sound and the vibration for that moment are [OrderAlert.ring],
/// called right alongside it. Showing that notification on [_urgentChannel]
/// too meant the channel's own tone and the app's own tone played on top of
/// each other — one offer, two rings.
///
/// The FCM-drawn notification Android shows when the app is backgrounded or
/// closed is untouched: it still goes out on [_urgentChannel] with its sound
/// and vibration intact, because nothing in Dart runs in that case to ring
/// any other way.
const _urgentVisualChannel = 'onln_urgent_visual';
const _urgentVisualName = 'Orders and offers (app open)';

/// What a message is for. Set by the server in the data payload.
enum PushKind {
  driverOffer,
  storeNewOrder,
  storeNoDriver,
  other;

  static PushKind parse(String? raw) => switch (raw) {
    'driver_offer' => driverOffer,
    'store_new_order' => storeNewOrder,
    'store_no_driver' => storeNoDriver,
    _ => other,
  };

  bool get isUrgent => this != other;
}

/// Registers this device for push, draws what arrives, and rings for the two
/// kinds that need answering.
///
/// **The SSE feed is not a substitute.** It reaches a foregrounded app and
/// nothing else, which leaves out every case that matters: the tablet asleep on
/// the counter, and the driver whose phone is in a pocket. That is the whole
/// point of this class.
///
/// The three arrival paths are genuinely different callbacks, and it is easy to
/// wire one and believe all three work:
///
///   * [FirebaseMessaging.onMessage] — app open and on screen. FCM draws
///     **nothing** here and hands the message over instead. Without the local
///     notification below, an offer landing while somebody is looking at the
///     app is completely silent.
///   * [FirebaseMessaging.onMessageOpenedApp] — alive in the background, the
///     notification tapped.
///   * [FirebaseMessaging.getInitialMessage] — the app was **not running** and
///     the tap launched it. Arrives once, as a return value rather than a
///     stream, which is why it cannot be folded into the one above.
///
/// Everything here fails soft. A declined permission, a Firebase that never
/// started, a server that rejects the registration: each costs notifications
/// and nothing else. A till must never refuse to sell because it cannot be
/// reached.
class PushController {
  PushController(this._ref);

  final Ref _ref;
  final _local = FlutterLocalNotificationsPlugin();

  StreamSubscription<String>? _refreshes;
  StreamSubscription<RemoteMessage>? _foreground;
  StreamSubscription<RemoteMessage>? _opened;

  String? _token;
  bool _started = false;

  /// The token this device is registered with, for signing out cleanly.
  String? get token => _token;

  /// Whether this device can be reached when the app is closed.
  ///
  /// Surfaced on the account screen, because "why did we not hear about that
  /// order" is a question somebody asks after the fact and cannot otherwise
  /// answer. False means a declined permission, no Play services, or a device
  /// that has never reached the server since installing.
  bool get isRegistered => _token != null;

  /// Asks permission, registers, and starts listening.
  ///
  /// Safe to call more than once — a second call is ignored, because the sign-in
  /// flow and a hot restart both reach it.
  Future<void> start() async {
    if (_started) return;
    _started = true;

    try {
      final messaging = FirebaseMessaging.instance;

      // iOS and Android 13+ both require this. A refusal is a normal answer,
      // not an error: the app works, quietly.
      await messaging.requestPermission(alert: true, badge: true, sound: true);

      await _createChannels();

      final token = await messaging.getToken();
      if (token != null) await _register(token);

      // Tokens rotate — a restore to a new device, a reinstall, an FCM
      // decision. Without this the registration silently goes stale and the
      // shop stops being told about orders with nothing on screen to say so.
      _refreshes = messaging.onTokenRefresh.listen(_register);

      _foreground = FirebaseMessaging.onMessage.listen(_onForeground);
      _opened = FirebaseMessaging.onMessageOpenedApp.listen(_onTap);

      final launched = await messaging.getInitialMessage();
      if (launched != null) _onTap(launched);
    } catch (_) {
      // No Firebase, no Google Play services, a simulator. Nothing else in the
      // app depends on this having worked.
    }
  }

  Future<void> _createChannels() async {
    await _local.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
    );

    final android = _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return;

    await android.createNotificationChannel(
      AndroidNotificationChannel(
        _urgentChannel,
        _urgentName,
        description: _urgentDescription,
        importance: Importance.max,
        playSound: true,
        // The same chime OrderAlert rings with in-app — matching bundled as
        // an Android raw resource (android/app/src/main/res/raw), since a
        // channel's sound has to be a resource the OS itself can play; it
        // cannot reach into Flutter's own asset bundle the way AudioPlayer
        // does.
        sound: const RawResourceAndroidNotificationSound('urgent_offer'),
        // The alarm stream, not the notification one — audibly louder on
        // most phones, and typically not silenced by a ringer switch that
        // does mute notifications. An offer a driver never heard is a fare
        // that went to someone else.
        audioAttributesUsage: AudioAttributesUsage.alarm,
        enableVibration: true,
        // Two short-long pulses rather than the single default buzz — felt
        // through a pocket the way a call is, not mistaken for a passing
        // app update.
        vibrationPattern: Int64List.fromList([
          0,
          300,
          150,
          300,
          150,
          500,
        ]),
      ),
    );
    await android.createNotificationChannel(
      const AndroidNotificationChannel(
        _quietChannel,
        _quietName,
        description: _quietDescription,
        importance: Importance.defaultImportance,
      ),
    );
    await android.createNotificationChannel(
      const AndroidNotificationChannel(
        _urgentVisualChannel,
        _urgentVisualName,
        description:
            'The banner for an order or offer while the app is already '
            'open. Silent — OrderAlert rings for this at the same moment.',
        importance: Importance.max,
        playSound: false,
        enableVibration: false,
      ),
    );
  }

  Future<void> _register(String token) async {
    _token = token;
    try {
      await _ref
          .read(backendProvider)
          .registerDeviceToken(token, Platform.isIOS ? 'ios' : 'android');
    } catch (_) {
      // Not signed in yet, or offline. The next launch registers again.
    }
  }

  /// Unsubscribes this device.
  ///
  /// Called on sign-out. Without it a shared till keeps ringing for the shop
  /// the last person was staffing.
  Future<void> stop() async {
    final token = _token;
    _token = null;
    _started = false;

    await _refreshes?.cancel();
    await _foreground?.cancel();
    await _opened?.cancel();
    _refreshes = null;
    _foreground = null;
    _opened = null;

    if (token == null) return;
    try {
      await _ref.read(backendProvider).deleteDeviceToken(token);
    } catch (_) {
      // Signed out anyway; the server prunes dead tokens when a send fails.
    }
  }

  /// A message while the app is on screen.
  ///
  /// FCM draws nothing in this case, so this does — and for the urgent kinds it
  /// also rings, using the same alert the order queue uses, so a driver hears
  /// the same sound whether the app is open or not.
  Future<void> _onForeground(RemoteMessage message) async {
    final kind = PushKind.parse(message.data['kind'] as String?);
    final notification = message.notification;

    if (notification != null) {
      await _local.show(
        // FCM's own hash, so the same message replacing itself does not stack
        // three copies of one order in the drawer.
        message.hashCode,
        notification.title,
        notification.body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            // Urgent uses the silent visual twin, not _urgentChannel itself —
            // see _urgentVisualChannel. The loud one is for the FCM-drawn
            // notification Android shows with no Dart running at all; here
            // Dart IS running, and OrderAlert.ring() below is what rings.
            kind.isUrgent ? _urgentVisualChannel : _quietChannel,
            kind.isUrgent ? _urgentVisualName : _quietName,
            channelDescription: kind.isUrgent
                ? _urgentDescription
                : _quietDescription,
            importance: kind.isUrgent
                ? Importance.max
                : Importance.defaultImportance,
            priority: kind.isUrgent ? Priority.high : Priority.defaultPriority,
            // Treats it the way Android treats an incoming call for display
            // purposes — the closest category this platform has to "needs a
            // person, right now" — for the one path FCM cannot draw itself.
            category: kind.isUrgent ? AndroidNotificationCategory.call : null,
          ),
          iOS: const DarwinNotificationDetails(),
        ),
      );
    }

    // The queue already rings for a new order it saw over SSE, and ringing
    // twice for one order is worse than not ringing at all — so only an
    // OFFER rings here. Nothing else in this app watches for those.
    if (kind == PushKind.driverOffer) {
      // **The list, not just the sound.** These used to be separate: this
      // rang immediately while the offers list waited for its own 30-second
      // poll, so the phone announced an offer that was not on screen yet -
      // up to half a minute of a sixty-second expiry spent on a driver
      // looking at a list that had not caught up.
      //
      // A nudge rather than a direct call: see offerNudgeProvider for why
      // touching the controller from here would start a poll loop on a till.
      _ref.read(offerNudgeProvider.notifier).state++;

      // untilStopped: JobsController is what silences this, the moment
      // nothing is left in its offer queue to answer — see its
      // _syncRinging. A fixed count here would go quiet on an offer that is
      // still perfectly answerable.
      await _ref.read(orderAlertProvider).ring(untilStopped: true);
    }
  }

  /// A notification tapped.
  ///
  /// Deliberately does not navigate. The shell decides what is on screen from
  /// the signed-in roles, and a push arriving for a shop the till is not
  /// currently bound to must not yank a cashier mid-sale onto another store's
  /// order. Waking the app is the useful part; the queue and the offers list
  /// are one tap away and already show what arrived.
  void _onTap(RemoteMessage message) {
    _ref.read(orderAlertProvider).stop();
  }
}

final pushControllerProvider = Provider<PushController>((ref) {
  final controller = PushController(ref);
  ref.onDispose(controller.stop);
  return controller;
});
