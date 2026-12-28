import '../models/account.dart';

class ParsedPaymentAlert {
  final double amount;
  final String nature; // 'expense' or 'income'
  final String merchant;
  final String sourceApp;
  final String? accountLast4;
  final bool isCreditCard;
  final String? referenceId;
  final DateTime? detectedDate;
  final String rawText;

  const ParsedPaymentAlert({
    required this.amount,
    required this.nature,
    required this.merchant,
    required this.sourceApp,
    this.accountLast4,
    this.isCreditCard = false,
    this.referenceId,
    this.detectedDate,
    required this.rawText,
  });

  String get dedupeKey {
    if (referenceId != null && referenceId!.isNotEmpty) {
      return 'ref:${referenceId!.toLowerCase()}';
    }
    final normalizedMerchant =
        merchant.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final datePart = detectedDate == null
        ? ''
        : '${detectedDate!.year}-${detectedDate!.month}-${detectedDate!.day}';
    return '$nature|${amount.toStringAsFixed(2)}|$sourceApp|$normalizedMerchant|$datePart';
  }

  /// Picks the best matching account (last-4 digits -> credit card -> bank).
  Account? suggestAccount(List<Account> accounts) {
    if (accounts.isEmpty) return null;

    if (accountLast4 != null && accountLast4!.isNotEmpty) {
      for (final account in accounts) {
        if (account.name.contains(accountLast4!) ||
            (account.institutionName?.contains(accountLast4!) ?? false)) {
          return account;
        }
      }
    }

    if (isCreditCard) {
      for (final account in accounts) {
        if (account.accountType == 'credit_card') return account;
      }
    }

    for (final account in accounts) {
      if (account.accountType == 'depository') return account;
    }

    return accounts.first;
  }
}

class IndianAlertParser {
  static final RegExp _otpOrPromoRegex = RegExp(
    r'\b(?:otp|one\s*time\s*password|verification\s*code|do\s*not\s*share|pre[- ]?approved|apply\s+now|win\s+up\s+to|cashback\s+offer|kyc\s+pending)\b',
    caseSensitive: false,
  );

  static final RegExp _creditKeywordRegex = RegExp(
    r'\b(?:credited|received|paid\s+you|sent\s+you|deposited|refund|cashback\s+credited)\b',
    caseSensitive: false,
  );

  static final RegExp _debitKeywordRegex = RegExp(
    r'\b(?:debited|spent|paid|withdrawn|sent|deducted|charged|purchase|txn|payment\s+of)\b',
    caseSensitive: false,
  );

  static final List<RegExp> _amountRegexes = [
    RegExp(
      r'(?:₹|INR|Rs\.?)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    ),
    RegExp(
      r'(?:debited|credited)\s+(?:by|for|with)\s*(?:₹|INR|Rs\.?)?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    ),
    RegExp(
      r'([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(?:INR|Rs\.?)\b',
      caseSensitive: false,
    ),
  ];

  static final RegExp _last4Regex = RegExp(
    r'(?:a/c|acct|account|card(?:\s+ending(?:\s+in)?)?|ending(?:\s+with)?|xx+|\*+|x)\s*[:\-]?\s*[*xX]*([0-9]{4})\b',
    caseSensitive: false,
  );

  static final RegExp _refRegex = RegExp(
    r'(?:(?:upi\s*(?:ref(?:\s*no)?|id)|utr|ref(?:\s*no)?|txn\s*(?:id|no))\s*[:#\-]?\s*|upi\s*[:#\-]\s*)([A-Za-z0-9]{8,24})',
    caseSensitive: false,
  );

  static final RegExp _creditCardContextRegex = RegExp(
    r'\b(?:credit\s*card|cred\b|\bcc\b|card\s*(?:ending|xx|\*+|x\d{4}))\b',
    caseSensitive: false,
  );

  static ParsedPaymentAlert? parse(
    String rawText, {
    String? packageName,
    String? title,
  }) {
    final combined = [
      if (title != null && title.trim().isNotEmpty) title.trim(),
      rawText.trim(),
    ].where((s) => s.isNotEmpty).join(' — ');

    if (combined.isEmpty || _otpOrPromoRegex.hasMatch(combined)) {
      return null;
    }

    final amount = _extractAmount(combined);
    if (amount == null || amount <= 0) {
      return null;
    }

    final hasCreditSignal = _creditKeywordRegex.hasMatch(combined);
    final hasDebitSignal = _debitKeywordRegex.hasMatch(combined);

    // Require at least one explicit transaction action word so balances/alerts
    // without an actual transaction don't create false entries.
    if (!hasCreditSignal && !hasDebitSignal) {
      return null;
    }

    final nature = _determineNature(combined, hasCreditSignal, hasDebitSignal);
    final sourceApp = _detectSourceApp(combined, packageName: packageName);
    final last4Match = _last4Regex.firstMatch(combined);
    final refMatch = _refRegex.firstMatch(combined);
    final merchant = _extractMerchant(
      combined,
      title: title,
      sourceApp: sourceApp,
      nature: nature,
    );

    return ParsedPaymentAlert(
      amount: amount,
      nature: nature,
      merchant: merchant,
      sourceApp: sourceApp,
      accountLast4: last4Match?.group(1),
      isCreditCard: _creditCardContextRegex.hasMatch(combined) ||
          sourceApp == 'CRED',
      referenceId: refMatch?.group(1),
      detectedDate: _extractDate(combined),
      rawText: combined,
    );
  }

  static double? _extractAmount(String text) {
    for (final regex in _amountRegexes) {
      final match = regex.firstMatch(text);
      if (match != null) {
        final raw = match.group(1)?.replaceAll(',', '');
        final parsed = raw == null ? null : double.tryParse(raw);
        if (parsed != null && parsed > 0) {
          return parsed;
        }
      }
    }
    return null;
  }

  static String _determineNature(
    String text,
    bool hasCreditSignal,
    bool hasDebitSignal,
  ) {
    // Handle bank phrasing like "debited ... UPI: Merchant credited" -> expense.
    if (RegExp(r'\b(?:debited|spent|you\s+paid|paid\s+(?:₹|inr|rs))\b',
            caseSensitive: false)
        .hasMatch(text)) {
      return 'expense';
    }
    if (RegExp(r'\b(?:paid\s+you|sent\s+you|received\s+(?:₹|inr|rs)|credited\s+to\s+(?:your\s+)?(?:a/c|acct|account))\b',
            caseSensitive: false)
        .hasMatch(text)) {
      return 'income';
    }
    if (hasCreditSignal && !hasDebitSignal) return 'income';
    return 'expense';
  }

  static String _detectSourceApp(String text, {String? packageName}) {
    final pkg = (packageName ?? '').toLowerCase();
    if (pkg.contains('phonepe')) return 'PhonePe';
    if (pkg.contains('paisa')) return 'GPay';
    if (pkg.contains('paytm')) return 'Paytm';
    if (pkg.contains('dreamplug')) return 'CRED';
    if (pkg.contains('npci.upiapp')) return 'BHIM';
    if (pkg.contains('amazon')) return 'Amazon Pay';
    if (pkg.contains('hdfc')) return 'HDFC Bank';
    if (pkg.contains('icici')) return 'ICICI Bank';
    if (pkg.contains('sbi')) return 'SBI';
    if (pkg.contains('axis')) return 'Axis Bank';
    if (pkg.contains('kbank') || pkg.contains('kotak')) return 'Kotak Bank';

    final lower = text.toLowerCase();
    if (lower.contains('phonepe')) return 'PhonePe';
    if (lower.contains('google pay') || lower.contains('gpay')) return 'GPay';
    if (lower.contains('paytm')) return 'Paytm';
    if (RegExp(r'\bcred\b').hasMatch(lower)) return 'CRED';
    if (lower.contains('hdfc')) return 'HDFC Bank';
    if (lower.contains('icici')) return 'ICICI Bank';
    if (RegExp(r'\bsbi\b').hasMatch(lower)) return 'SBI';
    if (lower.contains('axis')) return 'Axis Bank';
    if (lower.contains('kotak')) return 'Kotak Bank';
    if (lower.contains('upi')) return 'UPI';
    return 'Bank Alert';
  }

  static String _extractMerchant(
    String text, {
    String? title,
    required String sourceApp,
    required String nature,
  }) {
    final patterns = <RegExp>[
      // "Paid ₹240 to Swiggy" / "trf to ZEPTO" / "at AMAZON" / "towards HDFC Card"
      RegExp(
        r'(?:to|at|towards|trf\s+to|merchant)\s+([A-Za-z0-9&._\- ]{2,40}?)(?=\s+(?:via|using|from|on|ref|utr|upi|successful|credited|debited)\b|[.;,(]|$)',
        caseSensitive: false,
      ),
      // "Received ₹500 from Rahul" / "Rahul paid you ₹500"
      RegExp(
        r'\bfrom\s+([A-Za-z0-9&._\- ]{2,40}?)(?=\s+(?:via|on|ref|utr|upi)\b|[.;,(]|$)',
        caseSensitive: false,
      ),
      RegExp(
        r'^([A-Za-z0-9&._\- ]{2,35}?)\s+(?:paid\s+you|sent\s+you)\b',
        caseSensitive: false,
      ),
      // "VPA merchant@okaxis"
      RegExp(
        r'\bvpa\s+([A-Za-z0-9._\-]+@[A-Za-z0-9._\-]+)',
        caseSensitive: false,
      ),
    ];

    for (final regex in patterns) {
      final match = regex.firstMatch(text);
      final rawMerchant = match?.group(1)?.trim();
      if (rawMerchant != null && rawMerchant.length >= 2) {
        final cleaned = rawMerchant
            .replaceAll(RegExp(r'\s+'), ' ')
            .replaceAll(RegExp(r'^[-:\s]+|[-:\s]+$'), '');
        if (cleaned.isNotEmpty &&
            !RegExp(r'^(?:a/c|acct|account|your|bank)$', caseSensitive: false)
                .hasMatch(cleaned)) {
          return cleaned;
        }
      }
    }

    if (title != null &&
        title.trim().isNotEmpty &&
        title.trim().length <= 40 &&
        !_amountRegexes.first.hasMatch(title)) {
      return title.trim();
    }

    return nature == 'income' ? '$sourceApp Receipt' : '$sourceApp Payment';
  }

  static DateTime? _extractDate(String text) {
    final numericDate = RegExp(
      r'\b(\d{4})-(\d{2})-(\d{2})\b|\b(\d{1,2})[/\-](\d{1,2})[/\-](\d{2,4})\b',
    ).firstMatch(text);
    if (numericDate != null) {
      if (numericDate.group(1) != null) {
        final y = int.tryParse(numericDate.group(1)!);
        final m = int.tryParse(numericDate.group(2)!);
        final d = int.tryParse(numericDate.group(3)!);
        if (y != null && m != null && d != null) {
          return DateTime.tryParse(
            '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}',
          );
        }
      } else {
        final d = int.tryParse(numericDate.group(4)!);
        final m = int.tryParse(numericDate.group(5)!);
        var y = int.tryParse(numericDate.group(6)!);
        if (d != null && m != null && y != null) {
          if (y < 100) y += 2000;
          if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
            return DateTime(y, m, d);
          }
        }
      }
    }
    return null;
  }
}
