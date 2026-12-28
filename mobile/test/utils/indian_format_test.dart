import 'package:flutter_test/flutter_test.dart';
import 'package:sure_mobile/utils/indian_format.dart';

void main() {
  group('IndianFormat', () {
    test('formats amounts in Indian Lakhs/Crores grouping', () {
      expect(IndianFormat.formatAmount(950), '₹950.00');
      expect(IndianFormat.formatAmount(123456.78), '₹1,23,456.78');
      expect(IndianFormat.formatAmount(12345678.5), '₹1,23,45,678.50');
      expect(IndianFormat.formatAmount(-45200), '-₹45,200.00');
    });

    test('formats amounts in international grouping when disabled', () {
      expect(
        IndianFormat.formatAmount(12345678.5, indianGrouping: false),
        '₹12,345,678.50',
      );
    });

    test('computes current and previous Indian FY (Apr–Mar)', () {
      final dec = DateTime(2026, 12, 25);
      final curDec = IndianFormat.financialYearRange(dec);
      expect(curDec.start, DateTime(2026, 4, 1));
      expect(curDec.end, DateTime(2026, 12, 25));
      expect(IndianFormat.financialYearLabel(dec), 'FY 2026-27');

      final prevDec = IndianFormat.financialYearRange(dec, offsetYears: -1);
      expect(prevDec.start, DateTime(2025, 4, 1));
      expect(prevDec.end, DateTime(2026, 3, 31));
      expect(IndianFormat.financialYearLabel(dec, offsetYears: -1), 'FY 2025-26');

      final feb = DateTime(2027, 2, 10);
      final curFeb = IndianFormat.financialYearRange(feb);
      expect(curFeb.start, DateTime(2026, 4, 1));
      expect(curFeb.end, DateTime(2027, 2, 10));
      expect(IndianFormat.financialYearLabel(feb), 'FY 2026-27');
    });
  });
}
