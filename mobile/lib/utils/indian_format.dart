import 'package:flutter/material.dart';

/// Utilities for Indian Financial Year (Apr 1 – Mar 31) ranges and
/// Indian Lakhs/Crores number grouping (`12,34,567.89`).
class IndianFormat {
  const IndianFormat._();

  /// Returns the Indian Financial Year range (`Apr 1` to `Mar 31`).
  /// Use [offsetYears] = `0` for the current FY, `-1` for the previous FY.
  static DateTimeRange financialYearRange(
    DateTime asOf, {
    int offsetYears = 0,
  }) {
    final startYear = (asOf.month >= 4 ? asOf.year : asOf.year - 1) + offsetYears;
    final start = DateTime(startYear, 4, 1);
    final end = offsetYears == 0
        ? DateTime(asOf.year, asOf.month, asOf.day)
        : DateTime(startYear + 1, 3, 31);
    return DateTimeRange(start: start, end: end);
  }

  /// Human-readable label such as `FY 2026-27`.
  static String financialYearLabel(DateTime asOf, {int offsetYears = 0}) {
    final startYear = (asOf.month >= 4 ? asOf.year : asOf.year - 1) + offsetYears;
    final endYearShort = ((startYear + 1) % 100).toString().padLeft(2, '0');
    return 'FY $startYear-$endYearShort';
  }

  /// Formats a number using Indian grouping (`12,34,567.89`) when
  /// [indianGrouping] is true, or international grouping (`1,234,567.89`) otherwise.
  static String formatAmount(
    double value, {
    bool indianGrouping = true,
    int decimals = 2,
    String symbol = '₹',
  }) {
    final negative = value < 0;
    final fixed = value.abs().toStringAsFixed(decimals);
    final parts = fixed.split('.');
    final intPart = parts[0];
    final decPart = parts.length > 1 ? '.${parts[1]}' : '';

    final String grouped;
    if (indianGrouping && intPart.length > 3) {
      final last3 = intPart.substring(intPart.length - 3);
      var rest = intPart.substring(0, intPart.length - 3);
      final chunks = <String>[];
      while (rest.length > 2) {
        chunks.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) chunks.insert(0, rest);
      grouped = '${chunks.join(',')},$last3';
    } else {
      final buf = StringBuffer();
      for (var i = 0; i < intPart.length; i++) {
        if (i > 0 && (intPart.length - i) % 3 == 0) {
          buf.write(',');
        }
        buf.write(intPart[i]);
      }
      grouped = buf.toString();
    }

    return '${negative ? '-' : ''}$symbol$grouped$decPart';
  }
}
