import 'package:flutter_test/flutter_test.dart';
import 'package:sure_mobile/models/account.dart';
import 'package:sure_mobile/services/auto_capture_service.dart';
import 'package:sure_mobile/services/indian_alert_parser.dart';

void main() {
  group('IndianAlertParser', () {
    test('parses PhonePe paid UPI alert', () {
      final parsed = IndianAlertParser.parse(
        'Paid Rs. 240.00 to Swiggy via PhonePe UPI Ref No 634912345678',
        packageName: 'com.phonepe.app',
      );

      expect(parsed, isNotNull);
      expect(parsed!.amount, 240.0);
      expect(parsed.nature, 'expense');
      expect(parsed.sourceApp, 'PhonePe');
      expect(parsed.merchant, 'Swiggy');
      expect(parsed.referenceId, '634912345678');
    });

    test('parses Google Pay income notification', () {
      final parsed = IndianAlertParser.parse(
        'Rahul Sharma paid you ₹1,500.00',
        packageName: 'com.google.android.apps.nbu.paisa.user',
      );

      expect(parsed, isNotNull);
      expect(parsed!.amount, 1500.0);
      expect(parsed.nature, 'income');
      expect(parsed.sourceApp, 'GPay');
      expect(parsed.merchant, 'Rahul Sharma');
    });

    test('parses CRED credit card bill payment', () {
      final parsed = IndianAlertParser.parse(
        'Paid ₹14,520 towards HDFC Bank Credit Card ending 4321 via CRED',
        packageName: 'com.dreamplug.androidapp',
      );

      expect(parsed, isNotNull);
      expect(parsed!.amount, 14520.0);
      expect(parsed.nature, 'expense');
      expect(parsed.sourceApp, 'CRED');
      expect(parsed.isCreditCard, isTrue);
      expect(parsed.accountLast4, '4321');
    });

    test('parses HDFC Credit Card spend SMS with date and last 4', () {
      final parsed = IndianAlertParser.parse(
        'Rs.1,850.00 spent on HDFC Bank Card x5678 at FLIPKART on 14/12/2026',
      );

      expect(parsed, isNotNull);
      expect(parsed!.amount, 1850.0);
      expect(parsed.nature, 'expense');
      expect(parsed.sourceApp, 'HDFC Bank');
      expect(parsed.isCreditCard, isTrue);
      expect(parsed.accountLast4, '5678');
      expect(parsed.merchant, 'FLIPKART');
      expect(parsed.detectedDate, DateTime(2026, 12, 14));
    });

    test('parses ICICI Bank UPI debit SMS correctly as expense', () {
      final parsed = IndianAlertParser.parse(
        'ICICI Bank Acct XX7890 debited for Rs 420.50 on 14-12-26; UBER INDIA credited. UPI:634900112233.',
      );

      expect(parsed, isNotNull);
      expect(parsed!.amount, 420.50);
      expect(parsed.nature, 'expense');
      expect(parsed.sourceApp, 'ICICI Bank');
      expect(parsed.accountLast4, '7890');
      expect(parsed.referenceId, '634900112233');
    });

    test('ignores OTP and promotional notifications', () {
      final otp = IndianAlertParser.parse(
        'Your OTP is 492011 for transaction of Rs. 2,500 at Amazon. Do not share with anyone.',
      );
      final promo = IndianAlertParser.parse(
        'Win up to Rs. 1,000 cashback offer! Apply now for a pre-approved card.',
      );

      expect(otp, isNull);
      expect(promo, isNull);
    });

    test('suggestAccount matches last4 digits and card vs bank fallback', () {
      final bank = Account(
        id: '1',
        name: 'HDFC Savings **7890',
        balance: '50000',
        currency: 'INR',
        classification: 'asset',
        accountType: 'depository',
      );
      final card = Account(
        id: '2',
        name: 'HDFC Millennia x5678',
        balance: '12000',
        currency: 'INR',
        classification: 'liability',
        accountType: 'credit_card',
      );

      final cardSpend = IndianAlertParser.parse(
        'INR 899.00 spent on HDFC Card x5678 at ZOMATO',
      )!;
      expect(cardSpend.suggestAccount([bank, card])?.id, '2');

      final genericBankDebit = IndianAlertParser.parse(
        'Paid Rs. 120 to Chai Point via PhonePe',
      )!;
      expect(genericBankDebit.suggestAccount([card, bank])?.id, '1');
    });

    test('mergeCrossAppDuplicates merges PhonePe and Bank SMS with same UPI ref', () {
      final now = DateTime(2026, 12, 15, 19, 30);
      final phonePe = CapturedAlertItem(
        id: '1',
        packageName: 'com.phonepe.app',
        text: 'Paid Rs. 240.00 to Swiggy via PhonePe Ref No 634912345678',
        capturedAt: now,
        parsed: IndianAlertParser.parse(
          'Paid Rs. 240.00 to Swiggy via PhonePe Ref No 634912345678',
          packageName: 'com.phonepe.app',
        )!,
      );
      final hdfcSms = CapturedAlertItem(
        id: '2',
        packageName: 'android.share_sheet',
        text: 'INR 240.00 debited from A/c **1234 to VPA swiggy UPI Ref No 634912345678',
        capturedAt: now.add(const Duration(seconds: 12)),
        parsed: IndianAlertParser.parse(
          'INR 240.00 debited from A/c **1234 to VPA swiggy UPI Ref No 634912345678',
        )!,
      );

      final merged = AutoCaptureService.mergeCrossAppDuplicates([phonePe, hdfcSms]);
      expect(merged.length, 1);
      expect(merged.first.parsed.amount, 240.0);
      expect(merged.first.parsed.accountLast4, '1234');
      expect(merged.first.mergedDuplicates.length, 1);
    });
  });
}
