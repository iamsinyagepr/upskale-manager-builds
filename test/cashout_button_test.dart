// The Close shift button enables on the keystroke that fills the field.
//
// It reads `_counted.text` to decide whether it is enabled, and nothing was
// listening to that controller - so typing a figure changed the text, rebuilt
// nothing, and left the button grey until some unrelated rebuild happened
// along. It read as a slow button and was really a stale one, which is what
// "why does the close shift button take too long to activate" was describing.
//
// The assertion is deliberately about the FIRST keystroke with no other
// interaction: anything that pumps the tree for its own reasons would hide the
// bug, which is how it survived.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/backend.dart';
import 'package:upskale_manager/core/backend/demo/demo_backend.dart';
import 'package:upskale_manager/core/providers.dart';
import 'package:upskale_manager/features/shift/cashout_sheet.dart';
import 'package:upskale_manager/widgets/app_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Close shift enables as soon as a figure is typed', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          backendProvider.overrideWithValue(DemoBackend() as Backend),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showCashout(
                    context,
                    ref,
                    storeId: 'demo-store',
                    currency: 'ZAR',
                  ),
                  child: const Text('cash up'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('cash up'));
    await tester.pumpAndSettle();

    AppButton close() => tester.widget<AppButton>(
      find.widgetWithText(AppButton, 'Close shift'),
    );

    // Nothing counted yet, so there is nothing to close against.
    expect(close().onPressed, isNull);

    await tester.enterText(find.byType(TextField).first, '500');
    // ONE pump - the frame the keystroke itself schedules. The bug was that
    // this frame changed nothing.
    await tester.pump();

    expect(
      close().onPressed,
      isNotNull,
      reason: 'the button must wake on the keystroke, not on a later rebuild',
    );
  });
}
