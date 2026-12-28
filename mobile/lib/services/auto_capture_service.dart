import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'indian_alert_parser.dart';

class CapturedAlertItem {
  final String id;
  final String packageName;
  final String? title;
  final String text;
  final DateTime capturedAt;
  final ParsedPaymentAlert parsed;
  final bool isManualPaste;
  final List<CapturedAlertItem> mergedDuplicates;

  const CapturedAlertItem({
    required this.id,
    required this.packageName,
    this.title,
    required this.text,
    required this.capturedAt,
    required this.parsed,
    this.isManualPaste = false,
    this.mergedDuplicates = const [],
  });

  DateTime get effectiveDate => parsed.detectedDate ?? capturedAt;
}

class AutoCaptureService {
  static const MethodChannel _channel = MethodChannel('sure_local/auto_capture');
  static const String _manualQueueKey = 'auto_capture_manual_queue_v1';
  static const String _importedKeysPref = 'auto_capture_imported_keys_v1';
  static const String _merchantRulesPref = 'auto_capture_merchant_rules_v1';
  static const String _autoApproveMerchantsPref =
      'auto_capture_auto_approve_merchants_v1';
  static const int _maxStoredKeys = 500;

  Future<bool> isAndroidNotificationAccessSupported() async {
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  }

  Future<bool> isNotificationAccessEnabled() async => false;

  Future<void> openNotificationAccessSettings() async {}

  Future<Map<String, String>> getMerchantRules() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_merchantRulesPref);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveMerchantRule(String merchant, String accountId) async {
    final key = normalizeMerchantKey(merchant);
    if (key.isEmpty || accountId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final rules = await getMerchantRules();
    rules[key] = accountId;
    await prefs.setString(_merchantRulesPref, jsonEncode(rules));
  }

  Future<void> removeMerchantRule(String merchant) async {
    final key = normalizeMerchantKey(merchant);
    final prefs = await SharedPreferences.getInstance();
    final rules = await getMerchantRules();
    if (rules.remove(key) != null) {
      await prefs.setString(_merchantRulesPref, jsonEncode(rules));
    }
  }

  static String normalizeMerchantKey(String merchant) {
    return merchant.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  Future<Set<String>> getAutoApproveMerchants() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_autoApproveMerchantsPref) ?? const <String>[])
        .map(normalizeMerchantKey)
        .where((k) => k.isNotEmpty)
        .toSet();
  }

  Future<void> setAutoApproveMerchant(String merchant, bool enabled) async {
    final key = normalizeMerchantKey(merchant);
    if (key.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final set = await getAutoApproveMerchants();
    if (enabled) {
      set.add(key);
    } else {
      set.remove(key);
    }
    await prefs.setStringList(_autoApproveMerchantsPref, set.toList()..sort());
  }

  Future<bool> shouldAutoApprove(CapturedAlertItem item) async {
    final key = normalizeMerchantKey(item.parsed.merchant);
    if (key.isEmpty) return false;
    final set = await getAutoApproveMerchants();
    return set.contains(key);
  }

  Future<List<CapturedAlertItem>> loadPendingAlerts() async {
    final prefs = await SharedPreferences.getInstance();
    final importedKeys =
        (prefs.getStringList(_importedKeysPref) ?? const <String>[]).toSet();

    final items = <CapturedAlertItem>[];
    final seenDedupeKeys = <String>{};

    // 1. Native Android Share Sheet queue (on-device SharedPreferences)
    if (await isAndroidNotificationAccessSupported()) {
      try {
        final rawList = await _channel.invokeListMethod<dynamic>(
          'getCapturedNotifications',
        );
        if (rawList != null) {
          for (final entry in rawList) {
            if (entry is! Map) continue;
            final id = entry['id']?.toString() ?? '';
            final packageName = entry['packageName']?.toString() ?? '';
            final title = entry['title']?.toString();
            final text = entry['text']?.toString() ?? '';
            final tsMs = int.tryParse(entry['timestampMs']?.toString() ?? '');
            final parsed = IndianAlertParser.parse(
              text,
              packageName: packageName,
              title: title,
            );
            if (parsed == null) continue;
            final dedupeKey = parsed.dedupeKey;
            if (importedKeys.contains(dedupeKey) ||
                !seenDedupeKeys.add(dedupeKey)) {
              continue;
            }
            items.add(
              CapturedAlertItem(
                id: id,
                packageName: packageName,
                title: title,
                text: text,
                capturedAt: tsMs == null
                    ? DateTime.now()
                    : DateTime.fromMillisecondsSinceEpoch(tsMs),
                parsed: parsed,
              ),
            );
          }
        }
      } on PlatformException {
        // Fallback silently to manual queue if channel unavailable.
      } on MissingPluginException {
        // Ignore in tests.
      }
    }

    // 2. Manual SMS / Notification paste queue (cross-platform local storage)
    final manualRaw = prefs.getStringList(_manualQueueKey) ?? const <String>[];
    for (final rawJson in manualRaw) {
      try {
        final map = jsonDecode(rawJson) as Map<String, dynamic>;
        final id = map['id']?.toString() ?? '';
        final text = map['text']?.toString() ?? '';
        final tsMs = int.tryParse(map['timestampMs']?.toString() ?? '');
        final parsed = IndianAlertParser.parse(text);
        if (parsed == null) continue;
        final dedupeKey = parsed.dedupeKey;
        if (importedKeys.contains(dedupeKey) ||
            !seenDedupeKeys.add(dedupeKey)) {
          continue;
        }
        items.add(
          CapturedAlertItem(
            id: id,
            packageName: 'manual.paste',
            text: text,
            capturedAt: tsMs == null
                ? DateTime.now()
                : DateTime.fromMillisecondsSinceEpoch(tsMs),
            parsed: parsed,
            isManualPaste: true,
          ),
        );
      } catch (_) {
        // Skip malformed stored items cleanly.
      }
    }

    items.sort((a, b) => b.capturedAt.compareTo(a.capturedAt));
    return mergeCrossAppDuplicates(items);
  }

  /// Merges duplicate notifications across PhonePe/GPay and bank SMS that share
  /// the same amount, nature, and either UPI ref ID or a 5-minute capture window.
  @visibleForTesting
  static List<CapturedAlertItem> mergeCrossAppDuplicates(
    List<CapturedAlertItem> items,
  ) {
    final result = <CapturedAlertItem>[];
    for (final item in items) {
      int matchIdx = -1;
      for (var i = 0; i < result.length; i++) {
        final existing = result[i];
        final sameAmount =
            (existing.parsed.amount - item.parsed.amount).abs() < 0.01;
        final sameNature = existing.parsed.nature == item.parsed.nature;
        if (!sameAmount || !sameNature) continue;

        final sameRef = existing.parsed.referenceId != null &&
            item.parsed.referenceId != null &&
            existing.parsed.referenceId!.toLowerCase() ==
                item.parsed.referenceId!.toLowerCase();
        final closeTime = existing.capturedAt
                .difference(item.capturedAt)
                .abs()
                .inMinutes <=
            5;

        if (sameRef || closeTime) {
          matchIdx = i;
          break;
        }
      }

      if (matchIdx == -1) {
        result.add(item);
      } else {
        final primary = result[matchIdx];
        final enrichedParsed = ParsedPaymentAlert(
          amount: primary.parsed.amount,
          nature: primary.parsed.nature,
          merchant: primary.parsed.merchant.length >= item.parsed.merchant.length
              ? primary.parsed.merchant
              : item.parsed.merchant,
          sourceApp: primary.parsed.sourceApp,
          accountLast4: primary.parsed.accountLast4 ?? item.parsed.accountLast4,
          isCreditCard: primary.parsed.isCreditCard || item.parsed.isCreditCard,
          referenceId: primary.parsed.referenceId ?? item.parsed.referenceId,
          detectedDate: primary.parsed.detectedDate ?? item.parsed.detectedDate,
          rawText: primary.parsed.rawText,
        );
        result[matchIdx] = CapturedAlertItem(
          id: primary.id,
          packageName: primary.packageName,
          title: primary.title,
          text: primary.text,
          capturedAt: primary.capturedAt,
          parsed: enrichedParsed,
          isManualPaste: primary.isManualPaste,
          mergedDuplicates: [...primary.mergedDuplicates, item],
        );
      }
    }
    return result;
  }

  Future<ParsedPaymentAlert?> enqueueManualAlert(String rawText) async {
    final trimmed = rawText.trim();
    final parsed = IndianAlertParser.parse(trimmed);
    if (parsed == null) return null;

    final prefs = await SharedPreferences.getInstance();
    final existing =
        List<String>.from(prefs.getStringList(_manualQueueKey) ?? const []);
    final entry = jsonEncode(<String, dynamic>{
      'id': 'manual_${DateTime.now().microsecondsSinceEpoch}',
      'text': trimmed,
      'timestampMs': DateTime.now().millisecondsSinceEpoch,
    });
    existing.insert(0, entry);
    await prefs.setStringList(_manualQueueKey, existing);
    return parsed;
  }

  Future<void> markAsHandled(
    CapturedAlertItem item, {
    required bool recordDedupe,
  }) async {
    final allItems = [item, ...item.mergedDuplicates];
    for (final sub in allItems) {
      await _markSingleAsHandled(sub, recordDedupe: recordDedupe);
    }
  }

  Future<void> _markSingleAsHandled(
    CapturedAlertItem item, {
    required bool recordDedupe,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    if (recordDedupe) {
      final keys =
          List<String>.from(prefs.getStringList(_importedKeysPref) ?? const []);
      final dedupe = item.parsed.dedupeKey;
      if (!keys.contains(dedupe)) {
        keys.add(dedupe);
        if (keys.length > _maxStoredKeys) {
          keys.removeRange(0, keys.length - _maxStoredKeys);
        }
        await prefs.setStringList(_importedKeysPref, keys);
      }
    }

    if (item.isManualPaste) {
      final existing =
          List<String>.from(prefs.getStringList(_manualQueueKey) ?? const []);
      existing.removeWhere((raw) {
        try {
          final map = jsonDecode(raw) as Map<String, dynamic>;
          return map['id']?.toString() == item.id;
        } catch (_) {
          return false;
        }
      });
      await prefs.setStringList(_manualQueueKey, existing);
    } else if (await isAndroidNotificationAccessSupported()) {
      try {
        await _channel.invokeMethod<void>(
          'removeCapturedNotification',
          <String, dynamic>{'id': item.id},
        );
      } on PlatformException {
        // Ignore
      } on MissingPluginException {
        // Ignore
      }
    }
  }
}
