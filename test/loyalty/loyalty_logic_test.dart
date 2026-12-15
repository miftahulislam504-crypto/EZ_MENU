import 'package:ez_menu/features/loyalty/loyalty_logic.dart';
import 'package:ez_menu/features/loyalty/loyalty_models.dart';
import 'package:flutter_test/flutter_test.dart';

const settings = GrowthSettings(earnPer: 100, earnPoints: 2, redeemValue: 0.5, minRedeemPoints: 50, maxRedeemPercent: 40);

void main() {
  group('points', () {
    test('pointsEarned counts whole blocks of spending', () {
      expect(pointsEarned(settings, 99), 0);
      expect(pointsEarned(settings, 250), 4);
      expect(pointsEarned(settings, 250, multiplier: 1.5), 6);
      expect(pointsEarned(settings, 0), 0);
    });

    test('pointsValue is points times the value of one', () => expect(pointsValue(settings, 100), 50));

    test('maxPointsForOrder respects the share cap, the balance and the minimum', () {
      // 40 percent of 1000 is 400, at 0.5 each that is 800 points.
      expect(maxPointsForOrder(settings, 1000, 5000), 800);
      expect(maxPointsForOrder(settings, 1000, 300), 300);
      expect(maxPointsForOrder(settings, 1000, 40), 0);
      expect(maxPointsForOrder(settings, 0, 500), 0);
    });

    test('loyaltyExplanations give a worked example', () {
      final lines = loyaltyExplanations(settings, (n) => 'Tk $n');
      expect(lines.first, contains('2 points'));
      expect(lines.length, greaterThanOrEqualTo(3));
    });
  });

  group('validateSettings', () {
    test('defaults are valid', () => expect(validateSettings(const GrowthSettings()), isNull));

    test('refuses nonsense', () {
      expect(validateSettings(const GrowthSettings(earnPer: 0)), isNotNull);
      expect(validateSettings(const GrowthSettings(redeemValue: 0)), isNotNull);
      expect(validateSettings(const GrowthSettings(maxRedeemPercent: 101)), isNotNull);
      expect(validateSettings(const GrowthSettings(minRedeemPoints: 0)), isNotNull);
      expect(validateSettings(const GrowthSettings(birthdayBonusPoints: -1)), isNotNull);
    });
  });

  group('tiers', () {
    final silver = LoyaltyTier(nameEn: 'Silver', minPoints: 100);
    final gold = LoyaltyTier(nameEn: 'Gold', minPoints: 500, earnMultiplier: 1.5);
    final black = LoyaltyTier(nameEn: 'Black', minPoints: 2000, earnMultiplier: 2);
    final tiers = [black, silver, gold];

    test('sortedTiers goes from the lowest', () {
      expect(sortedTiers(tiers).map((t) => t.nameEn), ['Silver', 'Gold', 'Black']);
    });

    test('tierFor is the highest tier reached', () {
      expect(tierFor(tiers, 0), isNull);
      expect(tierFor(tiers, 150)?.nameEn, 'Silver');
      expect(tierFor(tiers, 700)?.nameEn, 'Gold');
      expect(tierFor(tiers, 5000)?.nameEn, 'Black');
      expect(tierFor(const [], 10), isNull);
    });

    test('nextTier is the one after, or null at the top', () {
      expect(nextTier(tiers, 700)?.nameEn, 'Black');
      expect(nextTier(tiers, 5000), isNull);
    });

    test('validateTiers refuses duplicates and empty names', () {
      expect(validateTiers(tiers), isNull);
      expect(validateTiers([silver, LoyaltyTier(nameEn: 'Copy', minPoints: 100)]), isNotNull);
      expect(validateTiers([LoyaltyTier(nameEn: '', minPoints: 10)]), isNotNull);
    });
  });

  test('ledgerKindLabel is readable', () {
    expect(ledgerKindLabel('earn'), isNotEmpty);
    expect(ledgerKindLabel('redeem'), isNot('redeem'));
  });
}
