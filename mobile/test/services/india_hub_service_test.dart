import 'package:flutter_test/flutter_test.dart';
import 'package:sure_mobile/services/india_hub_service.dart';

void main() {
  group('IndiaHubService', () {
    test('calculates 0% No-Cost EMI and GST on processing fee', () {
      final res = IndiaHubService.calculateEmi(
        principal: 60000,
        annualRatePercent: 0,
        tenureMonths: 6,
        processingFee: 199,
      );
      expect(res.monthlyEmi, closeTo(10000, 0.01));
      expect(res.totalInterest, closeTo(0, 0.01));
      expect(res.totalGst, closeTo(35.82, 0.05));
    });

    test('calculates interest-bearing EMI', () {
      final res = IndiaHubService.calculateEmi(
        principal: 60000,
        annualRatePercent: 15,
        tenureMonths: 6,
      );
      expect(res.totalInterest, greaterThan(0));
      expect(res.totalPayable, greaterThan(60000));
    });

    test('computes net friend balances and UPI pay URI', () {
      final splits = [
        const MobileFriendSplit(
          id: '1',
          description: 'Dinner',
          friendName: 'Rahul',
          shareAmount: 1200,
          iOweThem: false,
        ),
        const MobileFriendSplit(
          id: '2',
          description: 'Cab',
          friendName: 'Rahul',
          shareAmount: 500,
          iOweThem: true,
        ),
        const MobileFriendSplit(
          id: '3',
          description: 'Movie',
          friendName: 'Asha',
          shareAmount: 400,
          iOweThem: true,
          friendUpi: 'asha@ybl',
        ),
      ];
      final net = IndiaHubService.netFriendBalances(splits);
      expect(net['Rahul'], 700);
      expect(net['Asha'], -400);

      final uri = IndiaHubService.upiPayUri(
        friendName: 'Asha',
        amount: 400,
        upiId: 'asha@ybl',
      );
      expect(uri, isNotNull);
      expect(uri!.scheme, 'upi');
      expect(uri.host, 'pay');
      expect(uri.queryParameters['pa'], 'asha@ybl');
    });

    test('computes FD quarterly compounding and Gold valuation', () {
      final fd = MobileFixedAsset(
        id: '1',
        name: 'HDFC FD',
        assetType: 'FD',
        principal: 100000,
        annualRatePercent: 8.0,
        startDate: DateTime(2025, 12, 26),
      );
      expect(fd.currentValue(DateTime(2026, 12, 26)), greaterThan(108000));

      final gold = MobileFixedAsset(
        id: '2',
        name: '22K Gold',
        assetType: 'Gold',
        principal: 60000,
        annualRatePercent: 0,
        startDate: DateTime(2025, 1, 1),
        quantityGrams: 10,
        ratePerGram: 7800,
      );
      expect(gold.currentValue(DateTime(2026, 12, 26)), 78000);
    });

    test('computes salary split buckets', () {
      final buckets = IndiaHubService.salarySplit(100000);
      expect(buckets.length, 4);
      expect(buckets[0].value, 50000);
      expect(buckets[2].value, 20000);
    });
  });
}
