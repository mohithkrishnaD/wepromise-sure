import 'dart:async';

import 'package:flutter/widgets.dart';

import 'log_service.dart';

class TelemetryConfig {
  final String dsn;
  final String environment;
  final String release;
  final double tracesSampleRate;
  final double profilesSampleRate;

  const TelemetryConfig({
    this.dsn = '',
    this.environment = 'mobile',
    this.release = '',
    this.tracesSampleRate = 0,
    this.profilesSampleRate = 0,
  });

  factory TelemetryConfig.fromEnvironment() => const TelemetryConfig();

  bool get isConfigured => false;

  static double sampleRate(
    String value, {
    required double defaultValue,
  }) {
    final parsed = double.tryParse(value.trim());
    if (parsed == null || parsed.isNaN || parsed.isInfinite) {
      return defaultValue;
    }

    if (parsed < 0) return 0;
    if (parsed > 1) return 1;
    return parsed;
  }
}

/// Telemetry is completely disabled in this air-gapped local build.
/// All methods are safe local no-ops that never transmit data off-device.
class TelemetryService {
  static final TelemetryService instance = TelemetryService();

  // ignore: unused_field
  final TelemetryConfig _config;

  TelemetryService({TelemetryConfig? config})
      : _config = config ?? TelemetryConfig.fromEnvironment();

  bool get isConfigured => false;
  bool get isActive => false;

  List<NavigatorObserver> get navigatorObservers => const [];

  Future<void> initialize({
    required FutureOr<void> Function() appRunner,
  }) async {
    await appRunner();
  }

  Future<void> setUserId(String? userId) async {}

  Future<void> clearUser() async {}

  void addBreadcrumb(
    String category,
    String message, {
    Map<String, dynamic>? data,
    Object? level,
  }) {}

  Future<T> traceAsync<T>(
    String operation,
    String description,
    Future<T> Function() callback, {
    Map<String, dynamic>? data,
    bool Function(T result)? isSuccess,
  }) async {
    return await callback();
  }

  Object? startSpan(
    String operation,
    String description, {
    Map<String, dynamic>? data,
  }) =>
      null;

  Future<void> finishSpan(
    Object? span, {
    required bool success,
    Object? throwable,
  }) async {}

  Future<void> captureHandledException(
    Object exception,
    StackTrace? stackTrace, {
    required String operation,
  }) async {}

  static Map<String, dynamic> sanitizeData(Map<String, dynamic>? data) {
    if (data == null || data.isEmpty) return const {};

    final sanitized = <String, dynamic>{};
    for (final entry in data.entries) {
      final key = LogService.sanitize(entry.key);
      if (_isSensitiveKey(key)) continue;

      final value = sanitizeValue(entry.value);
      if (value != null) {
        sanitized[key] = value;
      }
    }
    return sanitized;
  }

  static Object? sanitizeValue(Object? value) {
    if (value == null || value is bool || value is num) return value;

    if (value is String) {
      final sanitized = LogService.sanitize(value);
      return sanitized.length > 120 ? sanitized.substring(0, 120) : sanitized;
    }

    if (value is Map) {
      final sanitized = <String, dynamic>{};
      for (final entry in value.entries.take(20)) {
        final key = LogService.sanitize(entry.key.toString());
        if (_isSensitiveKey(key)) continue;

        final sanitizedValue = sanitizeValue(entry.value);
        if (sanitizedValue != null) {
          sanitized[key] = sanitizedValue;
        }
      }
      return sanitized;
    }

    if (value is Iterable) {
      return value
          .take(20)
          .map(sanitizeValue)
          .where((item) => item != null)
          .toList();
    }

    return LogService.sanitize(value.runtimeType.toString());
  }

  static String? sanitizeUserId(String? userId) {
    final trimmed = userId?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (_looksSensitiveUserId(trimmed)) return null;

    return trimmed.length > 80 ? trimmed.substring(0, 80) : trimmed;
  }

  static RouteSettings? scrubRouteSettings(RouteSettings? settings) {
    if (settings == null) return null;

    return RouteSettings(
      name: settings.name == null ? null : scrubRouteName(settings.name!),
    );
  }

  static String scrubRouteName(String value) {
    final sanitized = _sanitizeFreeformText(value);
    final parsed = Uri.tryParse(sanitized);
    final rawPath = parsed?.hasAbsolutePath == true ? parsed!.path : sanitized;
    final path = rawPath.split('?').first;

    final scrubbed = path.split('/').map((segment) {
      if (segment.isEmpty) return segment;
      if (_looksLikeRouteIdentifier(segment)) return ':id';

      return segment;
    }).join('/');

    return scrubbed.length > 240 ? scrubbed.substring(0, 240) : scrubbed;
  }

  static bool _isSensitiveKey(String key) {
    final normalized = _normalizeDataKey(key);
    const sensitiveKeys = {
      'authorization',
      'token',
      'access_token',
      'refresh_token',
      'auth_token',
      'password',
      'secret',
      'api_key',
      'apikey',
      'x_api_key',
      'header',
      'headers',
      'auth_header',
      'custom_proxy_header',
      'custom_proxy_headers',
      'url',
      'uri',
      'host',
      'backend_url',
      'base_url',
      'email',
      'amount',
      'account_id',
      'server_id',
      'transaction_id',
      'merchant_id',
      'category_id',
      'tag_id',
      'tag_ids',
      'user_id',
      'local_id',
      'account_name',
      'merchant_name',
      'category_name',
      'display_name',
      'transaction_name',
      'first_name',
      'last_name',
      'payload',
      'body',
      'chat',
      'message',
      'note',
      'sqlite',
      'database',
      'path',
    };

    return sensitiveKeys.contains(normalized);
  }

  static bool _looksSensitiveUserId(String userId) {
    return RegExp(
      r'(@|https?://|bearer\s+|authorization|token|secret|password|api[-_]?key)',
      caseSensitive: false,
    ).hasMatch(userId);
  }

  static String _sanitizeFreeformText(String value) {
    final sanitized = LogService.sanitize(value);
    if (_looksLikeDatabaseDetail(sanitized)) {
      return 'Local database operation failed';
    }

    return sanitized.length > 240 ? sanitized.substring(0, 240) : sanitized;
  }

  static bool _looksLikeDatabaseDetail(String value) {
    return RegExp(
      r'\b(sqflite|sqlite|databaseexception|sql\s|select\s|insert\s|update\s|delete\s|pragma\s|from\s+\w+|where\s+\w+|no such table)\b',
      caseSensitive: false,
    ).hasMatch(value);
  }

  static String _normalizeDataKey(String key) {
    return key
        .replaceAllMapped(
          RegExp(r'([a-z0-9])([A-Z])'),
          (match) => '${match.group(1)}_${match.group(2)}',
        )
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  static bool _looksLikeRouteIdentifier(String segment) {
    return RegExp(r'^\d+$').hasMatch(segment) ||
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
          caseSensitive: false,
        ).hasMatch(segment) ||
        RegExp(r'^[a-z]+_[a-z0-9_-]{8,}$', caseSensitive: false)
            .hasMatch(segment) ||
        RegExp(r'^[0-9a-f]{16,}$', caseSensitive: false).hasMatch(segment);
  }
}
