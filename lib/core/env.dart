/// Build-time defaults. Anything a merchant can change at runtime lives in
/// [AppConfig] instead, which the configuration screen writes.
abstract final class Env {
  /// The backend a fresh install points at before anybody configures it.
  ///
  /// Upskale Manager is not a TipTap app, but it ships pointed at TipTap: a till that
  /// opens on a blank URL field is a till nobody can use without a runbook.
  /// The configuration screen exists precisely so the next merchant does not
  /// need a new build.
  static const _defaultBaseUrl =
      'https://tiptap-backend-production-48ea.up.railway.app';

  /// Overrides the default for this build. The runtime configuration still
  /// wins over it — this is for a branch deploy or a local server.
  ///
  ///   flutter run --dart-define=ONLN_BASE_URL=http://localhost:8080
  ///
  /// Against a local backend on a physical device, tunnel it over the cable
  /// rather than guessing at a LAN IP:
  ///   adb reverse tcp:8080 tcp:8080
  ///
  /// Plain HTTP works in debug only — `usesCleartextTraffic` is set in the
  /// debug manifest and deliberately not in the release one.
  static const _override = String.fromEnvironment(
    'ONLN_BASE_URL',
    defaultValue: '',
  );

  static String get defaultBaseUrl =>
      _override.isEmpty ? _defaultBaseUrl : _override;

  /// The control plane: accounts, organisations, and the instances built for
  /// them — see upskale-backend. **Never per-merchant, on purpose.** Every
  /// other address in this file is a tenant's own backend and differs shop to
  /// shop; this one is what a device asks "whose shop is this" before it can
  /// know a tenant address at all, so there is exactly one of it.
  static const _defaultControlPlaneUrl =
      'https://upskale-backend-production.up.railway.app';

  /// Overrides the default for this build, the same escape hatch as
  /// [defaultBaseUrl]:
  ///
  ///   flutter run --dart-define=UPSKALE_CONTROL_PLANE_URL=http://localhost:8080
  static const _controlPlaneOverride = String.fromEnvironment(
    'UPSKALE_CONTROL_PLANE_URL',
    defaultValue: '',
  );

  static String get controlPlaneUrl => _controlPlaneOverride.isEmpty
      ? _defaultControlPlaneUrl
      : _controlPlaneOverride;

  /// The web console (upskaleapp's console): the owner's stats, and every edit
  /// this app leaves out on purpose (menu, stores, staff, drivers, charges).
  /// Opened inside the app by the Console destination, signed in with this
  /// device's sign-in for its shop - see ConsoleScreen.
  static const _defaultConsoleUrl = 'https://upskaleconsole.vercel.app';

  ///   flutter run --dart-define=UPSKALE_CONSOLE_URL=http://localhost:5174
  static const _consoleOverride = String.fromEnvironment(
    'UPSKALE_CONSOLE_URL',
    defaultValue: '',
  );

  static String get consoleUrl =>
      _consoleOverride.isEmpty ? _defaultConsoleUrl : _consoleOverride;

  /// Serve the bundled fixtures instead of the network.
  ///
  ///   flutter run --dart-define=ONLN_DEMO=true
  ///
  /// Every screen runs with no server, which is the only practical way to work
  /// on the dispatch and driver surfaces before the endpoints they need exist.
  static const demoMode = bool.fromEnvironment(
    'ONLN_DEMO',
    defaultValue: false,
  );
}
