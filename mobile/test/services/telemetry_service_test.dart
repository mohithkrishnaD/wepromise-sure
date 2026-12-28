import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sure_mobile/services/telemetry_service.dart';

void main() {
  group('TelemetryConfig', () {
    test('defaults invalid sample rates and stays disabled', () {
      expect(
        TelemetryConfig.sampleRate('not-a-number', defaultValue: 0.25),
        0.25,
      );
      expect(TelemetryConfig.sampleRate('2', defaultValue: 0.25), 1);
      expect(TelemetryConfig.sampleRate('-1', defaultValue: 0.25), 0);
      expect(TelemetryConfig.fromEnvironment().isConfigured, isFalse);
    });
  });

  group('TelemetryService (air-gapped no-op)', () {
    test('remains inactive even if DSN is supplied', () async {
      final service = TelemetryService(
        config: const TelemetryConfig(
          dsn: 'https://example@sentry.invalid/1',
          environment: 'test',
        ),
      );
      var appStarted = false;

      await service.initialize(appRunner: () {
        appStarted = true;
      });

      expect(appStarted, isTrue);
      expect(service.isConfigured, isFalse);
      expect(service.isActive, isFalse);
      expect(service.navigatorObservers, isEmpty);
    });

    test('sanitizes data and scrubs routes locally', () {
      final sanitized = TelemetryService.sanitizeData({
        'page': 2,
        'success': true,
        'transaction_id': 'txn_123',
        'accountId': 'acct_123',
        'amount': '123.45',
        'backend_url': 'https://sure.example.test',
        'message': 'raw response body',
        'status': 'completed',
      });

      expect(sanitized, containsPair('page', 2));
      expect(sanitized, containsPair('success', true));
      expect(sanitized, containsPair('status', 'completed'));
      expect(sanitized, isNot(contains('transaction_id')));
      expect(sanitized, isNot(contains('accountId')));
      expect(sanitized, isNot(contains('amount')));
      expect(sanitized, isNot(contains('backend_url')));
      expect(sanitized, isNot(contains('message')));

      final settings = TelemetryService.scrubRouteSettings(
        const RouteSettings(name: '/accounts/123/transactions'),
      )!;
      expect(settings.name, '/accounts/:id/transactions');
    });

    test('traceAsync runs callback directly and rethrows errors', () async {
      final service = TelemetryService();

      final result = await service.traceAsync<int>(
        'sync.check',
        'Check',
        () async => 42,
      );
      expect(result, 42);

      expect(
        service.traceAsync<void>(
          'sync.transactions_fetch',
          'Mobile transaction fetch',
          () => throw StateError('offline failure'),
        ),
        throwsA(isA<StateError>()),
      );
    });
  });
}
