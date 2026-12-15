import 'dart:math';

import '../growth/growth_format.dart';
import 'promotion_models.dart';

final RegExp _codePattern = RegExp(r'^[A-Z0-9][A-Z0-9_-]{2,23}$');

/// A promo code the way the database stores it: trimmed and upper case.
String cleanCode(String raw) => raw.trim().toUpperCase();

/// Whether [raw] is a code the database accepts.
bool isValidCode(String raw) => _codePattern.hasMatch(cleanCode(raw));

/// A readable random code such as "SAVE7K2P". [random] is injectable for tests.
String generateCode({Random? random, String prefix = 'SAVE'}) {
  const letters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  final r = random ?? Random.secure();
  return prefix + String.fromCharCodes([for (var i = 0; i < 4; i++) letters.codeUnitAt(r.nextInt(letters.length))]);
}

/// The status line of an offer in words and a tone name (`success`, `warning`,
/// `neutral`, `danger`, `info`).
({String label, String tone}) statusInfo(String status) {
  switch (status) {
    case 'active':
      return (label: 'Active', tone: 'success');
    case 'scheduled':
      return (label: 'Scheduled', tone: 'info');
    case 'expired':
      return (label: 'Ended', tone: 'neutral');
    case 'used_up':
      return (label: 'Used up', tone: 'warning');
    case 'paused':
      return (label: 'Paused', tone: 'neutral');
    default:
      return (label: humanize(status), tone: 'neutral');
  }
}

/// The tab of the offers list.
enum OfferFilter { all, automatic, codes }

/// Offers that match the tab and the search words (name or code).
List<Promotion> filterPromotions(List<Promotion> all, OfferFilter filter, String search) {
  final q = search.trim().toLowerCase();
  return [
    for (final p in all)
      if ((filter == OfferFilter.all || (filter == OfferFilter.codes) == p.isCode) &&
          (q.isEmpty ||
              (p.nameEn ?? '').toLowerCase().contains(q) ||
              (p.nameBn ?? '').toLowerCase().contains(q) ||
              (p.code ?? '').toLowerCase().contains(q)))
        p,
  ];
}

const List<String> orderTypeKeys = ['dine_in', 'takeaway', 'delivery'];

String orderTypeName(String key) {
  switch (key) {
    case 'dine_in':
      return 'Dine-in';
    case 'takeaway':
      return 'Takeaway';
    case 'delivery':
      return 'Delivery';
    default:
      return humanize(key);
  }
}

/// The form state of the offer editor. Number fields stay text until saving so
/// the person can type freely; [validateOffer] and [OfferDraft.toRpc] read them.
class OfferDraft {
  OfferDraft();

  factory OfferDraft.from(Promotion p) {
    String numText(num? n) => n == null ? '' : (n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toString());
    return OfferDraft()
      ..id = p.id
      ..nameEn = p.nameEn ?? ''
      ..nameBn = p.nameBn ?? ''
      ..descriptionEn = p.descriptionEn ?? ''
      ..descriptionBn = p.descriptionBn ?? ''
      ..isCode = p.isCode
      ..code = p.code ?? ''
      ..isActive = p.isActive
      ..kind = p.kind
      ..scope = p.scope
      ..value = numText(p.value)
      ..maxDiscount = numText(p.maxDiscount)
      ..minOrder = p.minOrder == 0 ? '' : numText(p.minOrder)
      ..buyQty = numText(p.buyQty)
      ..getQty = numText(p.getQty)
      ..getPercent = numText(p.getPercent)
      ..bundleQty = numText(p.bundleQty)
      ..bundlePrice = numText(p.bundlePrice)
      ..audience = p.audience
      ..tierId = p.tierId
      ..orderTypes = {...p.orderTypes}
      ..startsAt = p.startsAt
      ..endsAt = p.endsAt
      ..days = {...p.daysOfWeek}
      ..timeFrom = hhmmOf(p.timeFrom)
      ..timeTo = hhmmOf(p.timeTo)
      ..usageLimit = numText(p.usageLimit)
      ..perCustomerLimit = numText(p.perCustomerLimit)
      ..combinable = p.combinable
      ..includeCombos = p.includeCombos
      ..itemIds = {...p.itemIds}
      ..categoryIds = {...p.categoryIds}
      ..branchIds = {...p.branchIds}
      ..customers = [...p.customers];
  }

  String? id;
  String nameEn = '';
  String nameBn = '';
  String descriptionEn = '';
  String descriptionBn = '';
  bool isCode = false;
  String code = '';
  bool isActive = true;
  PromoKind kind = PromoKind.percent;
  PromoScope scope = PromoScope.order;
  String value = '';
  String maxDiscount = '';
  String minOrder = '';
  String buyQty = '';
  String getQty = '';
  String getPercent = '';
  String bundleQty = '';
  String bundlePrice = '';
  PromoAudience audience = PromoAudience.all;
  String? tierId;
  Set<String> orderTypes = {...orderTypeKeys};
  DateTime? startsAt;
  DateTime? endsAt;
  Set<int> days = {};
  String? timeFrom;
  String? timeTo;
  String usageLimit = '';
  String perCustomerLimit = '';
  bool combinable = false;
  bool includeCombos = false;
  Set<String> itemIds = {};
  Set<String> categoryIds = {};
  Set<String> branchIds = {};
  List<PromoCustomer> customers = [];

  bool get isNew => id == null;

  /// Bundles and buy-and-get offers always work on dishes, never the order.
  bool get needsTargets => kind == PromoKind.bogo || kind == PromoKind.bundle;

  /// Picks a kind and moves the scope to one that fits it.
  void setKind(PromoKind next) {
    kind = next;
    if (needsTargets && scope == PromoScope.order) scope = PromoScope.items;
  }

  /// The payload for `save_promotion`.
  Map<String, dynamic> toRpc() {
    double? d(String s) => double.tryParse(s.trim());
    int? i(String s) => int.tryParse(s.trim());
    final percentLike = kind == PromoKind.percent || kind == PromoKind.fixed;
    final targetsScope = needsTargets && scope == PromoScope.order ? PromoScope.items : scope;
    return {
      'name_en': nameEn.trim(),
      'name_bn': nameBn.trim(),
      'description_en': descriptionEn.trim(),
      'description_bn': descriptionBn.trim(),
      'code': isCode ? cleanCode(code) : null,
      'is_active': isActive,
      'kind': kind.value,
      'scope': targetsScope.value,
      'value': percentLike ? d(value) : null,
      'max_discount': kind == PromoKind.percent ? d(maxDiscount) : null,
      'min_order': d(minOrder) ?? 0,
      'buy_qty': kind == PromoKind.bogo ? i(buyQty) : null,
      'get_qty': kind == PromoKind.bogo ? i(getQty) : null,
      'get_percent': kind == PromoKind.bogo ? i(getPercent) : null,
      'bundle_qty': kind == PromoKind.bundle ? i(bundleQty) : null,
      'bundle_price': kind == PromoKind.bundle ? d(bundlePrice) : null,
      'audience': audience.value,
      'tier_id': audience == PromoAudience.tier ? tierId : null,
      'order_types': [for (final t in orderTypeKeys) if (orderTypes.contains(t)) t],
      'starts_at': startsAt?.toUtc().toIso8601String(),
      'ends_at': endsAt?.toUtc().toIso8601String(),
      'days_of_week': ([...days]..sort()),
      'time_from': timeFrom,
      'time_to': timeTo,
      'usage_limit': i(usageLimit),
      'per_customer_limit': i(perCustomerLimit),
      'combinable': combinable,
      'include_combos': includeCombos,
      'item_ids': targetsScope == PromoScope.items ? [...itemIds] : <String>[],
      'category_ids': targetsScope == PromoScope.categories ? [...categoryIds] : <String>[],
      'branch_ids': [...branchIds],
      'customer_ids': audience == PromoAudience.selected ? [for (final c in customers) c.id] : <String>[],
    };
  }
}

/// What is wrong with the form, or null when it can be saved. The wording
/// follows the database so a refusal on the server reads the same.
String? validateOffer(OfferDraft d) {
  if (d.nameEn.trim().isEmpty && d.nameBn.trim().isEmpty) return 'Give the offer a name.';
  if (d.isCode) {
    if (d.code.trim().isEmpty) return 'Enter the promo code, or make this an automatic offer.';
    if (!isValidCode(d.code)) return 'A code has 3 to 24 letters, numbers, dashes or underscores.';
  }
  double? n(String s) => double.tryParse(s.trim());
  int? i(String s) => int.tryParse(s.trim());
  switch (d.kind) {
    case PromoKind.percent:
      final v = n(d.value);
      if (v == null || v < 1 || v > 100) return 'A percentage must be between 1 and 100.';
      if (d.maxDiscount.trim().isNotEmpty && (n(d.maxDiscount) ?? 0) <= 0) return 'The most to take off must be more than 0.';
    case PromoKind.fixed:
      final v = n(d.value);
      if (v == null || v <= 0) return 'Enter the amount to take off.';
    case PromoKind.bogo:
      final buy = i(d.buyQty);
      final get = i(d.getQty);
      final pct = i(d.getPercent);
      if (buy == null || buy < 1 || buy > 20 || get == null || get < 1 || get > 20) {
        return 'Enter how many to buy and how many to get, from 1 to 20.';
      }
      if (pct == null || pct < 1 || pct > 100) return 'The discount on the free dishes must be between 1 and 100 percent.';
    case PromoKind.bundle:
      final q = i(d.bundleQty);
      final price = n(d.bundlePrice);
      if (q == null || q < 2 || q > 20) return 'A bundle is 2 to 20 dishes.';
      if (price == null || price < 0) return 'Enter the bundle price.';
  }
  final min = d.minOrder.trim();
  if (min.isNotEmpty && (n(min) == null || n(min)! < 0)) return 'The minimum order must be 0 or more.';
  final needsDishes = d.needsTargets ? (d.scope == PromoScope.categories ? PromoScope.categories : PromoScope.items) : d.scope;
  if (needsDishes == PromoScope.items && d.itemIds.isEmpty) return 'Choose the dishes this offer applies to.';
  if (needsDishes == PromoScope.categories && d.categoryIds.isEmpty) return 'Choose the categories this offer applies to.';
  if (d.audience == PromoAudience.tier && d.tierId == null) return 'Choose the loyalty tier.';
  if (d.audience == PromoAudience.selected && d.customers.isEmpty) return 'Choose the guests this offer is for.';
  if (d.orderTypes.isEmpty) return 'Choose at least one order type.';
  if (d.startsAt != null && d.endsAt != null && !d.endsAt!.isAfter(d.startsAt!)) {
    return 'The end of the offer must be after its start.';
  }
  if ((d.timeFrom == null) != (d.timeTo == null)) return 'Set both the start and the end of the time window.';
  for (final s in [d.usageLimit, d.perCustomerLimit]) {
    if (s.trim().isNotEmpty && ((i(s) ?? 0) < 1)) return 'A limit must be 1 or more, or left empty.';
  }
  return null;
}

/// One plain paragraph that says what the offer does, as the form stands.
String offerSummary(OfferDraft d, String Function(num) money, {Map<String, String> tierNames = const {}}) {
  final parts = <String>[];
  final target = switch (d.scope) {
    PromoScope.order => 'the whole order',
    PromoScope.items => d.itemIds.isEmpty ? 'chosen dishes' : plural(d.itemIds.length, 'chosen dish', 'chosen dishes'),
    PromoScope.categories =>
      d.categoryIds.isEmpty ? 'chosen categories' : plural(d.categoryIds.length, 'chosen category', 'chosen categories'),
  };
  switch (d.kind) {
    case PromoKind.percent:
      final v = d.value.trim();
      final cap = double.tryParse(d.maxDiscount.trim());
      parts.add('Takes ${v.isEmpty ? 'some' : v} percent off $target${cap != null && cap > 0 ? ', up to ${money(cap)} off' : ''}.');
    case PromoKind.fixed:
      final v = double.tryParse(d.value.trim());
      parts.add('Takes ${v == null ? 'an amount' : money(v)} off $target.');
    case PromoKind.bogo:
      final pct = d.getPercent.trim();
      parts.add(
        'Buy ${d.buyQty.trim().isEmpty ? '?' : d.buyQty.trim()} and get ${d.getQty.trim().isEmpty ? '?' : d.getQty.trim()} '
        '${pct == '100' ? 'free' : '$pct percent off'} on ${d.scope == PromoScope.categories ? 'chosen categories' : 'chosen dishes'}.',
      );
    case PromoKind.bundle:
      final price = double.tryParse(d.bundlePrice.trim());
      parts.add('Every ${d.bundleQty.trim().isEmpty ? '?' : d.bundleQty.trim()} dishes together cost ${price == null ? 'a set price' : money(price)}.');
  }
  final min = double.tryParse(d.minOrder.trim());
  if (min != null && min > 0) parts.add('Needs an order of ${money(min)} or more.');
  parts.add(d.isCode ? 'Guests enter the code ${d.code.trim().isEmpty ? '' : cleanCode(d.code)}.'.replaceAll(' .', '.') : 'Applies by itself.');
  parts.add(switch (d.audience) {
    PromoAudience.tier => 'For ${tierNames[d.tierId] ?? 'one loyalty tier'}.',
    PromoAudience.selected => 'For ${plural(d.customers.length, 'chosen guest')}.',
    _ => 'For ${d.audience.label.toLowerCase()}.',
  });
  final types = [for (final t in orderTypeKeys) if (d.orderTypes.contains(t)) orderTypeName(t)];
  if (types.length < 3 && types.isNotEmpty) parts.add('${types.join(' and ')} orders only.');
  final sched = <String>[];
  if (d.days.isNotEmpty && d.days.length < 7) sched.add(daysText([...d.days]));
  if (d.timeFrom != null && d.timeTo != null) sched.add('${timeText(d.timeFrom)} to ${timeText(d.timeTo)}');
  if (sched.isNotEmpty) parts.add('${sched.join(', ')}.');
  if (d.startsAt != null && d.endsAt != null) {
    parts.add('From ${shortDate(d.startsAt!)} to ${shortDate(d.endsAt!)}.');
  } else if (d.startsAt != null) {
    parts.add('From ${shortDate(d.startsAt!)}.');
  } else if (d.endsAt != null) {
    parts.add('Until ${shortDate(d.endsAt!)}.');
  }
  final limits = <String>[];
  if (d.usageLimit.trim().isNotEmpty) limits.add('${d.usageLimit.trim()} uses in all');
  if (d.perCustomerLimit.trim().isNotEmpty) limits.add('${d.perCustomerLimit.trim()} per guest');
  if (limits.isNotEmpty) parts.add('Limit: ${limits.join(', ')}.');
  return parts.join(' ');
}
