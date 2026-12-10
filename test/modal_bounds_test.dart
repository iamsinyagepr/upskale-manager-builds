// A modal whose child lays itself out with Expanded needs bounded height.
//
// AppModal wraps its child in a SingleChildScrollView by default, which hands
// it UNBOUNDED height. A child built from Expanded, Flexible or Spacer has
// nothing to divide up, collapses to nothing, and the modal renders as a dark
// screen with an invisible sheet in it - which is exactly what the cashback and
// flash keypads did on the till.
//
// `scroll: false` is the way out: the child then takes the sheet's own
// constraints, which are bounded.
//
// There is no test here asserting that the DEFAULT throws for such a child.
// Flutter raises several errors for one unbounded Expanded, so the assertion
// has to drain them all and ends up testing the framework's reporting rather
// than anything in this app.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/widgets/app_overlays.dart';

void main() {
  testWidgets('a child built from Expanded renders when scroll is off', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppModal(
            open: true,
            scroll: false,
            onDismiss: () {},
            child: Column(
              children: const [
                Text('top'),
                Spacer(),
                Expanded(child: Center(child: Text('keypad'))),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('keypad'), findsOneWidget);

    // Rendered with real height, not collapsed to a line the scrim hides.
    expect(tester.getSize(find.text('keypad')).height, greaterThan(0));
  });

  testWidgets('an ordinary child still scrolls', (tester) async {
    // The default has to keep working: most sheets here are forms taller than
    // the screen, and they rely on it.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppModal(
            open: true,
            onDismiss: () {},
            child: Column(
              children: [
                for (var i = 0; i < 40; i++) Text('row $i'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('row 0'), findsOneWidget);
  });
}
