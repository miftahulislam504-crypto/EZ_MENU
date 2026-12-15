import '../../core/utils/json_utils.dart';

/// Phase 4 customer-side models: combos, offers, loyalty and the extra parts
/// of a quote. Everything here is plain Dart so it can be tested without the
/// Flutter SDK. Prices shown from these models are for browsing only; the
/// server's quote is always the price that counts.

// ---- combos -------------------------------------------------------------------------------

/// One choice made inside a combo: which dish was picked in which slot.
class ComboPick {
  const ComboPick({required this.slotId, required this.itemId});

  final String slotId;
  final String itemId;

  Map<String, dynamic> toRpc() => <String, dynamic>{'slot_id': slotId, 'item_id': itemId};

  static ComboPick? tryParse(Object? json) {
    if (json is! Map) return null;
    final slot = json['slot_id'];
    final item = json['item_id'];
    if (slot is! String || slot.isEmpty || item is! String || item.isEmpty) return null;
    return ComboPick(slotId: slot, itemId: item);
  }

  @override
  bool operator ==(Object other) =>
      other is ComboPick && other.slotId == slotId && other.itemId == itemId;

  @override
  int get hashCode => Object.hash(slotId, itemId);
}

/// A dish that can be picked in a combo slot.
class ComboSlotItem {
  const ComboSlotItem({
    required this.id,
    required this.itemId,
    this.quantity = 1,
    this.extraPrice = 0,
    this.optionIds = const <String>[],
    this.isDefault = false,
    this.nameEn,
    this.nameBn,
    this.price = 0,
    this.imageUrl,
    this.isAvailable = true,
  });

  final String id;
  final String itemId;
  final int quantity;
  final double extraPrice;
  final List<String> optionIds;
  final bool isDefault;
  final String? nameEn;
  final String? nameBn;
  final double price;
  final String? imageUrl;
  final bool isAvailable;

  String name({required bool bangla}) {
    final primary = bangla ? nameBn : nameEn;
    final fallback = bangla ? nameEn : nameBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    return fallback ?? '';
  }

  factory ComboSlotItem.fromJson(Map<String, dynamic> j) => ComboSlotItem(
        id: j.requireStr('id'),
        itemId: j.requireStr('item_id'),
        quantity: j.integer('quantity', fallback: 1),
        extraPrice: j.number('extra_price'),
        optionIds: j.stringList('option_ids'),
        isDefault: j.boolean('is_default'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        price: j.number('price'),
        imageUrl: j.str('image_url'),
        isAvailable: j.boolean('is_available', fallback: true),
      );
}

/// A step of a combo: "Choose a main", "Choose a drink".
class ComboSlot {
  const ComboSlot({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.minSelect = 1,
    this.maxSelect = 1,
    this.items = const <ComboSlotItem>[],
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final int minSelect;
  final int maxSelect;
  final List<ComboSlotItem> items;

  bool get required => minSelect >= 1;
  bool get single => maxSelect <= 1;

  String name({required bool bangla}) {
    final primary = bangla ? nameBn : nameEn;
    final fallback = bangla ? nameEn : nameBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    return fallback ?? '';
  }

  List<ComboSlotItem> get availableItems => [
        for (final i in items)
          if (i.isAvailable) i,
      ];

  ComboSlotItem? itemById(String itemId) {
    for (final i in items) {
      if (i.itemId == itemId) return i;
    }
    return null;
  }

  factory ComboSlot.fromJson(Map<String, dynamic> j) => ComboSlot(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        minSelect: j.integer('min_select', fallback: 1),
        maxSelect: j.integer('max_select', fallback: 1),
        items: [for (final i in j.mapList('items')) ComboSlotItem.fromJson(i)],
      );
}

/// Why a set of picks is not complete yet.
enum ComboPickProblem { none, tooFew, tooMany, unavailable, unknown }

class ComboPickCheck {
  const ComboPickCheck(this.problem, {this.slotId});

  final ComboPickProblem problem;
  final String? slotId;

  bool get ok => problem == ComboPickProblem.none;
}

/// A combo or bundle a customer can order ("Burger set", "Family bundle").
class PublicCombo {
  const PublicCombo({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.descriptionEn,
    this.descriptionBn,
    this.imageUrl,
    this.kind = 'fixed',
    this.price = 0,
    this.listPrice = 0,
    this.serves,
    this.slots = const <ComboSlot>[],
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? descriptionEn;
  final String? descriptionBn;
  final String? imageUrl;
  final String kind;
  final double price;
  final double listPrice;
  final int? serves;
  final List<ComboSlot> slots;

  String name({required bool bangla}) {
    final primary = bangla ? nameBn : nameEn;
    final fallback = bangla ? nameEn : nameBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    return fallback ?? '';
  }

  String? description({required bool bangla}) {
    final primary = bangla ? descriptionBn : descriptionEn;
    final fallback = bangla ? descriptionEn : descriptionBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    if (fallback != null && fallback.trim().isNotEmpty) return fallback;
    return null;
  }

  /// What the customer saves compared with ordering the usual choices one by one.
  double get saving => listPrice > price ? listPrice - price : 0;

  bool get hasSaving => saving > 0.004;

  ComboSlot? slotById(String id) {
    for (final s in slots) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// A combo with a required slot that has no dish on sale cannot be ordered.
  bool get orderable {
    if (slots.isEmpty) return false;
    for (final s in slots) {
      if (s.required && s.availableItems.length < s.minSelect) return false;
    }
    return true;
  }

  /// True when the customer has nothing to choose (every slot has one fixed
  /// dish), so the combo can go straight into the cart.
  bool get needsNoChoice {
    for (final s in slots) {
      if (s.items.length != s.minSelect || s.minSelect != s.maxSelect) return false;
    }
    return true;
  }

  /// The starting picks: default dishes first, then the first dish on sale, up
  /// to each slot's minimum.
  List<ComboPick> get defaultPicks {
    final picks = <ComboPick>[];
    for (final s in slots) {
      final pool = s.availableItems;
      final chosen = <ComboSlotItem>[
        for (final i in pool)
          if (i.isDefault) i,
      ];
      for (final i in pool) {
        if (chosen.length >= s.minSelect) break;
        if (!chosen.contains(i)) chosen.add(i);
      }
      final limit = s.maxSelect < 1 ? 1 : s.maxSelect;
      for (final i in chosen.take(limit)) {
        picks.add(ComboPick(slotId: s.id, itemId: i.itemId));
      }
    }
    return picks;
  }

  /// Price of one combo with these picks: the combo price plus the extras of
  /// the dishes chosen. The server recalculates the real figure.
  double priceWith(List<ComboPick> picks) {
    var total = price;
    for (final p in picks) {
      final slot = slotById(p.slotId);
      final item = slot?.itemById(p.itemId);
      if (item != null) total += item.extraPrice;
    }
    return total;
  }

  List<ComboPick> picksFor(String slotId, List<ComboPick> picks) => [
        for (final p in picks)
          if (p.slotId == slotId) p,
      ];

  /// Checks [picks] against the slot rules. The first problem found is returned.
  ComboPickCheck check(List<ComboPick> picks) {
    for (final p in picks) {
      final slot = slotById(p.slotId);
      final item = slot?.itemById(p.itemId);
      if (slot == null || item == null) return ComboPickCheck(ComboPickProblem.unknown, slotId: p.slotId);
      if (!item.isAvailable) return ComboPickCheck(ComboPickProblem.unavailable, slotId: slot.id);
    }
    for (final s in slots) {
      final n = picksFor(s.id, picks).length;
      if (n < s.minSelect) return ComboPickCheck(ComboPickProblem.tooFew, slotId: s.id);
      if (n > s.maxSelect) return ComboPickCheck(ComboPickProblem.tooMany, slotId: s.id);
    }
    return const ComboPickCheck(ComboPickProblem.none);
  }

  /// Toggles a dish in a slot. A single-choice slot swaps the dish; a
  /// multi-choice slot adds or removes it and stops at the slot's maximum.
  List<ComboPick> togglePick(List<ComboPick> picks, String slotId, String itemId) {
    final slot = slotById(slotId);
    if (slot == null) return picks;
    final mine = picksFor(slotId, picks);
    final others = [
      for (final p in picks)
        if (p.slotId != slotId) p,
    ];
    final existing = ComboPick(slotId: slotId, itemId: itemId);
    if (mine.contains(existing)) {
      // A required single slot always keeps one dish chosen.
      if (slot.single && slot.required) return picks;
      return <ComboPick>[...others, ...mine.where((p) => p != existing)];
    }
    if (slot.single) return <ComboPick>[...others, existing];
    if (mine.length >= slot.maxSelect) return picks;
    return <ComboPick>[...others, ...mine, existing];
  }

  factory PublicCombo.fromJson(Map<String, dynamic> j) => PublicCombo(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        descriptionEn: j.str('description_en'),
        descriptionBn: j.str('description_bn'),
        imageUrl: j.str('image_url'),
        kind: j.str('kind') ?? 'fixed',
        price: j.number('price'),
        listPrice: j.number('list_price'),
        serves: j.intOrNull('serves'),
        slots: [for (final s in j.mapList('slots')) ComboSlot.fromJson(s)],
      );

  static List<PublicCombo> listFrom(Object? data) {
    if (data is! List) return const <PublicCombo>[];
    final out = <PublicCombo>[];
    for (final e in data) {
      if (e is Map) {
        final combo = PublicCombo.fromJson(Map<String, dynamic>.from(e));
        if (combo.id.isNotEmpty) out.add(combo);
      }
    }
    return out;
  }
}

/// The combo part of an order line (a dish that came from a combo).
class ComboLineMeta {
  const ComboLineMeta({
    required this.comboId,
    this.instance = 1,
    this.nameEn,
    this.nameBn,
    this.quantity = 1,
    this.slotId,
    this.slotItemId,
  });

  final String comboId;
  final int instance;
  final String? nameEn;
  final String? nameBn;
  final int quantity;
  final String? slotId;
  final String? slotItemId;

  String name({required bool bangla}) {
    final primary = bangla ? nameBn : nameEn;
    final fallback = bangla ? nameEn : nameBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    return fallback ?? '';
  }

  static ComboLineMeta? tryParse(Object? json) {
    if (json is! Map) return null;
    final m = Map<String, dynamic>.from(json);
    final id = m.str('combo_id');
    if (id == null || id.isEmpty) return null;
    return ComboLineMeta(
      comboId: id,
      instance: m.integer('instance', fallback: 1),
      nameEn: m.str('name_en'),
      nameBn: m.str('name_bn'),
      quantity: m.integer('quantity', fallback: 1),
      slotId: m.str('slot_id'),
      slotItemId: m.str('slot_item_id'),
    );
  }
}

// ---- offers and loyalty ---------------------------------------------------------------------

/// An offer that applies by itself ("20% off lunch"). Codes are never listed.
class PublicOffer {
  const PublicOffer({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.descriptionEn,
    this.descriptionBn,
    this.kind = 'percent',
    this.value = 0,
    this.minOrder = 0,
    this.audience = 'all',
    this.orderTypes = const <String>[],
    this.endsAt,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? descriptionEn;
  final String? descriptionBn;
  final String kind;
  final double value;
  final double minOrder;
  final String audience;
  final List<String> orderTypes;
  final DateTime? endsAt;

  String name({required bool bangla}) {
    final primary = bangla ? nameBn : nameEn;
    final fallback = bangla ? nameEn : nameBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    return fallback ?? '';
  }

  String? description({required bool bangla}) {
    final primary = bangla ? descriptionBn : descriptionEn;
    final fallback = bangla ? descriptionEn : descriptionBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    if (fallback != null && fallback.trim().isNotEmpty) return fallback;
    return null;
  }

  /// The offers that need a signed-in customer (birthday, tier, chosen guests).
  bool get needsAccount => audience != 'all' && audience != 'new_customers' && audience != 'returning';

  factory PublicOffer.fromJson(Map<String, dynamic> j) => PublicOffer(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        descriptionEn: j.str('description_en'),
        descriptionBn: j.str('description_bn'),
        kind: j.str('kind') ?? 'percent',
        value: j.number('value'),
        minOrder: j.number('min_order'),
        audience: j.str('audience') ?? 'all',
        orderTypes: j.stringList('order_types'),
        endsAt: j.date('ends_at'),
      );
}

class LoyaltyTierInfo {
  const LoyaltyTierInfo({
    this.nameEn,
    this.nameBn,
    this.minPoints = 0,
    this.earnMultiplier = 1,
    this.perkEn,
    this.perkBn,
  });

  final String? nameEn;
  final String? nameBn;
  final int minPoints;
  final double earnMultiplier;
  final String? perkEn;
  final String? perkBn;

  String name({required bool bangla}) => (bangla ? nameBn : nameEn) ?? nameEn ?? nameBn ?? '';

  String? perk({required bool bangla}) {
    final primary = bangla ? perkBn : perkEn;
    final fallback = bangla ? perkEn : perkBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    if (fallback != null && fallback.trim().isNotEmpty) return fallback;
    return null;
  }

  factory LoyaltyTierInfo.fromJson(Map<String, dynamic> j) => LoyaltyTierInfo(
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        minPoints: j.integer('min_points'),
        earnMultiplier: j.number('earn_multiplier', fallback: 1),
        perkEn: j.str('perk_en'),
        perkBn: j.str('perk_bn'),
      );
}

/// How a restaurant's points work, as customers see it.
class LoyaltyRules {
  const LoyaltyRules({
    this.enabled = false,
    this.earnPer = 100,
    this.earnPoints = 1,
    this.redeemValue = 1,
    this.minRedeemPoints = 0,
    this.maxRedeemPercent = 100,
    this.birthdayBonusPoints = 0,
    this.tiers = const <LoyaltyTierInfo>[],
  });

  final bool enabled;
  final double earnPer;
  final double earnPoints;
  final double redeemValue;
  final int minRedeemPoints;
  final int maxRedeemPercent;
  final int birthdayBonusPoints;
  final List<LoyaltyTierInfo> tiers;

  /// "Earn 1 point for every 100 spent" in plain words.
  String earnText({required bool bangla, String currency = 'BDT'}) {
    final per = earnPer == earnPer.roundToDouble() ? earnPer.round().toString() : earnPer.toString();
    final pts = earnPoints == earnPoints.roundToDouble() ? earnPoints.round().toString() : earnPoints.toString();
    if (bangla) {
      return 'প্রতি $per টাকায় $pts পয়েন্ট';
    }
    return '$pts ${earnPoints == 1 ? 'point' : 'points'} for every $per $currency spent';
  }

  factory LoyaltyRules.fromJson(Map<String, dynamic> j) => LoyaltyRules(
        enabled: j.boolean('enabled'),
        earnPer: j.number('earn_per', fallback: 100),
        earnPoints: j.number('earn_points', fallback: 1),
        redeemValue: j.number('redeem_value', fallback: 1),
        minRedeemPoints: j.integer('min_redeem_points'),
        maxRedeemPercent: j.integer('max_redeem_percent', fallback: 100),
        birthdayBonusPoints: j.integer('birthday_bonus_points'),
        tiers: [for (final t in j.mapList('tiers')) LoyaltyTierInfo.fromJson(t)],
      );
}

class RatingSummary {
  const RatingSummary({this.average = 0, this.count = 0});

  final double average;
  final int count;

  bool get hasAny => count > 0 && average > 0;

  static RatingSummary? tryParse(Object? json) {
    if (json is! Map) return null;
    final m = Map<String, dynamic>.from(json);
    final summary = RatingSummary(average: m.number('average'), count: m.integer('count'));
    return summary.hasAny ? summary : null;
  }
}

/// What a restaurant has switched on for customers (`get_growth_options`).
class GrowthOptions {
  const GrowthOptions({
    this.businessId,
    this.accountsEnabled = false,
    this.feedbackEnabled = false,
    this.loyalty = const LoyaltyRules(),
    this.offers = const <PublicOffer>[],
    this.rating,
  });

  static const GrowthOptions none = GrowthOptions();

  final String? businessId;
  final bool accountsEnabled;
  final bool feedbackEnabled;
  final LoyaltyRules loyalty;
  final List<PublicOffer> offers;
  final RatingSummary? rating;

  bool get hasOffers => offers.isNotEmpty;

  factory GrowthOptions.fromJson(Map<String, dynamic> j) => GrowthOptions(
        businessId: j.str('business_id'),
        accountsEnabled: j.boolean('accounts_enabled'),
        feedbackEnabled: j.boolean('feedback_enabled'),
        loyalty: LoyaltyRules.fromJson(j.jsonMap('loyalty')),
        offers: [for (final o in j.mapList('offers')) PublicOffer.fromJson(o)],
        rating: RatingSummary.tryParse(j['rating']),
      );

  static GrowthOptions tryParse(Object? json) {
    if (json is! Map) return none;
    return GrowthOptions.fromJson(Map<String, dynamic>.from(json));
  }
}

// ---- the extra parts of a quote ---------------------------------------------------------------

/// An offer the server applied to a quote.
class QuotePromotion {
  const QuotePromotion({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.code,
    this.kind,
    this.amount = 0,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? code;
  final String? kind;
  final double amount;

  String name({required bool bangla}) {
    final primary = bangla ? nameBn : nameEn;
    final fallback = bangla ? nameEn : nameBn;
    if (primary != null && primary.trim().isNotEmpty) return primary;
    return fallback ?? '';
  }

  factory QuotePromotion.fromJson(Map<String, dynamic> j) => QuotePromotion(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        code: j.str('code'),
        kind: j.str('kind'),
        amount: j.number('amount'),
      );
}

/// The points part of a quote (`quote.loyalty`).
class QuoteLoyalty {
  const QuoteLoyalty({
    this.enabled = false,
    this.signedIn = false,
    this.balance = 0,
    this.lifetime = 0,
    this.tierNameEn,
    this.tierNameBn,
    this.multiplier = 1,
    this.redeemValue = 1,
    this.minPoints = 0,
    this.maxPoints = 0,
    this.pointsUsed = 0,
    this.discount = 0,
    this.earnEstimate = 0,
    this.status,
  });

  static const QuoteLoyalty off = QuoteLoyalty();

  final bool enabled;
  final bool signedIn;
  final int balance;
  final int lifetime;
  final String? tierNameEn;
  final String? tierNameBn;
  final double multiplier;
  final double redeemValue;
  final int minPoints;
  final int maxPoints;
  final int pointsUsed;
  final double discount;
  final int earnEstimate;
  final String? status;

  String? tierName({required bool bangla}) => (bangla ? tierNameBn : tierNameEn) ?? tierNameEn ?? tierNameBn;

  /// The customer can spend points on this order.
  bool get canRedeem => enabled && signedIn && balance >= minPoints && maxPoints > 0 && maxPoints >= minPoints;

  /// The most points that can be used now (never more than the balance).
  int get usableMax => maxPoints < balance ? maxPoints : balance;

  factory QuoteLoyalty.fromJson(Map<String, dynamic> j) => QuoteLoyalty(
        enabled: j.boolean('enabled'),
        signedIn: j.boolean('signed_in'),
        balance: j.integer('balance'),
        lifetime: j.integer('lifetime'),
        tierNameEn: j.str('tier_name_en'),
        tierNameBn: j.str('tier_name_bn'),
        multiplier: j.number('multiplier', fallback: 1),
        redeemValue: j.number('redeem_value', fallback: 1),
        minPoints: j.integer('min_points'),
        maxPoints: j.integer('max_points'),
        pointsUsed: j.integer('points_used'),
        discount: j.number('discount'),
        earnEstimate: j.integer('earn_estimate'),
        status: j.str('status'),
      );

  static QuoteLoyalty tryParse(Object? json) {
    if (json is! Map) return off;
    return QuoteLoyalty.fromJson(Map<String, dynamic>.from(json));
  }
}

// ---- feedback on an order -----------------------------------------------------------------------

/// A review a guest sent for an order.
class OrderReview {
  const OrderReview({
    this.rating = 0,
    this.foodRating,
    this.serviceRating,
    this.comment,
    this.status,
    this.reply,
  });

  final int rating;
  final int? foodRating;
  final int? serviceRating;
  final String? comment;

  /// pending, published or hidden.
  final String? status;
  final String? reply;

  bool get hasReply => reply != null && reply!.trim().isNotEmpty;

  static OrderReview? tryParse(Object? json) {
    if (json is! Map) return null;
    final m = Map<String, dynamic>.from(json);
    final rating = m.integer('rating');
    if (rating < 1) return null;
    return OrderReview(
      rating: rating,
      foodRating: m.intOrNull('food_rating'),
      serviceRating: m.intOrNull('service_rating'),
      comment: m.str('comment'),
      status: m.str('status'),
      reply: m.str('reply'),
    );
  }
}

/// What the order page needs to offer a review or a complaint.
class OrderFeedbackState {
  const OrderFeedbackState({
    this.enabled = false,
    this.canReview = false,
    this.canComplain = false,
    this.review,
    this.openComplaint = false,
  });

  static const OrderFeedbackState off = OrderFeedbackState();

  final bool enabled;
  final bool canReview;
  final bool canComplain;
  final OrderReview? review;
  final bool openComplaint;

  factory OrderFeedbackState.fromJson(Map<String, dynamic> j) => OrderFeedbackState(
        enabled: j.boolean('enabled'),
        canReview: j.boolean('can_review'),
        canComplain: j.boolean('can_complain'),
        review: OrderReview.tryParse(j['review']),
        openComplaint: j.boolean('open_complaint'),
      );

  static OrderFeedbackState tryParse(Object? json) {
    if (json is! Map) return off;
    return OrderFeedbackState.fromJson(Map<String, dynamic>.from(json));
  }
}
