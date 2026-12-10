import 'package:flutter/services.dart' show appFlavor;

import 'brand.dart';

/// Which of the apps this build is.
///
/// **One codebase, four installs.** A till sits on a counter, a kitchen screen
/// on a wall, a coordinator works several shops' queues from a desk, and a
/// driver carries a phone in a pocket. They share the API client, sign-in,
/// theme and models, but each device does one job, and an app that offers the
/// other three is an app with wrong buttons on it. So the same code ships as
/// Android product flavors (see android/app/build.gradle.kts), each with its
/// own name and icon:
///
///   flutter run --flavor manager       # Upskale Manager: the till and the owner's screens
///   flutter run --flavor kitchen       # Upskale Kitchen: the ticket board
///   flutter run --flavor coordinator   # Upskale Coordinator: several shops' order queues
///   flutter run --flavor driver        # Upskale Driver: jobs, and nothing else
///
/// **A layout, never a permission.** Like AppMode, this only narrows which of
/// the surfaces an account already has are offered; `GET /me/roles` still
/// decides what anybody is allowed to do.
enum AppEdition {
  manager(Brand.managerApp, 'the till and the manager screens'),
  kitchen(Brand.kitchenApp, 'the kitchen board'),
  coordinator(Brand.coordinatorApp, "several shops' order queues"),
  driver(Brand.driverApp, 'deliveries');

  const AppEdition(this.title, this.purpose);

  /// The app's name: Upskale's, or the brand's in a custom build (Brand).
  final String title;

  /// What the app is for, finishing "… is for …".
  final String purpose;

  /// The edition this binary was built as. No flavor (tests, or a platform
  /// without flavors) is the manager app, which is what it always was.
  static AppEdition get current => fromFlavor(appFlavor);

  static AppEdition fromFlavor(String? flavor) {
    for (final edition in values) {
      if (edition.name == flavor) return edition;
    }
    return AppEdition.manager;
  }
}
