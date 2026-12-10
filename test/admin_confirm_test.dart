// The authorization-code prompt (force a status, a one-off item edit).
//
// It must close cleanly. This was reported as: forcing an order's status
// crashed the app with "'_dependents.isEmpty': is not true". The prompt
// disposed its controllers the moment showDialog returned, which is when the
// route is popped, while the dialog is still animating out with its field on
// screen and the keyboard up. The field now belongs to the dialog's own State.
//
// And a wrong code must be answered inside the prompt, with the server's
// sentence, without closing it and without being taken for a dead session.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/api_exception.dart';
import 'package:upskale_manager/core/theme/app_theme.dart';
import 'package:upskale_manager/widgets/admin_confirm.dart';

ApiException wrongCode() => ApiException(
  403,
  'invalid_authorization_code',
  "That authorization code isn't right for this shop. Check it with whoever "
      'approves overrides here, then try again.',
  const {},
);

void main() {
  late List<String> tried;
  late Object? outcome;
  late bool closed;

  /// Opens the prompt; [run] answers each code typed.
  Future<void> open(
    WidgetTester tester,
    Future<String> Function(String code) run,
  ) async {
    tried = [];
    outcome = null;
    closed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  try {
                    outcome = await promptAuthorization<String>(
                      context,
                      title: 'Authorize status override',
                      detail: 'This moves the order straight to "Ready".',
                      run: (code) {
                        tried.add(code);
                        return run(code);
                      },
                    );
                  } catch (e) {
                    outcome = e;
                  }
                  closed = true;
                },
                child: const Text('Force'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Force'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String code) async {
    await tester.enterText(find.byType(TextField), code);
    await tester.tap(find.text('Authorize'));
    // Through the whole closing animation, which is where it used to crash.
    await tester.pumpAndSettle();
  }

  testWidgets('a right code runs the override and closes', (tester) async {
    await open(tester, (code) async => 'moved');
    await type(tester, '4826');

    expect(tried, ['4826']);
    expect(outcome, 'moved');
    expect(closed, isTrue);
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('submitting from the keyboard works the same', (tester) async {
    await open(tester, (code) async => 'moved');
    await tester.enterText(find.byType(TextField), '4826');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(outcome, 'moved');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('only digits are kept, at most eight', (tester) async {
    await open(tester, (code) async => 'moved');
    await type(tester, '12ab34-5678 90');

    expect(tried, ['12345678']);
  });

  testWidgets('a wrong code is explained in the prompt, which stays open', (tester) async {
    await open(tester, (code) async {
      if (code == '1111') throw wrongCode();
      return 'moved';
    });
    await type(tester, '1111');

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(closed, isFalse);
    expect(
      find.text(
        "That authorization code isn't right for this shop. Check it with "
        'whoever approves overrides here, then try again.',
      ),
      findsOneWidget,
    );
    // Cleared, ready for another try.
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '');

    await type(tester, '4826');
    expect(tried, ['1111', '4826']);
    expect(outcome, 'moved');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a lockout says how long to wait', (tester) async {
    await open(tester, (code) async {
      throw ApiException(
        429,
        'too_many_attempts',
        'too many wrong codes - try again in 60 seconds',
        const {},
      );
    });
    await type(tester, '1111');

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Too many wrong codes - try again in 60 seconds.'), findsOneWidget);
  });

  testWidgets('a refusal about the order closes it and reaches the caller', (tester) async {
    final conflict = ApiException(409, 'conflict', 'the order moved', const {});
    await open(tester, (code) async => throw conflict);
    await type(tester, '4826');

    expect(find.byType(AlertDialog), findsNothing);
    expect(outcome, same(conflict));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a code too short is not sent', (tester) async {
    await open(tester, (code) async => 'moved');
    await type(tester, '12');

    expect(tried, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Enter the 4 to 8 digit authorization code.'), findsOneWidget);
  });

  testWidgets('cancelling returns nothing and runs nothing', (tester) async {
    await open(tester, (code) async => 'moved');
    await tester.enterText(find.byType(TextField), '4826');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(tried, isEmpty);
    expect(outcome, isNull);
    expect(closed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an owner approves it themselves: a confirm, and no code sent', (tester) async {
    final sent = <String>[];
    Object? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await promptAuthorization<String>(
                  context,
                  selfApprove: true,
                  title: 'Authorize status override',
                  detail: 'This moves the order.',
                  run: (code) async {
                    sent.add(code);
                    return 'moved';
                  },
                );
              },
              child: const Text('Force'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Force'));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing, reason: 'no code field for an owner');
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();

    expect(sent, ['']);
    expect(result, 'moved');
  });

  test('a module switched off says so, not "cannot do that"', () {
    final e = ApiException(403, 'module_not_enabled', 'the "driver" module is not enabled', const {});
    expect(e.displayMessage, contains('switched on'));
  });

  test('a wrong code reads as the server wrote it, never as signed out', () {
    expect(wrongCode().displayMessage, startsWith("That authorization code isn't right"));
    expect(wrongCode().isUnauthenticated, isFalse);
  });
}
