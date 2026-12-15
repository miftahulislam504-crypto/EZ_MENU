import 'loyalty_models.dart';

/// Points a spend earns: whole blocks of [GrowthSettings.earnPer], times the
/// points per block, times the tier multiplier (rounded down).
int pointsEarned(GrowthSettings s, double amount, {double multiplier = 1}) {
  if (amount <= 0 || s.earnPer <= 0) return 0;
  final blocks = (amount / s.earnPer).floor();
  return (blocks * s.earnPoints * multiplier).floor();
}

/// The money value of some points.
double pointsValue(GrowthSettings s, int points) => points * s.redeemValue;

/// The most points an order of [orderTotal] may use: capped by the share of the
/// order that points may pay and by what the customer holds.
int maxPointsForOrder(GrowthSettings s, double orderTotal, int balance) {
  if (s.redeemValue <= 0 || orderTotal <= 0) return 0;
  final byShare = (orderTotal * s.maxRedeemPercent / 100 / s.redeemValue).floor();
  final most = byShare < balance ? byShare : balance;
  return most < s.minRedeemPoints ? 0 : most;
}

/// One short line per rule, with a worked example. [format] writes an amount.
List<String> loyaltyExplanations(GrowthSettings s, String Function(num) format) {
  final lines = <String>[];
  final spend = s.earnPer * 5;
  lines.add(
    'Guests earn ${s.earnPoints} ${_points(s.earnPoints)} for every ${format(s.earnPer)} they spend. '
    'An order of ${format(spend)} earns ${pointsEarned(s, spend)} ${_points(pointsEarned(s, spend))}.',
  );
  lines.add(
    'Each point is worth ${format(s.redeemValue)}. '
    '${s.minRedeemPoints} ${_points(s.minRedeemPoints)} are needed before a guest can use them, '
    'worth ${format(pointsValue(s, s.minRedeemPoints))}.',
  );
  lines.add('Points may pay for at most ${s.maxRedeemPercent} percent of an order.');
  if (s.birthdayBonusPoints > 0) {
    lines.add('A guest gets ${s.birthdayBonusPoints} bonus ${_points(s.birthdayBonusPoints)} in their birthday month.');
  }
  return lines;
}

String _points(int n) => n == 1 ? 'point' : 'points';

/// What is wrong with the settings, or null when they can be saved.
String? validateSettings(GrowthSettings s) {
  if (s.earnPer <= 0) return 'Enter how much a guest spends to earn points.';
  if (s.earnPoints < 1 || s.earnPoints > 1000) return 'Points earned must be between 1 and 1000.';
  if (s.redeemValue <= 0) return 'Enter what one point is worth.';
  if (s.minRedeemPoints < 1) return 'The least points to use must be at least 1.';
  if (s.maxRedeemPercent < 1 || s.maxRedeemPercent > 100) return 'The share of an order points may pay must be between 1 and 100 percent.';
  if (s.birthdayBonusPoints < 0 || s.birthdayBonusPoints > 100000) return 'The birthday bonus must be between 0 and 100000 points.';
  return null;
}

/// What is wrong with the tiers, or null when they can be saved.
String? validateTiers(List<LoyaltyTier> tiers) {
  if (tiers.length > 8) return 'A business can have up to 8 tiers.';
  final seen = <int>{};
  for (final t in tiers) {
    final named = (t.nameEn ?? '').trim().isNotEmpty || (t.nameBn ?? '').trim().isNotEmpty;
    if (!named) return 'Give every tier a name.';
    if (t.minPoints < 1) return 'Every tier needs at least 1 point.';
    if (t.earnMultiplier < 1 || t.earnMultiplier > 10) return 'The earning multiplier must be between 1 and 10.';
    if (!seen.add(t.minPoints)) return 'Two tiers need different point levels.';
  }
  return null;
}

/// Tiers from the lowest level up.
List<LoyaltyTier> sortedTiers(List<LoyaltyTier> tiers) =>
    [...tiers]..sort((a, b) => a.minPoints.compareTo(b.minPoints));

/// The tier a guest with [lifetimePoints] has reached, or null below the first.
LoyaltyTier? tierFor(List<LoyaltyTier> tiers, int lifetimePoints) {
  LoyaltyTier? best;
  for (final t in sortedTiers(tiers)) {
    if (lifetimePoints >= t.minPoints) best = t;
  }
  return best;
}

/// The next tier above [lifetimePoints], or null at the top.
LoyaltyTier? nextTier(List<LoyaltyTier> tiers, int lifetimePoints) {
  for (final t in sortedTiers(tiers)) {
    if (t.minPoints > lifetimePoints) return t;
  }
  return null;
}

/// Plain label for a ledger entry kind.
String ledgerKindLabel(String kind) {
  switch (kind) {
    case 'earn':
      return 'Earned on an order';
    case 'redeem':
      return 'Used on an order';
    case 'adjust':
      return 'Changed by staff';
    case 'birthday':
      return 'Birthday bonus';
    case 'refund':
      return 'Returned after a refund';
    case 'reverse':
      return 'Taken back';
    default:
      return kind.isEmpty ? 'Points' : '${kind[0].toUpperCase()}${kind.substring(1).replaceAll('_', ' ')}';
  }
}
