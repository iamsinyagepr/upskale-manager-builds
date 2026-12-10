// Overlays declared already-open, which is how every screen here uses them.
//
// `if (isOpen) AppModal(open: true, ...)` creates the widget in the middle of
// its parent's build, so initState runs inside the build phase - and
// OverlayPortalController.show() asserts if called there. It took the whole
// screen down with a red error box, which is what somebody saw when they
// opened the cart on the till.
//
// A widget test reproduces it exactly: pumpWidget and a setState-driven rebuild
// both run builds in the persistentCallbacks phase, which is the condition the
// assertion checks.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/widgets/app_overlays.dart';

void main() {
  testWidgets('a modal born open does not assert during build', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppModal(
            open: true,
            onDismiss: () {},
            child: const Text('sheet'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('sheet'), findsOneWidget);
  });

  testWidgets('a drawer born open does not assert during build', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppDrawer(
            open: true,
            onDismiss: () {},
            child: const Text('panel'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('panel'), findsOneWidget);
  });

  testWidgets('opening one from a tap still works', (tester) async {
    // The other half of the same rule: a rebuild triggered by setState also
    // builds inside the frame, so flipping `open` has to defer too.
    await tester.pumpWidget(const MaterialApp(home: _Host()));

    expect(find.text('sheet'), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('sheet'), findsOneWidget);
  });

  testWidgets('and tapping the scrim takes it away again', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _Host()));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('sheet'), findsOneWidget);

    // The scrim, not the button behind it. Once the sheet is up it covers the
    // screen, so the close button is unreachable - and a tap aimed at it lands
    // on the scrim and dismisses anyway, which would pass this test without
    // proving anything. Aiming at the corner says what is actually being
    // exercised: the way out that a person has.
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('sheet'), findsNothing);
  });
}

/// A screen that declares its modal the way the real ones do.
class _Host extends StatefulWidget {
  const _Host();

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          TextButton(
            onPressed: () => setState(() => _open = true),
            child: const Text('open'),
          ),
          TextButton(
            onPressed: () => setState(() => _open = false),
            child: const Text('close'),
          ),
          // Constructed only while open - the pattern that crashed.
          if (_open)
            AppModal(
              open: true,
              onDismiss: () => setState(() => _open = false),
              child: const Text('sheet'),
            ),
        ],
      ),
    );
  }
}
