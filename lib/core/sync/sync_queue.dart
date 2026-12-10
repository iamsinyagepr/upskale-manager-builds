import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../backend/api_exception.dart';
import '../backend/backend.dart';
import '../../models/order.dart';
import '../../models/pos_order.dart';
import '../security/hardening.dart';

/// What a queued mutation is.
enum MutationKind {
  /// A till sale. Idempotent on `client_order_id`.
  posOrder,

  /// A settlement. Idempotent on `client_payment_id`.
  payment,

  /// Taking over a till with an access code. Idempotent on `client_open_id`.
  /// Queued rather than called live when the access code check itself
  /// cannot reach the server — see ShiftController.open.
  shiftOpen,

  /// Cashing out. Idempotent on `client_close_id`. Queued whenever the
  /// shift it closes is itself still queued, or the till is offline — see
  /// ShiftController.close.
  shiftClose;

  static MutationKind parse(String raw) => switch (raw) {
    'payment' => payment,
    'shift_open' => shiftOpen,
    'shift_close' => shiftClose,
    _ => posOrder,
  };

  String get wire => switch (this) {
    posOrder => 'pos_order',
    payment => 'payment',
    shiftOpen => 'shift_open',
    shiftClose => 'shift_close',
  };
}

/// Where a queued mutation stands.
enum MutationStatus {
  /// Waiting, or waiting to be tried again.
  pending,

  /// Refused in a way that retrying cannot fix — a 409 or a 422.
  ///
  /// **The queue stops here.** These need a person, not another attempt.
  blocked,

  /// Accepted by the server.
  done;

  static MutationStatus parse(String raw) => switch (raw) {
    'blocked' => blocked,
    'done' => done,
    _ => pending,
  };
}

class QueuedMutation {
  const QueuedMutation({
    required this.id,
    required this.kind,
    required this.body,
    required this.attempts,
    required this.status,
    required this.createdAt,
    this.error,
    this.orderId,
    this.paymentIntent,
    this.shiftId,
  });

  /// The client-generated id the server dedupes on. **The same id is sent on
  /// every attempt** — minting a fresh one on a retry defeats the whole
  /// mechanism and creates the duplicate it exists to prevent.
  final String id;

  final MutationKind kind;
  final Map<String, dynamic> body;
  final int attempts;
  final MutationStatus status;
  final DateTime createdAt;
  final String? error;

  /// The order this entry created, once it has.
  final String? orderId;

  /// A settlement to record as soon as the order lands.
  ///
  /// It rides ALONGSIDE the sale rather than as a second queue entry, because
  /// a payment names the order it settles and an offline sale has no order id
  /// yet. Two entries would mean either inventing an id the server has not
  /// issued, or a queue that must reach back and rewrite a later entry when an
  /// earlier one succeeds — both worse than carrying it here.
  ///
  /// It is also why this is a column rather than a key inside [body]: the
  /// server rejects unknown JSON fields with a 422, so anything that is not
  /// part of the request cannot travel inside it.
  final Map<String, dynamic>? paymentIntent;

  /// The real shift id, once a [MutationKind.shiftOpen] entry has landed.
  /// Null until then — see [SyncQueue._resolveShiftId], which is what a
  /// queued close reads this back through to find the shift it closes.
  final String? shiftId;

  Map<String, dynamic> toRow() => {
    'id': id,
    'kind': kind.wire,
    'body': jsonEncode(body),
    'attempts': attempts,
    'status': status.name,
    'error': error,
    'order_id': orderId,
    'payment': paymentIntent == null ? null : jsonEncode(paymentIntent),
    'shift_id': shiftId,
    'created_at': createdAt.toIso8601String(),
  };

  static QueuedMutation fromRow(Map<String, Object?> row) {
    final payment = row['payment'] as String?;
    return QueuedMutation(
      id: row['id'] as String,
      kind: MutationKind.parse(row['kind'] as String),
      body: jsonDecode(row['body'] as String) as Map<String, dynamic>,
      attempts: (row['attempts'] as int?) ?? 0,
      status: MutationStatus.parse(row['status'] as String? ?? 'pending'),
      error: row['error'] as String?,
      orderId: row['order_id'] as String?,
      paymentIntent: payment == null
          ? null
          : jsonDecode(payment) as Map<String, dynamic>,
      shiftId: row['shift_id'] as String?,
      createdAt:
          DateTime.tryParse(row['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

/// A durable, ordered queue of everything the till has done that the server has
/// not yet acknowledged.
///
/// The rules here are the ones that make an offline till safe rather than
/// merely optimistic:
///
/// **Every entry carries a client id, and the server dedupes on it.** Without
/// that, retrying a timed-out request creates duplicate orders, because a till
/// cannot tell "never arrived" from "arrived, reply lost".
///
/// **Replay in order, and stop on the first hard failure.** A 409 or a 422 will
/// not succeed on the tenth attempt any more than the first. Retrying only
/// 5xx, timeouts and offline is what keeps the queue from spinning; stopping
/// rather than skipping is what keeps a payment from landing before the order
/// it pays for.
///
/// **A real database, not a serialised list.** These are sales. They have to
/// survive a crash, a flat battery, and somebody force-quitting the app.
class SyncQueue {
  SyncQueue(this._db, {this._secrets, this._origin});

  final Database _db;

  /// Hardened builds only ([hardenedStorage]; null otherwise, and the queue
  /// behaves exactly as before). The credentials a queued shift open or close
  /// needs (an access code, a bearer token) are kept here rather than in the
  /// entry's JSON, and each entry is tied to the server it was queued for.
  final SecretStore? _secrets;

  /// The server the device is pointed at now (hardened builds).
  final String Function()? _origin;

  static const _table = 'mutations';

  /// Which server each entry was queued for (hardened builds). Its own table,
  /// made if missing, rather than a column: the database's version stays as
  /// it was, so an older build can still open the queue if a till is rolled
  /// back.
  static const _origins = 'mutation_origins';

  /// Body fields that are credentials, moved out of the stored JSON.
  static const _secretFields = ['access_code', 'auth_token'];

  static String _secretKey(String id, String field) => 'queue:$id:$field';

  static Future<SyncQueue> open({String? path, SecretStore? secrets, String Function()? origin}) async {
    final dir = await getDatabasesPath();
    final db = await openDatabase(
      path ?? p.join(dir, 'onln_sync.db'),
      version: 2,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE $_table (
            id         TEXT PRIMARY KEY,
            kind       TEXT NOT NULL,
            body       TEXT NOT NULL,
            attempts   INTEGER NOT NULL DEFAULT 0,
            status     TEXT NOT NULL DEFAULT 'pending',
            error      TEXT,
            order_id   TEXT,
            payment    TEXT,
            shift_id   TEXT,
            created_at TEXT NOT NULL
          )
        ''');
        // Replay order is creation order, and the queue is read by it on every
        // drain.
        await db.execute(
          'CREATE INDEX mutations_pending_idx ON $_table (status, created_at)',
        );
      },
      // v1 installs predate shiftOpen/shiftClose and have no shift_id column.
      onUpgrade: (db, oldVersion, _) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE $_table ADD COLUMN shift_id TEXT');
        }
      },
    );
    if (secrets != null) {
      await db.execute('CREATE TABLE IF NOT EXISTS $_origins (id TEXT PRIMARY KEY, origin TEXT NOT NULL)');
    }
    return SyncQueue(db, secrets: secrets, origin: origin);
  }

  Future<void> enqueue(QueuedMutation mutation) async {
    final secrets = _secrets;
    var row = mutation.toRow();
    if (secrets != null) {
      // Credentials out of the JSON and into secure storage, by entry.
      final body = Map<String, dynamic>.of(mutation.body);
      for (final field in _secretFields) {
        final value = body.remove(field);
        if (value is String) await secrets.write(_secretKey(mutation.id, field), value);
      }
      row = {...row, 'body': jsonEncode(body)};
      final origin = _origin?.call();
      if (origin != null) {
        await _db.insert(_origins, {'id': mutation.id, 'origin': origin}, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
    await _db.insert(
      _table,
      row,
      // A re-enqueue of the same client id is the same sale. Replacing rather
      // than inserting keeps the queue idempotent on its own side too.
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Everything still waiting, oldest first.
  Future<List<QueuedMutation>> pending() async {
    final rows = await _db.query(
      _table,
      where: 'status = ?',
      whereArgs: [MutationStatus.pending.name],
      orderBy: 'created_at',
    );
    return rows.map(QueuedMutation.fromRow).toList();
  }

  /// Entries that need a person to look at them.
  Future<List<QueuedMutation>> blocked() async {
    final rows = await _db.query(
      _table,
      where: 'status = ?',
      whereArgs: [MutationStatus.blocked.name],
      orderBy: 'created_at',
    );
    return rows.map(QueuedMutation.fromRow).toList();
  }

  Future<int> pendingCount() async {
    final result = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM $_table WHERE status = ?',
      [MutationStatus.pending.name],
    );
    return (result.first['n'] as int?) ?? 0;
  }

  Future<void> _mark(
    String id, {
    required MutationStatus status,
    int? attempts,
    String? error,
  }) async {
    await _db.update(
      _table,
      {'status': status.name, 'attempts': ?attempts, 'error': error},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Clears a blocked entry once somebody has dealt with it.
  Future<void> discard(String id) async {
    await _db.delete(_table, where: 'id = ?', whereArgs: [id]);
  }

  /// Sends everything waiting, in order.
  ///
  /// Returns what happened, so the till can say "3 sales sent" or point at the
  /// one that is stuck.
  Future<DrainResult> drain(Backend backend) async {
    final entries = await pending();
    final created = <String, Order>{};
    var sent = 0;
    var held = 0;
    final queuedFor = await _queuedOrigins();
    final here = _origin?.call();

    for (final entry in entries) {
      // Hardened: work queued for another server isn't sent to this one (the
      // device was re-pointed). It stays here, for that server, untouched.
      final origin = queuedFor[entry.id];
      if (origin != null && here != null && origin != here) {
        held++;
        continue;
      }
      try {
        final order = await _send(backend, entry);
        await _mark(entry.id, status: MutationStatus.done);
        await _forgetSecrets(entry.id);
        sent++;

        if (order != null) {
          created[entry.id] = order;
          await _attachOrderId(entry.id, order.id);
        }
      } on ApiException catch (e) {
        if (e.isTransient) {
          // Still no network, or the server is unwell. Leave it pending and
          // stop: everything behind it is newer, and sending a later sale
          // before an earlier one puts the day's takings out of order.
          await _mark(
            entry.id,
            status: MutationStatus.pending,
            attempts: entry.attempts + 1,
            error: e.displayMessage,
          );
          return DrainResult(
            sent: sent,
            created: created,
            stoppedOn: entry,
            reason: e,
          );
        }

        // A hard refusal. Retrying will not help, and continuing past it would
        // send a payment for an order that was rejected.
        await _mark(
          entry.id,
          status: MutationStatus.blocked,
          attempts: entry.attempts + 1,
          error: e.displayMessage,
        );
        return DrainResult(
          sent: sent,
          created: created,
          stoppedOn: entry,
          reason: e,
        );
      }
    }

    return DrainResult(sent: sent, created: created, held: held);
  }

  /// Each entry's server (hardened builds; empty otherwise).
  Future<Map<String, String>> _queuedOrigins() async {
    if (_secrets == null) return const {};
    final rows = await _db.query(_origins);
    return {for (final row in rows) row['id'] as String: row['origin'] as String};
  }

  /// A credential field of a queued entry: from its JSON (plain builds, and
  /// entries queued before hardening), else from secure storage.
  String? _credential(QueuedMutation entry, String field) =>
      entry.body[field] as String? ?? _secrets?.read(_secretKey(entry.id, field));

  /// Once an entry has gone, its credentials go too (hardened builds).
  Future<void> _forgetSecrets(String id) async {
    final secrets = _secrets;
    if (secrets == null) return;
    for (final field in _secretFields) {
      await secrets.delete(_secretKey(id, field));
    }
    await _db.delete(_origins, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> _attachOrderId(String mutationId, String orderId) async {
    await _db.update(
      _table,
      {'order_id': orderId},
      where: 'id = ?',
      whereArgs: [mutationId],
    );
  }

  Future<void> _attachShiftId(String mutationId, String shiftId) async {
    await _db.update(
      _table,
      {'shift_id': shiftId},
      where: 'id = ?',
      whereArgs: [mutationId],
    );
  }

  /// Prefixes a [MutationKind.shiftClose] body's `shift_id` when the shift it
  /// closes was itself still a queued [MutationKind.shiftOpen] at the moment
  /// the close was queued — see ShiftController.close. An already-real shift
  /// id (the ordinary case: the till opened live and only the CLOSE needs to
  /// queue because the network happens to be down right now) carries no
  /// prefix and is used as-is.
  static const _pendingOpenPrefix = 'pending:';

  /// What a queued close's body should put in `shift_id` when the shift it
  /// closes is itself only a queued, not-yet-synced [MutationKind.shiftOpen]
  /// with id [localOpenId] — see ShiftController.close.
  static String pendingShiftRef(String localOpenId) =>
      '$_pendingOpenPrefix$localOpenId';

  /// The real shift id a queued close's body names — either directly, or by
  /// way of the [MutationKind.shiftOpen] entry it's still waiting on.
  ///
  /// Resolving the pending case only ever succeeds for a close reached AFTER
  /// its open — [drain] processes oldest first and stops on the first
  /// failure, so by the time a pending-prefixed close is reached, the open
  /// before it is either `done` with a shift id attached, or this close is
  /// not reachable at all. A failure here is a bug in that ordering, not a
  /// state to recover from.
  Future<String> _resolveShiftId(String shiftIdOrPendingOpen) async {
    if (!shiftIdOrPendingOpen.startsWith(_pendingOpenPrefix)) {
      return shiftIdOrPendingOpen;
    }
    final localOpenId = shiftIdOrPendingOpen.substring(
      _pendingOpenPrefix.length,
    );

    final rows = await _db.query(
      _table,
      columns: ['shift_id'],
      where: 'id = ?',
      whereArgs: [localOpenId],
    );
    final id = rows.isEmpty ? null : rows.first['shift_id'] as String?;
    if (id == null) {
      throw StateError(
        'shift open $localOpenId has not synced yet — a queued close for it '
        'was reached out of order',
      );
    }
    return id;
  }

  Future<Order?> _send(Backend backend, QueuedMutation entry) async {
    switch (entry.kind) {
      case MutationKind.posOrder:
        final order = await backend.createPosOrder(_orderFrom(entry));

        // The settlement follows immediately, now that there is an order to
        // name. Both are idempotent, so a failure between them costs a retry
        // and nothing else: the replayed order comes back as the one already
        // created, and the payment lands on the second pass.
        final payment = entry.paymentIntent;
        if (payment != null) {
          await backend.recordPayment(
            order.id,
            PaymentRequest(
              clientPaymentId: payment['client_payment_id'] as String,
              paymentStatus: payment['payment_status'] as String,
              paymentMethod: payment['payment_method'] as String,
            ),
          );
        }
        return order;

      case MutationKind.payment:
        final orderId = entry.body['order_id'] as String;
        await backend.recordPayment(
          orderId,
          PaymentRequest(
            clientPaymentId: entry.id,
            paymentStatus: entry.body['payment_status'] as String,
            paymentMethod: entry.body['payment_method'] as String,
          ),
        );
        return null;

      case MutationKind.shiftOpen:
        final opened = await backend.openShift(
          entry.body['store_id'] as String,
          accessCode: _credential(entry, 'access_code')!,
          openingFloatCents: entry.body['opening_float_cents'] as int,
          clientOpenId: entry.id,
        );
        await _attachShiftId(entry.id, opened.shift.id);
        return null;

      case MutationKind.shiftClose:
        final shiftId = await _resolveShiftId(
          entry.body['shift_id'] as String,
        );
        await backend.closeShift(
          shiftId,
          countedCashCents: entry.body['counted_cash_cents'] as int,
          notes: entry.body['notes'] as String?,
          clientCloseId: entry.id,
          // Captured when this was queued — see ShiftController.close.
          // Whoever's shift this closes may already be signed out (that is
          // usually the very reason the close was queued rather than sent),
          // so the ambient session cannot be trusted to still be theirs.
          authToken: _credential(entry, 'auth_token'),
        );
        return null;
    }
  }

  /// Rebuilds the request from what was stored.
  ///
  /// The body is kept as the wire JSON rather than as a serialised object, so
  /// a queued sale from an older build still replays after an update: the
  /// server's contract is far more stable than this app's model classes.
  PosOrderRequest _orderFrom(QueuedMutation entry) =>
      PosOrderRequest.raw(clientOrderId: entry.id, json: entry.body);

  Future<void> close() => _db.close();
}

/// What one pass of the queue achieved.
class DrainResult {
  const DrainResult({
    required this.sent,
    this.created = const {},
    this.stoppedOn,
    this.reason,
    this.held = 0,
  });

  final int sent;

  /// Entries skipped because they were queued for a different server
  /// (hardened builds): kept, not sent, not failed.
  final int held;

  /// The orders the server made, keyed by the client id that made them.
  ///
  /// The checkout looks its own sale up in here: **the server is authoritative
  /// on money**, so what came back is what the receipt must say, not what the
  /// till calculated.
  final Map<String, Order> created;

  /// The entry that halted the run, if one did.
  final QueuedMutation? stoppedOn;

  final ApiException? reason;

  bool get isComplete => stoppedOn == null;

  /// Whether the run stopped on something a person has to resolve, rather than
  /// on a network that will come back.
  bool get needsAttention => reason != null && !reason!.isTransient;
}
