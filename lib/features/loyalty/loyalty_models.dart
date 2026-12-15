import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// The customer account, feedback and loyalty switches of the business
/// (`growth_settings`).
class GrowthSettings {
  const GrowthSettings({
    this.accountsEnabled = false,
    this.feedbackEnabled = true,
    this.feedbackModeration = true,
    this.reviewsPublic = true,
    this.loyaltyEnabled = false,
    this.earnPer = 100,
    this.earnPoints = 1,
    this.redeemValue = 1,
    this.minRedeemPoints = 50,
    this.maxRedeemPercent = 50,
    this.birthdayBonusPoints = 0,
  });

  final bool accountsEnabled;
  final bool feedbackEnabled;
  final bool feedbackModeration;
  final bool reviewsPublic;
  final bool loyaltyEnabled;

  /// Spend this much (in the business currency) to earn [earnPoints] points.
  final double earnPer;
  final int earnPoints;

  /// What one point is worth when it is used on an order.
  final double redeemValue;
  final int minRedeemPoints;

  /// The most of an order that points may pay, in percent.
  final int maxRedeemPercent;
  final int birthdayBonusPoints;

  GrowthSettings copyWith({
    bool? accountsEnabled,
    bool? feedbackEnabled,
    bool? feedbackModeration,
    bool? reviewsPublic,
    bool? loyaltyEnabled,
    double? earnPer,
    int? earnPoints,
    double? redeemValue,
    int? minRedeemPoints,
    int? maxRedeemPercent,
    int? birthdayBonusPoints,
  }) =>
      GrowthSettings(
        accountsEnabled: accountsEnabled ?? this.accountsEnabled,
        feedbackEnabled: feedbackEnabled ?? this.feedbackEnabled,
        feedbackModeration: feedbackModeration ?? this.feedbackModeration,
        reviewsPublic: reviewsPublic ?? this.reviewsPublic,
        loyaltyEnabled: loyaltyEnabled ?? this.loyaltyEnabled,
        earnPer: earnPer ?? this.earnPer,
        earnPoints: earnPoints ?? this.earnPoints,
        redeemValue: redeemValue ?? this.redeemValue,
        minRedeemPoints: minRedeemPoints ?? this.minRedeemPoints,
        maxRedeemPercent: maxRedeemPercent ?? this.maxRedeemPercent,
        birthdayBonusPoints: birthdayBonusPoints ?? this.birthdayBonusPoints,
      );

  factory GrowthSettings.fromJson(Map<String, dynamic> j) => GrowthSettings(
        accountsEnabled: j.boolean('accounts_enabled'),
        feedbackEnabled: j.boolean('feedback_enabled', fallback: true),
        feedbackModeration: j.boolean('feedback_moderation', fallback: true),
        reviewsPublic: j.boolean('reviews_public', fallback: true),
        loyaltyEnabled: j.boolean('loyalty_enabled'),
        earnPer: j.number('earn_per', fallback: 100),
        earnPoints: j.integer('earn_points', fallback: 1),
        redeemValue: j.number('redeem_value', fallback: 1),
        minRedeemPoints: j.integer('min_redeem_points', fallback: 50),
        maxRedeemPercent: j.integer('max_redeem_percent', fallback: 50),
        birthdayBonusPoints: j.integer('birthday_bonus_points'),
      );

  Map<String, dynamic> toRpc() => {
        'accounts_enabled': accountsEnabled,
        'feedback_enabled': feedbackEnabled,
        'feedback_moderation': feedbackModeration,
        'reviews_public': reviewsPublic,
        'loyalty_enabled': loyaltyEnabled,
        'earn_per': earnPer,
        'earn_points': earnPoints,
        'redeem_value': redeemValue,
        'min_redeem_points': minRedeemPoints,
        'max_redeem_percent': maxRedeemPercent,
        'birthday_bonus_points': birthdayBonusPoints,
      };
}

/// A loyalty tier: a level of lifetime points with a multiplier on earning.
class LoyaltyTier {
  const LoyaltyTier({
    this.id,
    this.nameEn,
    this.nameBn,
    this.minPoints = 0,
    this.earnMultiplier = 1,
    this.perkEn,
    this.perkBn,
  });

  /// Null for a tier that is not saved yet.
  final String? id;
  final String? nameEn;
  final String? nameBn;
  final int minPoints;
  final double earnMultiplier;
  final String? perkEn;
  final String? perkBn;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Tier');

  LoyaltyTier copyWith({
    String? nameEn,
    String? nameBn,
    int? minPoints,
    double? earnMultiplier,
    String? perkEn,
    String? perkBn,
  }) =>
      LoyaltyTier(
        id: id,
        nameEn: nameEn ?? this.nameEn,
        nameBn: nameBn ?? this.nameBn,
        minPoints: minPoints ?? this.minPoints,
        earnMultiplier: earnMultiplier ?? this.earnMultiplier,
        perkEn: perkEn ?? this.perkEn,
        perkBn: perkBn ?? this.perkBn,
      );

  factory LoyaltyTier.fromJson(Map<String, dynamic> j) => LoyaltyTier(
        id: j.str('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        minPoints: j.integer('min_points'),
        earnMultiplier: j.number('earn_multiplier', fallback: 1),
        perkEn: j.str('perk_en'),
        perkBn: j.str('perk_bn'),
      );

  Map<String, dynamic> toRpc() => {
        if (id != null) 'id': id,
        'name_en': nameEn ?? '',
        'name_bn': nameBn ?? '',
        'min_points': minPoints,
        'earn_multiplier': earnMultiplier,
        'perk_en': perkEn ?? '',
        'perk_bn': perkBn ?? '',
      };
}

/// What `get_growth_settings` returns.
class GrowthConfig {
  const GrowthConfig({
    this.settings = const GrowthSettings(),
    this.tiers = const [],
    this.members = 0,
    this.pointsOutstanding = 0,
  });

  final GrowthSettings settings;
  final List<LoyaltyTier> tiers;

  /// Customers who signed in at least once.
  final int members;

  /// Points that customers hold and may still use.
  final int pointsOutstanding;

  /// Null when the answer is an error.
  static GrowthConfig? tryParse(Object? data) {
    if (data is! Map) return null;
    final map = Map<String, dynamic>.from(data);
    if (map['error'] != null) return null;
    return GrowthConfig(
      settings: GrowthSettings.fromJson(map.jsonMap('settings')),
      tiers: [for (final t in map.mapList('tiers')) LoyaltyTier.fromJson(t)],
      members: map.integer('members'),
      pointsOutstanding: map.integer('points_outstanding'),
    );
  }
}
