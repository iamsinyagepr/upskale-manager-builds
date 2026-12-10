/// **Whose apps these are.** Upskale's own builds and a business's custom
/// builds are the same code; a custom build is this file's values changed.
///
/// Every value is a compile-time constant from a `--dart-define`, written by
/// `tool/brand/apply.mjs` into `build/brand/defines.json` from a brand kit
/// (`brand/brand.schema.json`) and passed with `--dart-define-from-file` (see
/// `scripts/build_brand.sh`). Nothing is generated into Dart source, so a
/// brand kit is only ever data. With no defines, every value is Upskale's.
///
/// The Android side (package names, launcher labels, icons) is set by
/// Gradle and the icon files `apply` writes; this is what Dart shows.
abstract final class Brand {
  /// True in a business's custom build.
  static const custom = bool.fromEnvironment('BRAND_CUSTOM');

  /// The brand's name, where the app names who made it.
  static const name = String.fromEnvironment(
    'BRAND_NAME',
    defaultValue: 'Upskale',
  );

  /// Each app's name: the same as its launcher label.
  static const managerApp = String.fromEnvironment(
    'BRAND_APP_MANAGER',
    defaultValue: 'Upskale Manager',
  );
  static const kitchenApp = String.fromEnvironment(
    'BRAND_APP_KITCHEN',
    defaultValue: 'Upskale Kitchen',
  );
  static const coordinatorApp = String.fromEnvironment(
    'BRAND_APP_COORDINATOR',
    defaultValue: 'Upskale Coordinator',
  );
  static const driverApp = String.fromEnvironment(
    'BRAND_APP_DRIVER',
    defaultValue: 'Upskale Driver',
  );

  /// The accent: AppColors.primary. 0xAARRGGBB, Electric Teal by default.
  static const primary = int.fromEnvironment(
    'BRAND_PRIMARY',
    defaultValue: 0xFF00D2A6,
  );

  /// Where a custom build that is not on Play finds its updates: the
  /// GitHub repository (owner/name) whose releases it publishes to. Empty
  /// means Upskale's control plane, or no self-update on Play.
  static const updatesGithub = String.fromEnvironment('BRAND_UPDATES_GITHUB');
}
