import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/demo/demo_backend.dart';
import 'package:upskale_manager/core/offline_code_cache.dart';
import 'package:upskale_manager/core/security/hardening.dart';
import 'package:upskale_manager/core/sync/sync_queue.dart';
import 'package:upskale_manager/features/auth/password_session.dart';
import 'package:upskale_manager/features/cashback/cash_service.dart';
import 'package:upskale_manager/models/shift.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The hardened storage (MANAGER_APP_REPORT.md M-S01/M-S02), exercised with an
/// in-memory secret store. Off in normal builds; these pin what switching it
/// on does, including taking over what a till already had.
class _RecordingBackend extends DemoBackend {
  final opened = <String>[];

  @override
  Future<OpenedShift> openShift(
    String storeId, {
    required String accessCode,
    required int openingFloatCents,
    String? clientOpenId,
  }) {
    opened.add(accessCode);
    return super.openShift(storeId, accessCode: accessCode, openingFloatCents: openingFloatCents, clientOpenId: clientOpenId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  const storeId = '38a7262c-1111-4a1a-9f01-000000000001';
  const shopA = 'https://shop-a.example.com';
  const shopB = 'https://shop-b.example.com';
  final session = StaffSession(
    token: 'staff-token',
    expiresAt: DateTime.now().add(const Duration(days: 1)),
    userId: 'u1',
    name: 'Thandi',
  );

  test('a server is its scheme, host and port', () {
    expect(originOf('https://Shop.Example.com/'), 'https://shop.example.com');
    expect(originOf('https://shop.example.com:8443/api'), 'https://shop.example.com:8443');
    expect(originOf('http://shop.example.com'), isNot(originOf('https://shop.example.com')));
  });

  group('offline access codes', () {
    test('kept only as a hash, in secure storage, and still found by the code', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final secrets = MemorySecretStore();
      final cache = OfflineCodeCache.of(prefs, secrets, shopA);

      await cache.remember(storeId, '4821', session);

      expect(cache.find(storeId, '4821')?.token, 'staff-token');
      expect(cache.find(storeId, '0000'), isNull);
      final stored = secrets.values.entries.where((e) => e.key.startsWith('offline_codes:')).single.value;
      expect(stored.contains('4821'), isFalse, reason: 'the code is never stored as typed');
      expect(prefs.getString('onln.offline_codes'), isNull, reason: 'nothing in plain preferences');
    });

    test("another server's cache doesn't answer", () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final secrets = MemorySecretStore();
      await OfflineCodeCache.of(prefs, secrets, shopA).remember(storeId, '4821', session);
      expect(OfflineCodeCache.of(prefs, secrets, shopB).find(storeId, '4821'), isNull);
    });

    test('a plain cache from before is converted on first use, and removed', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await OfflineCodeCache(prefs).remember(storeId, '4821', session);
      expect(prefs.getString('onln.offline_codes'), contains('4821'));

      final secrets = MemorySecretStore();
      final hardened = OfflineCodeCache.of(prefs, secrets, shopA);
      expect(hardened.find(storeId, '4821')?.userId, 'u1');
      await Future<void>.delayed(Duration.zero);
      expect(prefs.getString('onln.offline_codes'), isNull);
    });

    test('a normal build keeps using the plain cache', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final cache = OfflineCodeCache.of(prefs, null, shopA);
      await cache.remember(storeId, '4821', session);
      expect(prefs.getString('onln.offline_codes'), contains('4821'));
    });
  });

  group('the signed-in session', () {
    final stored = jsonEncode({
      'token': 'manager-token',
      'expires_at': DateTime.now().add(const Duration(days: 3)).toIso8601String(),
      'user_id': 'm1',
    });

    test('moves from preferences into secure storage, for its server', () async {
      SharedPreferences.setMockInitialValues({'onln.session': stored});
      final prefs = await SharedPreferences.getInstance();
      final secrets = MemorySecretStore();

      final controller = PasswordSessionController(prefs, secrets: secrets, origin: originOf(shopA));
      expect(controller.state?.token, 'manager-token');
      await Future<void>.delayed(Duration.zero);
      expect(prefs.getString('onln.session'), isNull);
      expect(secrets.read('session:${originOf(shopA)}'), stored);

      // Pointed at another server: no session there.
      expect(PasswordSessionController(prefs, secrets: secrets, origin: originOf(shopB)).state, isNull);

      await controller.signOut();
      expect(secrets.read('session:${originOf(shopA)}'), isNull);
    });

    test('a normal build reads and writes preferences as before', () async {
      SharedPreferences.setMockInitialValues({'onln.session': stored});
      final prefs = await SharedPreferences.getInstance();
      final controller = PasswordSessionController(prefs);
      expect(controller.state?.token, 'manager-token');
      expect(prefs.getString('onln.session'), stored);
    });
  });

  group('the queue', () {
    QueuedMutation open(String id) => QueuedMutation(
      id: id,
      kind: MutationKind.shiftOpen,
      // The demo backend's one accepted code.
      body: const {'store_id': storeId, 'access_code': '4813', 'opening_float_cents': 50000},
      attempts: 0,
      status: MutationStatus.pending,
      createdAt: DateTime.now(),
    );

    test("a queued open's access code is kept out of the queue, and still sent", () async {
      final secrets = MemorySecretStore();
      final queue = await SyncQueue.open(path: inMemoryDatabasePath, secrets: secrets, origin: () => originOf(shopA));
      final backend = _RecordingBackend();
      await queue.enqueue(open('local-1'));

      final pending = await queue.pending();
      expect(pending.single.body.containsKey('access_code'), isFalse);
      expect(secrets.read('queue:local-1:access_code'), '4813');

      final result = await queue.drain(backend);
      expect(result.sent, 1);
      expect(backend.opened, ['4813'], reason: 'replay still has the code');
      expect(secrets.read('queue:local-1:access_code'), isNull, reason: 'gone once sent');
      await queue.close();
      backend.dispose();
    });

    test('work queued for another server is held, not sent', () async {
      final secrets = MemorySecretStore();
      var pointedAt = originOf(shopA);
      final queue = await SyncQueue.open(path: inMemoryDatabasePath, secrets: secrets, origin: () => pointedAt);
      final backend = _RecordingBackend();
      await queue.enqueue(open('local-1'));

      pointedAt = originOf(shopB); // the device was re-pointed
      final result = await queue.drain(backend);
      expect(result.sent, 0);
      expect(result.held, 1);
      expect(backend.opened, isEmpty, reason: "shop A's code never goes to shop B");
      expect(await queue.pendingCount(), 1, reason: 'kept for its own server');
      await queue.close();
      backend.dispose();
    });

    test('a normal build stores the entry as it always has', () async {
      final queue = await SyncQueue.open(path: inMemoryDatabasePath);
      await queue.enqueue(open('local-1'));
      expect((await queue.pending()).single.body['access_code'], '4813');
      await queue.close();
    });
  });

  test("the drawer takes over the plain total when it's filed per server", () async {
    SharedPreferences.setMockInitialValues({'onln.drawer': '{"cents":12345}'});
    final prefs = await SharedPreferences.getInstance();
    CashDrawerController(prefs, key: 'onln.drawer:${originOf(shopA)}');
    await Future<void>.delayed(Duration.zero);
    expect(prefs.getString('onln.drawer:${originOf(shopA)}'), '{"cents":12345}');
    expect(prefs.getString('onln.drawer'), isNull);
  });
}
