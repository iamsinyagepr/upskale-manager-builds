import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/control_plane/join_client.dart';
import 'core/control_plane/pairing_client.dart';
import 'core/providers.dart';
import 'core/responsive.dart';
import 'core/sync/sync_queue.dart';
import 'core/theme/app_theme.dart';
import 'features/pos/checkout_controller.dart';
import 'features/shell/app_gate.dart';
import 'firebase_options.dart';
import 'core/theme/theme_controller.dart';
import 'core/config/app_config.dart';
import 'core/edition.dart';
import 'core/security/hardening.dart';
import 'core/updates/app_updater.dart';
import 'core/updates/update_banner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // A till is a landscape device on a counter or a phone in a hand, and both
  // orientations are real. Nothing is locked.
  final prefs = await SharedPreferences.getInstance();

  // Opened before the first frame, and deliberately not lazily: it holds sales
  // that have not reached the server, and the first thing the app should do
  // with them is try again.
  // Hardened builds only (MANAGER_HARDENED_STORAGE, see hardening.dart): the
  // OS's secure storage for credentials, and queued work tied to its server.
  // A normal build opens nothing new and behaves as it always has.
  final secrets = hardenedStorage ? await SecureSecretStore.load() : null;
  final queue = await SyncQueue.open(
    secrets: secrets,
    origin: secrets == null
        ? null
        : () => originOf(AppConfig.read(prefs).baseUrl),
  );

  // **Firebase is here for push, and for nothing else.** Signing in is the
  // server's job — see auth_controller.dart — so a failed init costs
  // notifications and leaves every other surface working, which is why it is
  // caught rather than allowed to take the app down.
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    await _reportCrashes();
  } catch (error, stack) {
    debugPrint('Firebase unavailable, continuing without push: $error');
    debugPrintStack(stackTrace: stack);
  }

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        syncQueueProvider.overrideWithValue(queue),
        if (secrets != null) secretStoreProvider.overrideWithValue(secrets),
      ],
      child: const UpskaleManagerApp(),
    ),
  );
}

/// **A till that crashes in a shop is otherwise a thing nobody hears about.**
/// Every uncaught error, from a widget build or from async code, goes to
/// Firebase Crashlytics with its stack, so a crash on a counter in another
/// city shows up in the Firebase console with the device and the version.
///
/// Off in debug builds: a developer sees their own errors in the console, and
/// a test device's mistakes would bury the real ones. Only reached once
/// Firebase itself has started; without it the app runs as before, unreported.
Future<void> _reportCrashes() async {
  final crashlytics = FirebaseCrashlytics.instance;
  await crashlytics.setCrashlyticsCollectionEnabled(!kDebugMode);
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    crashlytics.recordFlutterFatalError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    crashlytics.recordError(error, stack, fatal: true);
    return true;
  };
}

class UpskaleManagerApp extends ConsumerStatefulWidget {
  const UpskaleManagerApp({super.key});

  @override
  ConsumerState<UpskaleManagerApp> createState() => _UpskaleManagerAppState();
}

class _UpskaleManagerAppState extends ConsumerState<UpskaleManagerApp> {
  final _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSub;

  @override
  void initState() {
    super.initState();
    // Newer versions come from Upskale, not a store: see app_updater.dart.
    ref.read(appUpdaterProvider.notifier).start();
    // Caught rather than allowed to take the app down: a device with no
    // `upskalemanager://` link waiting for it (which is almost every launch)
    // still has to boot normally.
    _linkSub = _appLinks.uriLinkStream.listen(
      (uri) {
        // Each app answers its own link: a till's pairing code, or the
        // business a driver is joining.
        if (AppEdition.current == AppEdition.driver) {
          final code = extractJoinCode(uri.toString());
          if (code != null) {
            ref.read(pendingJoinCodeProvider.notifier).state = code;
          }
          return;
        }
        final code = extractPairingCode(uri.toString());
        if (code != null) {
          ref.read(pendingPairingCodeProvider.notifier).state = code;
        }
      },
      onError: (Object error) {
        debugPrint('app_links stream error, ignoring: $error');
      },
    );
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      // Upskale Manager or Upskale Driver: one codebase, two apps.
      title: AppEdition.current.title,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      // Follows the platform until somebody says otherwise, then remembers.
      // A shop's device sits in one place under one set of lights - see
      // ThemeController.
      themeMode: ref.watch(themeControllerProvider),
      builder: (context, child) {
        // Text scaling up to 1.3 without clipping, capped beyond it. A till
        // has fixed-height rows and a bottom rail; past 1.3 the rail is the
        // first thing to break, and it is the way out of every screen.
        final scale = MediaQuery.textScalerOf(context)
            .clamp(minScaleFactor: 1, maxScaleFactor: 1.3);
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: scale),
          child: _SystemChrome(
            child: UpdateLayer(child: child ?? const SizedBox.shrink()),
          ),
        );
      },
      home: const AppGate(),
    );
  }
}

/// Hides the system bars the way the reference app does.
///
/// `SystemNavigationBar.navigationHide()` on every launch, and the status bar
/// hidden on a tablet only (`hidden={responsive(false, true)}`). The reasoning
/// holds up: a wall-mounted tablet in a kitchen should show the queue and
/// nothing else, while a phone in a pocket still needs its clock and battery.
///
/// `immersiveSticky` rather than `immersive`, so a stray swipe brings the bars
/// back briefly and then lets them go — a kitchen display that loses its
/// chrome permanently to one accidental gesture is worse than one that
/// flickers.
class _SystemChrome extends StatefulWidget {
  const _SystemChrome({required this.child});

  final Widget child;

  @override
  State<_SystemChrome> createState() => _SystemChromeState();
}

class _SystemChromeState extends State<_SystemChrome> {
  bool? _tablet;

  @override
  Widget build(BuildContext context) {
    final tablet = Responsive.of(context).isTablet;
    if (tablet != _tablet) {
      _tablet = tablet;
      SystemChrome.setEnabledSystemUIMode(
        tablet ? SystemUiMode.immersiveSticky : SystemUiMode.manual,
        overlays: tablet ? const [] : const [SystemUiOverlay.top],
      );
    }
    return widget.child;
  }
}
