import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/config/app_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('validate', () {
    test('accepts an ordinary https host', () {
      expect(AppConfig.validate('https://api.example.com'), isNull);
    });

    test('accepts plain http, for a local server', () {
      expect(AppConfig.validate('http://localhost:8080'), isNull);
    });

    test('rejects an empty field', () {
      expect(AppConfig.validate('  '), isNotNull);
    });

    test('rejects a bare host with no scheme', () {
      // The commonest mistake, and one that produces a confusing failure much
      // later if it is allowed through.
      expect(AppConfig.validate('api.example.com'), contains('https://'));
    });

    test('rejects a scheme the HTTP client cannot use', () {
      expect(AppConfig.validate('ftp://files.example.com'), isNotNull);
    });

    test('does not pretend to know whether the host is reachable', () {
      // Validation is shallow on purpose: the screen finds out by calling
      // /health, not by guessing from the string.
      expect(AppConfig.validate('https://definitely-not-real.invalid'), isNull);
    });
  });

  group('normalise', () {
    test('strips a trailing slash', () {
      expect(
        AppConfig.normalise('https://api.example.com/'),
        'https://api.example.com',
      );
    });

    test('strips several', () {
      // '//api/v1/stores' does not resolve, and one stray paste is all it
      // takes.
      expect(
        AppConfig.normalise('https://api.example.com///'),
        'https://api.example.com',
      );
    });

    test('trims surrounding whitespace', () {
      expect(
        AppConfig.normalise('  https://api.example.com  '),
        'https://api.example.com',
      );
    });
  });

  group('persistence', () {
    test('round-trips through preferences', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      const config = AppConfig(
        baseUrl: 'https://api.example.com',
        merchantName: 'Greenstone',
        storeId: 'store-1',
      );
      await config.write(prefs);

      final read = AppConfig.read(prefs);
      expect(read.baseUrl, 'https://api.example.com');
      expect(read.merchantName, 'Greenstone');
      expect(read.storeId, 'store-1');
      expect(read.hasStore, isTrue);
    });

    test('a corrupted preference falls back rather than failing a launch',
        () async {
      SharedPreferences.setMockInitialValues({'onln.config': 'not json'});
      final prefs = await SharedPreferences.getInstance();

      // A till that will not open because of a bad string is worse than one
      // that asks to be configured again.
      expect(AppConfig.read(prefs).baseUrl, AppConfig.initial.baseUrl);
    });

    test('clearStore actually clears, rather than being ignored as null',
        () async {
      const config = AppConfig(
        baseUrl: 'https://api.example.com',
        storeId: 'store-1',
      );
      expect(config.copyWith(clearStore: true).storeId, isNull);
      // And the ordinary path still leaves it alone.
      expect(config.copyWith(merchantName: 'x').storeId, 'store-1');
    });
  });
}
