bool _bool(Object? v, [bool fallback = false]) => v is bool ? v : fallback;
String _str(Object? v, [String fallback = '']) => v is String ? v : fallback;
String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

/// Who makes the card machine.
///
/// Recorded because every one of these is driven differently, and the till
/// cannot begin to talk to a terminal without knowing which it is.
enum TerminalProvider {
  yoco,
  sumup,
  adumo,
  ecentric,
  standalone,
  other;

  static TerminalProvider parse(String? raw) => switch (raw) {
    'yoco' => yoco,
    'sumup' => sumup,
    'adumo' => adumo,
    'ecentric' => ecentric,
    'standalone' => standalone,
    _ => other,
  };

  String get wire => name;

  String get label => switch (this) {
    yoco => 'Yoco',
    sumup => 'SumUp',
    adumo => 'Adumo',
    ecentric => 'Ecentric',
    standalone => 'Bank terminal',
    other => 'Something else',
  };

  /// What the shop needs to be told before they pick it.
  String get detail => switch (this) {
    yoco => 'Cloud API or the Yoco SDK. The till can send the amount.',
    sumup => 'Cloud API or the SumUp SDK. The till can send the amount.',
    adumo => 'Bank gateway with a POS link. The till can send the amount.',
    ecentric => 'Bank gateway with a POS link. The till can send the amount.',
    standalone =>
      'A counter terminal from the bank. It takes the amount from its own '
          'keypad and cannot be driven — the cashier keys it in.',
    other => 'Not one of the above. The cashier keys the amount in.',
  };

  /// Whether an amount can be pushed to it at all.
  ///
  /// The reason `standalone` exists as a value rather than being left blank:
  /// knowing a machine **cannot** be driven lets the till stop offering a
  /// button that would never work, which is better than not knowing.
  bool get canBeDriven => switch (this) {
    yoco || sumup || adumo || ecentric => true,
    standalone || other => false,
  };
}

/// How the app reaches the machine.
enum TerminalConnection {
  cloud,
  bluetooth,
  manual;

  static TerminalConnection parse(String? raw) => switch (raw) {
    'cloud' => cloud,
    'bluetooth' => bluetooth,
    _ => manual,
  };

  String get wire => name;

  String get label => switch (this) {
    cloud => 'Over the internet',
    bluetooth => 'Paired to this device',
    manual => 'Keyed in by hand',
  };

  String get detail => switch (this) {
    cloud =>
      'The till sends the amount to the provider and the machine wakes '
          'on its own.',
    bluetooth => 'The machine is paired to the tablet running the till.',
    manual => 'The cashier reads the total and types it into the machine.',
  };
}

/// One card machine a store has.
class PaymentTerminal {
  const PaymentTerminal({
    required this.id,
    required this.storeId,
    required this.provider,
    required this.label,
    required this.connection,
    this.merchantId,
    this.terminalId,
    required this.hasSecret,
    required this.isActive,
  });

  final String id;
  final String storeId;
  final TerminalProvider provider;

  /// What the shop calls it. "Front counter", "Drive-through".
  final String label;

  final TerminalConnection connection;

  /// Not secret: a merchant id is on every receipt, a serial on the machine.
  final String? merchantId;
  final String? terminalId;

  /// **Whether a credential is stored, never what it is.** The server does not
  /// return the key — a cloud key can move money, and an app that held one
  /// would be an app that leaks it with the device.
  final bool hasSecret;

  final bool isActive;

  /// Whether the till could actually send an amount to this one right now.
  bool get isDrivable =>
      isActive &&
      provider.canBeDriven &&
      connection != TerminalConnection.manual;

  /// What is stopping it, when it is not drivable. Null when it is.
  String? get blockedBecause {
    if (!isActive) return 'Switched off.';
    if (!provider.canBeDriven) return provider.detail;
    if (connection == TerminalConnection.manual) {
      return 'Set to be keyed in by hand.';
    }
    if (connection == TerminalConnection.cloud && !hasSecret) {
      return 'No API key saved yet, so the till cannot reach it.';
    }
    return null;
  }

  factory PaymentTerminal.fromJson(Map<String, dynamic> j) => PaymentTerminal(
    id: _str(j['id']),
    storeId: _str(j['store_id']),
    provider: TerminalProvider.parse(_strOrNull(j['provider'])),
    label: _str(j['label']),
    connection: TerminalConnection.parse(_strOrNull(j['connection'])),
    merchantId: _strOrNull(j['merchant_id']),
    terminalId: _strOrNull(j['terminal_id']),
    hasSecret: _bool(j['has_secret']),
    isActive: _bool(j['is_active'], true),
  );
}
