import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../brand.dart';
import '../edition.dart';
import '../env.dart';

/// **The apps update themselves from Upskale, not from a store.**
///
/// Every app (Manager, Kitchen, Coordinator, Driver) asks the control plane
/// for its newest release (`GET /v1/apps/<app>/latest`, see upskale-backend's
/// app_releases.go), downloads the APK itself, checks it against the
/// published SHA-256, and hands it to Android's installer (AppInstaller.kt).
/// Nobody opens a file manager.
///
/// How quiet that is depends on the device, and Android decides:
///  - **A shop's own device set up as device owner** (README "Updates"):
///    no prompt at all. The till, kitchen and coordinator apps then install a
///    downloaded update by themselves once nobody has touched the screen for
///    [quietFor], and come back up on their own.
///  - **Android 12+, after the app installed its own last update**: no
///    prompt either, but the update still waits for somebody to tap Update.
///  - **Otherwise**: Android's "Update this app?" screen, one tap.
///
/// A driver's phone never updates by itself: restarting mid-delivery is worse
/// than an old version, so a driver always chooses when.
class AppUpdater extends StateNotifier<UpdateState>
    with WidgetsBindingObserver {
  AppUpdater({Dio? dio, MethodChannel? channel, AppEdition? edition})
    : _dio = dio ?? Dio(),
      _channel = channel ?? const MethodChannel('upskale/updates'),
      _edition = edition ?? AppEdition.current,
      super(const UpdateState());

  final Dio _dio;
  final MethodChannel _channel;
  final AppEdition _edition;

  /// How often a running app asks again.
  static const checkEvery = Duration(hours: 4);

  /// How long a shop device must sit untouched before it installs by itself.
  static const quietFor = Duration(minutes: 10);

  Timer? _checks;
  Timer? _quiet;
  bool _started = false;

  /// Only release builds of the Android app look for updates: a debug build
  /// would offer to replace itself with the published one. Turn it on in
  /// one with `--dart-define=UPSKALE_UPDATES=true`.
  ///
  /// Never in a Google Play build (`--dart-define=UPSKALE_STORE=play`): Play
  /// updates the app, and forbids it updating itself.
  static bool get supported =>
      !kIsWeb &&
      const String.fromEnvironment('UPSKALE_STORE') != 'play' &&
      Platform.isAndroid &&
      (kReleaseMode || const bool.fromEnvironment('UPSKALE_UPDATES'));

  /// Whether this app may install by itself when it is quiet.
  bool get _installsByItself =>
      _edition != AppEdition.driver && (state.device?.silent ?? false);

  void start() {
    if (_started || !supported) return;
    _started = true;
    _channel.setMethodCallHandler(_fromInstaller);
    WidgetsBinding.instance.addObserver(this);
    _checks = Timer.periodic(checkEvery, (_) => check());
    unawaited(check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(check());
  }

  /// Somebody touched the screen: a quiet install waits again.
  void touched() {
    if (_quiet == null) return;
    _armQuietInstall();
  }

  /// Asks for the newest release, and on a shop device fetches it straight
  /// away so it is ready to install.
  Future<void> check({bool asked = false}) async {
    if (!_started) return;
    if (state.phase == UpdatePhase.downloading ||
        state.phase == UpdatePhase.installing) {
      return;
    }
    if (asked) state = state.copyWith(phase: UpdatePhase.checking);
    try {
      final device = DeviceInstall.fromMap(
        Map<String, Object?>.from(
          (await _channel.invokeMapMethod<String, Object?>('info'))!,
        ),
      );
      final release = await _latest();
      if (release == null) {
        state = UpdateState(device: device, checkedAt: DateTime.now());
        return;
      }
      if (release.versionCode <= device.versionCode) {
        state = UpdateState(device: device, checkedAt: DateTime.now());
        await _clearDownloads(device, keep: null);
        return;
      }
      // Already fetched (and still there): nothing to do but wait.
      if (state.release?.versionCode == release.versionCode &&
          state.phase == UpdatePhase.ready &&
          state.file != null &&
          File(state.file!).existsSync()) {
        state = state.copyWith(device: device, checkedAt: DateTime.now());
        if (_installsByItself && _quiet == null) _armQuietInstall();
        return;
      }
      state = UpdateState(
        phase: UpdatePhase.available,
        device: device,
        release: release,
        checkedAt: DateTime.now(),
        dismissed:
            state.release?.versionCode == release.versionCode &&
            state.dismissed,
      );
      if (_edition != AppEdition.driver) await download();
    } catch (error) {
      debugPrint('Update check failed: $error');
      state = state.copyWith(
        phase: state.release == null ? UpdatePhase.idle : state.phase,
        error: asked ? 'Couldn\'t check for updates. Try again later.' : null,
      );
    }
  }

  /// Fetches the release's APK and checks it is the one published.
  Future<void> download() async {
    final release = state.release;
    final device = state.device;
    if (release == null || device == null) return;
    if (state.phase == UpdatePhase.downloading) return;
    state = state.copyWith(phase: UpdatePhase.downloading, progress: 0);
    final path =
        '${device.updatesDir}/${_edition.name}-${release.versionCode}.apk';
    try {
      final file = File(path);
      if (!file.existsSync() || !await _matches(file, release.sha256)) {
        await _dio.download(
          release.url,
          path,
          onReceiveProgress: (received, total) {
            final size = total > 0 ? total : release.size;
            if (size > 0) {
              state = state.copyWith(progress: received / size);
            }
          },
        );
        if (!await _matches(file, release.sha256)) {
          await file.delete();
          throw Exception('The download was damaged.');
        }
      }
      await _clearDownloads(device, keep: path);
      state = state.copyWith(phase: UpdatePhase.ready, file: path, progress: 1);
      if (_installsByItself) _armQuietInstall();
    } catch (error) {
      debugPrint('Update download failed: $error');
      state = state.copyWith(
        phase: UpdatePhase.failed,
        error: 'The update couldn\'t be downloaded. It will try again later.',
      );
    }
  }

  /// Installs the downloaded update: the app closes and the new one opens.
  Future<void> install() async {
    if (state.phase == UpdatePhase.available ||
        (state.phase == UpdatePhase.failed && state.file == null)) {
      await download();
    }
    final file = state.file;
    if (file == null || state.phase != UpdatePhase.ready) return;
    _quiet?.cancel();
    _quiet = null;
    state = state.copyWith(phase: UpdatePhase.installing);
    try {
      await _channel.invokeMethod<void>('install', {'path': file});
    } on PlatformException catch (error) {
      state = state.copyWith(
        phase: UpdatePhase.failed,
        error: error.message ?? 'The update couldn\'t be installed.',
      );
    }
  }

  /// Stops being device owner, so the app can be uninstalled the ordinary
  /// way (a device owner can't be). Updates then ask again.
  Future<void> leaveDeviceOwner() async {
    await _channel.invokeMethod<bool>('leaveDeviceOwner');
    _quiet?.cancel();
    _quiet = null;
    await check();
  }

  /// Hidden until the next release (or until somebody asks again).
  void dismiss() => state = state.copyWith(dismissed: true);

  Future<dynamic> _fromInstaller(MethodCall call) async {
    if (call.method != 'status') return;
    final args = Map<String, Object?>.from(call.arguments as Map);
    switch (args['status']) {
      case 'confirm':
        // Android's own install screen is up: it says the rest.
        break;
      case 'installed':
        // This process is about to be replaced.
        break;
      case 'cancelled':
        state = state.copyWith(phase: UpdatePhase.ready);
      default:
        state = state.copyWith(
          phase: UpdatePhase.failed,
          error:
              (args['message'] as String?) ??
              'The update couldn\'t be installed.',
        );
    }
  }

  void _armQuietInstall() {
    _quiet?.cancel();
    _quiet = Timer(quietFor, () {
      _quiet = null;
      if (state.phase == UpdatePhase.ready) unawaited(install());
    });
  }

  static Future<bool> _matches(File file, String sha256Hex) async {
    if (!file.existsSync()) return false;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == sha256Hex.toLowerCase();
  }

  /// Old downloads go: an APK is tens of megabytes on a small tablet.
  static Future<void> _clearDownloads(
    DeviceInstall device, {
    required String? keep,
  }) async {
    try {
      final dir = Directory(device.updatesDir);
      if (!dir.existsSync()) return;
      await for (final entry in dir.list()) {
        if (entry is File && entry.path != keep) await entry.delete();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _checks?.cancel();
    _quiet?.cancel();
    if (_started) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The newest release, or null when nothing is published.
  ///
  /// Upskale's builds ask the control plane. A business's custom build asks
  /// its own GitHub repository (Brand.updatesGithub), whose workflow attaches
  /// `<app>.apk` and `<app>.json` (version_code, version_name, sha256, size,
  /// notes) to each release. Either way the APK is checked against the
  /// SHA-256 before it is installed.
  Future<AppRelease?> _latest() async {
    const repo = Brand.updatesGithub;
    final options = Options(
      receiveTimeout: const Duration(seconds: 15),
      validateStatus: (_) => true,
    );
    if (repo.isEmpty) {
      final res = await _dio.get<dynamic>(
        '${Env.controlPlaneUrl}/v1/apps/${_edition.name}/latest',
        options: options,
      );
      if (res.statusCode == 204) return null;
      if (res.statusCode != 200 || res.data is! Map) {
        throw Exception('The update check answered ${res.statusCode}.');
      }
      return AppRelease.fromJson(Map<String, Object?>.from(res.data as Map));
    }
    final res = await _dio.get<dynamic>(
      'https://api.github.com/repos/$repo/releases/latest',
      options: options.copyWith(
        headers: {'Accept': 'application/vnd.github+json'},
      ),
    );
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200 || res.data is! Map) {
      throw Exception('The update check answered ${res.statusCode}.');
    }
    final assets = ((res.data as Map)['assets'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    String? urlOf(String name) => assets
        .where((a) => a['name'] == name)
        .map((a) => a['browser_download_url'] as String?)
        .firstOrNull;
    final apk = urlOf('${_edition.name}.apk');
    final meta = urlOf('${_edition.name}.json');
    // A release without this app in it: nothing new for this app.
    if (apk == null || meta == null) return null;
    final info = await _dio.get<dynamic>(
      meta,
      options: options.copyWith(responseType: ResponseType.json),
    );
    final data = info.data is String
        ? jsonDecode(info.data as String)
        : info.data;
    if (info.statusCode != 200 || data is! Map) {
      throw Exception('The release notes answered ${info.statusCode}.');
    }
    return AppRelease.fromJson({
      ...Map<String, Object?>.from(data),
      'url': apk,
    });
  }
}

final appUpdaterProvider = StateNotifierProvider<AppUpdater, UpdateState>(
  (ref) => AppUpdater(),
);

enum UpdatePhase {
  idle,
  checking,
  available,
  downloading,
  ready,
  installing,
  failed,
}

@immutable
class UpdateState {
  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.device,
    this.release,
    this.progress = 0,
    this.file,
    this.error,
    this.checkedAt,
    this.dismissed = false,
  });

  final UpdatePhase phase;
  final DeviceInstall? device;

  /// The newer release, when there is one.
  final AppRelease? release;

  /// 0 to 1 while downloading.
  final double progress;

  /// The downloaded, checked APK.
  final String? file;
  final String? error;
  final DateTime? checkedAt;

  /// Put off by whoever is using the app ("Later").
  final bool dismissed;

  bool get hasUpdate => release != null;

  UpdateState copyWith({
    UpdatePhase? phase,
    DeviceInstall? device,
    double? progress,
    String? file,
    String? error,
    DateTime? checkedAt,
    bool? dismissed,
  }) => UpdateState(
    phase: phase ?? this.phase,
    device: device ?? this.device,
    release: release,
    progress: progress ?? this.progress,
    file: file ?? this.file,
    // An error belongs to the moment it happened.
    error: error,
    checkedAt: checkedAt ?? this.checkedAt,
    dismissed: dismissed ?? this.dismissed,
  );
}

/// A published build, as `GET /v1/apps/<app>/latest` gives it.
@immutable
class AppRelease {
  const AppRelease({
    required this.versionCode,
    required this.versionName,
    required this.url,
    required this.sha256,
    this.size = 0,
    this.notes = '',
  });

  factory AppRelease.fromJson(Map<String, Object?> json) => AppRelease(
    versionCode: (json['version_code'] as num).toInt(),
    versionName: json['version_name'] as String? ?? '',
    url: json['url'] as String,
    sha256: json['sha256'] as String,
    size: (json['size'] as num?)?.toInt() ?? 0,
    notes: json['notes'] as String? ?? '',
  );

  final int versionCode;
  final String versionName;
  final String url;
  final String sha256;
  final int size;
  final String notes;
}

/// What this install is, and how quietly Android will update it
/// (AppInstaller.info).
@immutable
class DeviceInstall {
  const DeviceInstall({
    required this.versionCode,
    required this.versionName,
    required this.silent,
    required this.deviceOwner,
    required this.updatesDir,
  });

  factory DeviceInstall.fromMap(Map<String, Object?> map) => DeviceInstall(
    versionCode: (map['versionCode'] as num).toInt(),
    versionName: map['versionName'] as String? ?? '',
    silent: map['silent'] == true,
    deviceOwner: map['deviceOwner'] == true,
    updatesDir: map['updatesDir'] as String,
  );

  final int versionCode;
  final String versionName;

  /// An install goes through without the system asking.
  final bool silent;
  final bool deviceOwner;
  final String updatesDir;
}
