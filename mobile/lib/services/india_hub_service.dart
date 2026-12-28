import 'dart:convert';
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';

class MobileEmiResult {
  final double monthlyEmi;
  final double totalInterest;
  final double totalGst;
  final double totalPayable;

  const MobileEmiResult({
    required this.monthlyEmi,
    required this.totalInterest,
    required this.totalGst,
    required this.totalPayable,
  });
}

class MobileSinkingFund {
  final String id;
  final String name;
  final double targetAmount;
  final double savedAmount;
  final DateTime dueDate;

  const MobileSinkingFund({
    required this.id,
    required this.name,
    required this.targetAmount,
    required this.savedAmount,
    required this.dueDate,
  });

  double get remaining => math.max(targetAmount - savedAmount, 0);
  double get progressPercent =>
      targetAmount <= 0 ? 0 : math.min((savedAmount / targetAmount) * 100, 100);

  int monthsLeft(DateTime asOf) {
    final days = dueDate.difference(asOf).inDays;
    return math.max((days / 30).ceil(), 1);
  }

  double monthlyNeeded(DateTime asOf) {
    if (remaining <= 0) return 0;
    return remaining / monthsLeft(asOf);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'targetAmount': targetAmount,
        'savedAmount': savedAmount,
        'dueDate': dueDate.toIso8601String(),
      };

  factory MobileSinkingFund.fromJson(Map<String, dynamic> j) => MobileSinkingFund(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        targetAmount: (j['targetAmount'] as num?)?.toDouble() ?? 0,
        savedAmount: (j['savedAmount'] as num?)?.toDouble() ?? 0,
        dueDate: DateTime.tryParse(j['dueDate']?.toString() ?? '') ??
            DateTime.now().add(const Duration(days: 180)),
      );
}

class MobileFriendSplit {
  final String id;
  final String description;
  final String friendName;
  final double shareAmount;
  final bool iOweThem;
  final String? friendUpi;
  final bool settled;

  const MobileFriendSplit({
    required this.id,
    required this.description,
    required this.friendName,
    required this.shareAmount,
    required this.iOweThem,
    this.friendUpi,
    this.settled = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'description': description,
        'friendName': friendName,
        'shareAmount': shareAmount,
        'iOweThem': iOweThem,
        'friendUpi': friendUpi,
        'settled': settled,
      };

  factory MobileFriendSplit.fromJson(Map<String, dynamic> j) => MobileFriendSplit(
        id: j['id']?.toString() ?? '',
        description: j['description']?.toString() ?? '',
        friendName: j['friendName']?.toString() ?? '',
        shareAmount: (j['shareAmount'] as num?)?.toDouble() ?? 0,
        iOweThem: j['iOweThem'] == true,
        friendUpi: j['friendUpi']?.toString(),
        settled: j['settled'] == true,
      );
}

class MobileFixedAsset {
  final String id;
  final String name;
  final String assetType;
  final double principal;
  final double annualRatePercent;
  final DateTime startDate;
  final double? quantityGrams;
  final double? ratePerGram;

  const MobileFixedAsset({
    required this.id,
    required this.name,
    required this.assetType,
    required this.principal,
    required this.annualRatePercent,
    required this.startDate,
    this.quantityGrams,
    this.ratePerGram,
  });

  double currentValue(DateTime asOf) {
    if ((assetType == 'Gold' || assetType == 'SGB') &&
        (quantityGrams ?? 0) > 0 &&
        (ratePerGram ?? 0) > 0) {
      return quantityGrams! * ratePerGram!;
    }
    final years = math.max(asOf.difference(startDate).inDays / 365.0, 0.0);
    final rate = annualRatePercent / 100.0;
    if (rate <= 0 || years <= 0) return principal;
    final freq = assetType == 'FD' ? 4.0 : 1.0;
    return principal * math.pow(1 + rate / freq, freq * years);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'assetType': assetType,
        'principal': principal,
        'annualRatePercent': annualRatePercent,
        'startDate': startDate.toIso8601String(),
        'quantityGrams': quantityGrams,
        'ratePerGram': ratePerGram,
      };

  factory MobileFixedAsset.fromJson(Map<String, dynamic> j) => MobileFixedAsset(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        assetType: j['assetType']?.toString() ?? 'FD',
        principal: (j['principal'] as num?)?.toDouble() ?? 0,
        annualRatePercent: (j['annualRatePercent'] as num?)?.toDouble() ?? 0,
        startDate:
            DateTime.tryParse(j['startDate']?.toString() ?? '') ?? DateTime.now(),
        quantityGrams: (j['quantityGrams'] as num?)?.toDouble(),
        ratePerGram: (j['ratePerGram'] as num?)?.toDouble(),
      );
}

class MobileWarranty {
  final String id;
  final String item;
  final String category;
  final DateTime expiryDate;

  const MobileWarranty({
    required this.id,
    required this.item,
    required this.category,
    required this.expiryDate,
  });

  int daysLeft(DateTime asOf) => expiryDate.difference(asOf).inDays;
  bool isExpiringSoon(DateTime asOf) => daysLeft(asOf) <= 30;

  Map<String, dynamic> toJson() => {
        'id': id,
        'item': item,
        'category': category,
        'expiryDate': expiryDate.toIso8601String(),
      };

  factory MobileWarranty.fromJson(Map<String, dynamic> j) => MobileWarranty(
        id: j['id']?.toString() ?? '',
        item: j['item']?.toString() ?? '',
        category: j['category']?.toString() ?? '',
        expiryDate: DateTime.tryParse(j['expiryDate']?.toString() ?? '') ??
            DateTime.now().add(const Duration(days: 365)),
      );
}

/// Offline-first calculations and local persistence for Waves B, C, and D
/// inside the Android app (zero extra risky permissions, 100% Play Protect safe).
class IndiaHubService {
  static const _fundsKey = 'india_hub_sinking_funds_v1';
  static const _splitsKey = 'india_hub_friend_splits_v1';
  static const _assetsKey = 'india_hub_fixed_assets_v1';
  static const _warrantiesKey = 'india_hub_warranties_v1';
  static const _taxKey = 'india_hub_tax_deductions_v1';
  static const _safeSpendKey = 'india_hub_safe_spend_v1';

  static const Map<String, double> taxLimits = {
    '80C': 150000,
    '80D': 50000,
    '80CCD1B': 50000,
  };

  static MobileEmiResult calculateEmi({
    required double principal,
    required double annualRatePercent,
    required int tenureMonths,
    double processingFee = 0,
    double gstPercent = 18,
  }) {
    if (principal <= 0 || tenureMonths <= 0) {
      return const MobileEmiResult(
        monthlyEmi: 0,
        totalInterest: 0,
        totalGst: 0,
        totalPayable: 0,
      );
    }

    final monthlyRate = (annualRatePercent / 12.0) / 100.0;
    final gstRate = gstPercent / 100.0;
    final double emi;
    if (monthlyRate == 0) {
      emi = principal / tenureMonths;
    } else {
      final factor = math.pow(1 + monthlyRate, tenureMonths).toDouble();
      emi = principal * monthlyRate * factor / (factor - 1);
    }

    var remaining = principal;
    var totalInterest = 0.0;
    var totalGst = processingFee * gstRate;
    for (var i = 1; i <= tenureMonths; i++) {
      final interest = remaining * monthlyRate;
      totalInterest += interest;
      totalGst += interest * gstRate;
      final principalPart = i == tenureMonths ? remaining : (emi - interest);
      remaining = math.max(remaining - principalPart, 0);
    }

    return MobileEmiResult(
      monthlyEmi: emi,
      totalInterest: totalInterest,
      totalGst: totalGst,
      totalPayable: principal + totalInterest + processingFee + totalGst,
    );
  }

  static Map<String, double> netFriendBalances(List<MobileFriendSplit> splits) {
    final map = <String, double>{};
    for (final s in splits) {
      if (s.settled) continue;
      final signed = s.iOweThem ? -s.shareAmount : s.shareAmount;
      map[s.friendName] = (map[s.friendName] ?? 0) + signed;
    }
    return map;
  }

  static Uri? upiPayUri({
    required String friendName,
    required double amount,
    required String upiId,
    String note = 'Split settlement',
  }) {
    final trimmed = upiId.trim();
    if (trimmed.isEmpty || amount <= 0) return null;
    return Uri(
      scheme: 'upi',
      host: 'pay',
      queryParameters: {
        'pa': trimmed,
        'pn': friendName.trim(),
        'am': amount.toStringAsFixed(2),
        'cu': 'INR',
        'tn': note,
      },
    );
  }

  static List<MapEntry<String, double>> salarySplit(double income) => [
        MapEntry('Needs (50%)', income * 0.50),
        MapEntry('Wants (20%)', income * 0.20),
        MapEntry('SIPs & Investments (20%)', income * 0.20),
        MapEntry('Emergency & Sinking (10%)', income * 0.10),
      ];

  Future<List<MobileSinkingFund>> loadFunds() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_fundsKey);
    if (raw == null || raw.isEmpty) {
      return [
        MobileSinkingFund(
          id: 'starter_ins',
          name: 'Vehicle Insurance',
          targetAmount: 18000,
          savedAmount: 0,
          dueDate: DateTime.now().add(const Duration(days: 180)),
        ),
        MobileSinkingFund(
          id: 'starter_fest',
          name: 'Festivals & Gifts',
          targetAmount: 15000,
          savedAmount: 0,
          dueDate: DateTime.now().add(const Duration(days: 240)),
        ),
      ];
    }
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => MobileSinkingFund.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveFunds(List<MobileSinkingFund> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _fundsKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<List<MobileFriendSplit>> loadSplits() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_splitsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => MobileFriendSplit.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveSplits(List<MobileFriendSplit> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _splitsKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<List<MobileFixedAsset>> loadAssets() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_assetsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => MobileFixedAsset.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveAssets(List<MobileFixedAsset> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _assetsKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<List<MobileWarranty>> loadWarranties() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_warrantiesKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => MobileWarranty.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveWarranties(List<MobileWarranty> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _warrantiesKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<Map<String, double>> loadTaxDeductions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_taxKey);
    if (raw == null || raw.isEmpty) {
      return {'80C': 0, '80D': 0, '80CCD1B': 0, 'HRA': 0};
    }
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return map.map((k, v) => MapEntry(k, (v as num?)?.toDouble() ?? 0));
  }

  Future<void> saveTaxDeductions(Map<String, double> values) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_taxKey, jsonEncode(values));
  }

  Future<Map<String, double>> loadSafeSpendInputs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_safeSpendKey);
    if (raw == null || raw.isEmpty) {
      return {'cash': 0, 'bills': 0, 'monthlyBurn': 30000};
    }
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return map.map((k, v) => MapEntry(k, (v as num?)?.toDouble() ?? 0));
  }

  Future<void> saveSafeSpendInputs(Map<String, double> values) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_safeSpendKey, jsonEncode(values));
  }
}
