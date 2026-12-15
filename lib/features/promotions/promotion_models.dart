import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';
import '../growth/growth_format.dart';

/// What an offer does (`promotions.kind`).
enum PromoKind {
  percent('percent', 'Percent off'),
  fixed('fixed', 'Amount off'),
  bogo('bogo', 'Buy and get'),
  bundle('bundle', 'Bundle price');

  const PromoKind(this.value, this.label);

  final String value;
  final String label;

  static PromoKind parse(String? value) =>
      PromoKind.values.firstWhere((k) => k.value == value, orElse: () => PromoKind.percent);
}

/// Who an offer is for (`promotions.audience`).
enum PromoAudience {
  all('all', 'Everyone'),
  newCustomers('new_customers', 'First order only'),
  returning('returning', 'Returning guests'),
  birthdayMonth('birthday_month', 'Guests in their birthday month'),
  tier('tier', 'A loyalty tier'),
  selected('selected', 'Chosen guests');

  const PromoAudience(this.value, this.label);

  final String value;
  final String label;

  static PromoAudience parse(String? value) =>
      PromoAudience.values.firstWhere((a) => a.value == value, orElse: () => PromoAudience.all);
}

/// What the discount is worked out on (`promotions.scope`).
enum PromoScope {
  order('order', 'The whole order'),
  items('items', 'Chosen dishes'),
  categories('categories', 'Chosen categories');

  const PromoScope(this.value, this.label);

  final String value;
  final String label;

  static PromoScope parse(String? value) =>
      PromoScope.values.firstWhere((s) => s.value == value, orElse: () => PromoScope.order);
}

/// A guest an offer is limited to.
class PromoCustomer {
  const PromoCustomer({required this.id, this.name, this.phone});

  final String id;
  final String? name;
  final String? phone;

  String get label {
    final n = name?.trim() ?? '';
    if (n.isNotEmpty) return n;
    return phone ?? 'Guest';
  }
}

/// An offer or promo code as `_promotion_json` returns it.
class Promotion {
  const Promotion({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.descriptionEn,
    this.descriptionBn,
    this.code,
    this.isActive = true,
    this.kind = PromoKind.percent,
    this.scope = PromoScope.order,
    this.value,
    this.maxDiscount,
    this.minOrder = 0,
    this.buyQty,
    this.getQty,
    this.getPercent,
    this.bundleQty,
    this.bundlePrice,
    this.audience = PromoAudience.all,
    this.tierId,
    this.orderTypes = const ['dine_in', 'takeaway', 'delivery'],
    this.startsAt,
    this.endsAt,
    this.daysOfWeek = const [],
    this.timeFrom,
    this.timeTo,
    this.usageLimit,
    this.perCustomerLimit,
    this.combinable = false,
    this.includeCombos = false,
    this.itemIds = const [],
    this.categoryIds = const [],
    this.branchIds = const [],
    this.customers = const [],
    this.used = 0,
    this.discountGiven = 0,
    this.status = 'active',
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? descriptionEn;
  final String? descriptionBn;

  /// Empty for an automatic offer.
  final String? code;
  final bool isActive;
  final PromoKind kind;
  final PromoScope scope;
  final double? value;
  final double? maxDiscount;
  final double minOrder;
  final int? buyQty;
  final int? getQty;
  final int? getPercent;
  final int? bundleQty;
  final double? bundlePrice;
  final PromoAudience audience;
  final String? tierId;
  final List<String> orderTypes;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final List<int> daysOfWeek;

  /// Database times such as "12:00:00".
  final String? timeFrom;
  final String? timeTo;
  final int? usageLimit;
  final int? perCustomerLimit;
  final bool combinable;
  final bool includeCombos;
  final List<String> itemIds;
  final List<String> categoryIds;
  final List<String> branchIds;
  final List<PromoCustomer> customers;
  final int used;
  final double discountGiven;

  /// active, paused, scheduled, expired or used_up.
  final String status;

  bool get isCode => (code ?? '').isNotEmpty;

  String get name => dashboardName(nameEn, nameBn, fallback: isCode ? code! : 'Offer');

  factory Promotion.fromJson(Map<String, dynamic> j) => Promotion(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        descriptionEn: j.str('description_en'),
        descriptionBn: j.str('description_bn'),
        code: j.str('code'),
        isActive: j.boolean('is_active', fallback: true),
        kind: PromoKind.parse(j.str('kind')),
        scope: PromoScope.parse(j.str('scope')),
        value: j.numberOrNull('value'),
        maxDiscount: j.numberOrNull('max_discount'),
        minOrder: j.number('min_order'),
        buyQty: j.intOrNull('buy_qty'),
        getQty: j.intOrNull('get_qty'),
        getPercent: j.intOrNull('get_percent'),
        bundleQty: j.intOrNull('bundle_qty'),
        bundlePrice: j.numberOrNull('bundle_price'),
        audience: PromoAudience.parse(j.str('audience')),
        tierId: j.str('tier_id'),
        orderTypes: j.stringList('order_types'),
        startsAt: j.date('starts_at')?.toLocal(),
        endsAt: j.date('ends_at')?.toLocal(),
        daysOfWeek: [for (final d in (j['days_of_week'] as List? ?? const [])) if (d is num) d.toInt()],
        timeFrom: j.str('time_from'),
        timeTo: j.str('time_to'),
        usageLimit: j.intOrNull('usage_limit'),
        perCustomerLimit: j.intOrNull('per_customer_limit'),
        combinable: j.boolean('combinable'),
        includeCombos: j.boolean('include_combos'),
        itemIds: j.stringList('item_ids'),
        categoryIds: j.stringList('category_ids'),
        branchIds: j.stringList('branch_ids'),
        customers: [
          for (final c in j.mapList('customers'))
            PromoCustomer(id: c.requireStr('id'), name: c.str('name'), phone: c.str('phone')),
        ],
        used: j.integer('used'),
        discountGiven: j.number('discount_given'),
        status: j.str('status') ?? 'active',
      );

  static List<Promotion> listFrom(Object? data) {
    if (data is! List) return const [];
    return [
      for (final row in data)
        if (row is Map) Promotion.fromJson(Map<String, dynamic>.from(row)),
    ];
  }

  /// "Mon to Fri, 12:00 PM to 3:00 PM" or empty when it runs all the time.
  String get scheduleText {
    final parts = <String>[];
    if (daysOfWeek.isNotEmpty && daysOfWeek.length < 7) parts.add(daysText(daysOfWeek));
    if (timeFrom != null && timeTo != null) parts.add('${timeText(timeFrom)} to ${timeText(timeTo)}');
    return parts.join(', ');
  }
}
