import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/edition.dart';
import 'package:upskale_manager/core/config/app_config.dart';
import 'package:upskale_manager/core/providers.dart';
import 'package:upskale_manager/features/auth/sign_in_screen.dart';
import 'package:upskale_manager/features/config/device_setup_screen.dart';
import 'package:upskale_manager/features/control_plane/device_pairing_screen.dart';
import 'package:upskale_manager/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Seeds prefs as if a device had already redeemed a pairing code — past the
/// gate ahead of everything these tests were written to pin, which is
/// device-role and tenant-sign-in behaviour, not pairing itself. See the
/// dedicated tests at the bottom for that.
Map<String, Object> _pastServerPicker() => {
  'onln.config': jsonEncode(
    const AppConfig(
      baseUrl: 'https://example.test',
      serverChosen: true,
    ).toJson(),
  ),
};

void main() {
  testWidgets('a fresh install asks what the device is', (tester) async {
    SharedPreferences.setMockInitialValues(_pastServerPicker());
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const UpskaleManagerApp(),
      ),
    );
    await tester.pump();

    // **Before anybody is asked who they are.** A counter till is a fixture
    // used by whoever is on shift, and asking it for an email is what made
    // every expired session an admin's errand. The device answers first, and
    // that answer decides which credential it ever asks for.
    expect(find.byType(DeviceSetupScreen), findsOneWidget);
    expect(find.text('What is this device?'), findsOneWidget);
  });

  testWidgets('a manager device goes on to sign in', (tester) async {
    // The other half of the old test: a device that is somebody's rather than
    // a room's still needs a credential, and must not land on a blank
    // dashboard.
    SharedPreferences.setMockInitialValues(_pastServerPicker());
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const UpskaleManagerApp(),
      ),
    );
    await tester.pump();

    // The roles are a list and the test surface is short, so the last card is
    // not built until it is scrolled to.
    await tester.scrollUntilVisible(find.text('Manager or owner'), 120);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manager or owner'));
    await tester.pumpAndSettle();

    expect(find.byType(SignInScreen), findsOneWidget);
    expect(find.text('UPSKALE MANAGER'), findsOneWidget);
  });

  testWidgets('a counter device asks which shop, never for a password', (
    tester,
  ) async {
    // The point of the whole restructure. A till must reach a keypad and never
    // a sign-in screen, because the person who will use it does not have an
    // account to sign in with.
    SharedPreferences.setMockInitialValues(_pastServerPicker());
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const UpskaleManagerApp(),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Counter till'));
    await tester.pumpAndSettle();

    expect(find.text('Which shop is this till in?'), findsOneWidget);
    expect(find.byType(SignInScreen), findsNothing);
  });

  testWidgets('Upskale Kitchen asks which kitchen, never for a password', (
    tester,
  ) async {
    // Same reasoning as the counter: a kitchen screen belongs to a room and is
    // used by whoever is on shift, so giving cooks passwords was the same
    // mistake as giving cashiers them. And the Kitchen app is nothing but a
    // kitchen screen, so it never asks what the device is: straight to which
    // kitchen.
    SharedPreferences.setMockInitialValues(_pastServerPicker());
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appConfigProvider.overrideWith(
            (ref) => AppConfigController(prefs, edition: AppEdition.kitchen),
          ),
        ],
        child: const UpskaleManagerApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Its own wording: a kitchen screen is not a till, and a picker that calls
    // it one is the sort of detail that makes somebody wonder whether they
    // chose the right thing.
    expect(find.text('Which kitchen is this?'), findsOneWidget);
    expect(find.byType(SignInScreen), findsNothing);
  });

  testWidgets('a mis-set-up device can get back from the sign-in screen', (
    tester,
  ) async {
    // Somebody who has reached a password box on a device that should have
    // been a till has answered the setup question wrongly, and the answer to
    // that is not an email address. Without a way back the only fix was
    // clearing the app's data.
    SharedPreferences.setMockInitialValues(_pastServerPicker());
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const UpskaleManagerApp(),
      ),
    );
    await tester.pump();

    await tester.scrollUntilVisible(find.text('Manager or owner'), 120);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manager or owner'));
    await tester.pumpAndSettle();
    expect(find.byType(SignInScreen), findsOneWidget);

    await tester.tap(find.text('This is a till or a kitchen screen'));
    await tester.pumpAndSettle();

    expect(find.byType(DeviceSetupScreen), findsOneWidget);
    expect(find.byType(SignInScreen), findsNothing);
  });

  testWidgets('says which server it will sign in to', (tester) async {
    SharedPreferences.setMockInitialValues(_pastServerPicker());
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const UpskaleManagerApp(),
      ),
    );
    await tester.pump();

    // Past the device question first: the sign-in screen this is about is now
    // one step further in.
    // The roles are a list and the test surface is short, so the last card is
    // not built until it is scrolled to.
    await tester.scrollUntilVisible(find.text('Manager or owner'), 120);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manager or owner'));
    await tester.pumpAndSettle();

    // **This replaced a test for a state that no longer exists.** Sign-in used
    // to be dead without Firebase, and the copy had to explain why; now there
    // is one door and it is always open, so the thing worth pinning is that
    // the screen names the server it is about to send the password to. A till
    // pointed at the wrong deployment fails with "that email and password do
    // not match", which is the same sentence as a typo.
    expect(
      find.text('Use the email your access was granted to.'),
      findsOneWidget,
    );
    expect(
      find.text(Uri.parse(AppConfig.read(prefs).baseUrl).host),
      findsOneWidget,
    );
  });

  testWidgets('a fresh install asks for a pairing code before anything else', (
    tester,
  ) async {
    // **The new first screen.** Typing a Railway address by hand, and later
    // signing in with the owner's own Upskale Labs account, both used to be
    // how a fresh install found its server; now it asks for a code the
    // owner mints from upskaleapp, and everything downstream of that — the
    // device question included — waits behind it.
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const UpskaleManagerApp(),
      ),
    );
    await tester.pump();

    expect(find.byType(DevicePairingScreen), findsOneWidget);
    expect(find.byType(DeviceSetupScreen), findsNothing);
  });

  testWidgets('switching to demo data leaves the pairing screen behind', (
    tester,
  ) async {
    // A regression test for the bug ConfigScreen used to carry, adapted to
    // where the demo switch now lives: changing appConfigProvider rebuilds
    // AppGate, and the screen that was showing must actually be replaced
    // rather than left sitting behind whatever comes next.
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: const UpskaleManagerApp(),
      ),
    );
    await tester.pump();
    expect(find.byType(DevicePairingScreen), findsOneWidget);

    await tester.tap(find.text('Try it on demo data instead'));
    await tester.pumpAndSettle();

    expect(find.byType(DevicePairingScreen), findsNothing);
  });
}
