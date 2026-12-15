import '../../core/logic/money.dart';
import 'segment_models.dart';

/// Pure logic of the customer segment screens: the names of the ready-made
/// groups, plain English summaries of rules, and the draft of a segment.

/// A ready-made group of customers. The database works out who is in it from the orders.
class CustomerGroup {
  const CustomerGroup(this.key, this.label, this.description, {this.rfm = false});

  final String key;
  final String label;
  final String description;

  /// True for the RFM groups (recency, frequency, spend), which the database keys as `rfm_<name>`.
  final bool rfm;

  /// The key the database uses when a segment or campaign is based on this group.
  String get presetKey => rfm ? 'rfm_$key' : key;
}

const List<CustomerGroup> presetGroups = [
  CustomerGroup('new', 'New customers', 'Placed their first order in the last 30 days.'),
  CustomerGroup('returning', 'Returning customers', 'Have ordered two times or more.'),
  CustomerGroup('loyal', 'Loyal customers', 'Five orders or more, and the last one in the last 60 days.'),
  CustomerGroup('big_spenders', 'Big spenders', 'Among the top tenth of customers by what they spent.'),
  CustomerGroup('at_risk', 'At risk', 'Ordered three times or more, but not in the last 45 days.'),
  CustomerGroup('lapsed', 'Lapsed', 'Their last order was more than 90 days ago.'),
  CustomerGroup('birthday_month', 'Birthday this month', 'Have a birthday in the current month.'),
  CustomerGroup('never_ordered', 'Signed in, never ordered', 'Have an account but no completed order.'),
  CustomerGroup('detractors', 'Unhappy customers', 'Rate the restaurant 3 or lower on average.'),
];

const List<CustomerGroup> rfmGroups = [
  CustomerGroup('champions', 'Champions', 'Order often and ordered recently.', rfm: true),
  CustomerGroup('loyal', 'Loyal', 'Order often, but not in the last month.', rfm: true),
  CustomerGroup('potential_loyalists', 'Potential loyalists', 'Recent customers who are coming back.', rfm: true),
  CustomerGroup('new', 'New', 'One recent order so far.', rfm: true),
  CustomerGroup('at_risk', 'Slipping away', 'Used to order often, quiet for two months or more.', rfm: true),
  CustomerGroup('hibernating', 'Hibernating', 'A few orders, a long time ago.', rfm: true),
  CustomerGroup('lost', 'Lost', 'One order, a long time ago.', rfm: true),
];

/// The group for a database key such as `at_risk` or `rfm_champions`, or null.
CustomerGroup? groupForKey(String? key) {
  if (key == null) return null;
  if (key.startsWith('rfm_')) {
    final name = key.substring(4);
    for (final g in rfmGroups) {
      if (g.key == name) return g;
    }
    return null;
  }
  for (final g in presetGroups) {
    if (g.key == key) return g;
  }
  return null;
}

/// The label of a group key, or a readable version of an unknown key.
String groupLabel(String? key) {
  final group = groupForKey(key);
  if (group != null) return group.rfm ? 'RFM: ${group.label}' : group.label;
  if (key == null || key.isEmpty) return 'No group';
  final words = key.replaceAll('_', ' ');
  return words[0].toUpperCase() + words.substring(1);
}

const List<String> monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String _orderTypeName(String type) {
  switch (type) {
    case 'dine_in':
      return 'dine in';
    case 'takeaway':
      return 'takeaway';
    case 'delivery':
      return 'delivery';
  }
  return type;
}

String _plural(int n, String one, [String? many]) => n == 1 ? '$n $one' : '$n ${many ?? '${one}s'}';

String _joinNames(List<String> names) {
  if (names.isEmpty) return '';
  if (names.length == 1) return names.first;
  return '${names.sublist(0, names.length - 1).join(', ')} or ${names.last}';
}

String _num(double v) => v == v.truncateToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

/// The rules as plain English lines, one per rule, for the segment list and the
/// editor. [tierNames] and [branchNames] map ids to names; an id without a name
/// reads as "selected tiers" or "selected branches".
List<String> describeRules(
  SegmentRules rules, {
  Map<String, String> tierNames = const {},
  Map<String, String> branchNames = const {},
}) {
  final out = <String>[];
  final minO = rules.minOrders;
  final maxO = rules.maxOrders;
  if (minO != null && maxO != null) {
    out.add(minO == maxO ? 'Exactly ${_plural(minO, 'completed order')}' : 'Between $minO and $maxO completed orders');
  } else if (minO != null) {
    out.add('${_plural(minO, 'completed order')} or more');
  } else if (maxO != null) {
    out.add(maxO == 0 ? 'No completed orders' : 'At most ${_plural(maxO, 'completed order')}');
  }
  final minS = rules.minSpend;
  final maxS = rules.maxSpend;
  if (minS != null && maxS != null) {
    out.add('Spent between ${formatMoney(minS)} and ${formatMoney(maxS)} in total');
  } else if (minS != null) {
    out.add('Spent ${formatMoney(minS)} or more in total');
  } else if (maxS != null) {
    out.add('Spent ${formatMoney(maxS)} or less in total');
  }
  final within = rules.lastOrderWithinDays;
  final before = rules.lastOrderBeforeDays;
  if (within != null && before != null) {
    out.add('Last order between $within and $before days ago');
  } else if (within != null) {
    out.add('Ordered in the last ${_plural(within, 'day')}');
  } else if (before != null) {
    out.add('Last order more than ${_plural(before, 'day')} ago');
  }
  final first = rules.firstOrderWithinDays;
  if (first != null) out.add('First order in the last ${_plural(first, 'day')}');
  if (rules.neverOrdered == true) out.add('Never placed a completed order');
  if (rules.neverOrdered == false) out.add('Has placed a completed order');
  if (rules.hasAccount == true) out.add('Has signed in to an account');
  if (rules.hasAccount == false) out.add('Has never signed in');
  final pts = rules.minPoints;
  if (pts != null) out.add('$pts loyalty points or more to spend');
  if (rules.tierIds.isNotEmpty) {
    final names = [for (final id in rules.tierIds) ?tierNames[id]];
    out.add(names.isEmpty ? 'In selected loyalty tiers' : 'In the ${_joinNames(names)} tier${names.length == 1 ? '' : 's'}');
  }
  final bd = rules.birthdayInDays;
  if (bd != null) out.add(bd == 0 ? 'Has a birthday today' : 'Has a birthday in the next ${_plural(bd, 'day')}');
  final bm = rules.birthdayMonth;
  if (bm != null && bm >= 1 && bm <= 12) out.add('Has a birthday in ${monthNames[bm - 1]}');
  if (rules.branchIds.isNotEmpty) {
    final names = [for (final id in rules.branchIds) ?branchNames[id]];
    out.add(names.isEmpty ? 'Ordered at selected branches' : 'Ordered at ${_joinNames(names)}');
  }
  if (rules.orderTypes.isNotEmpty) {
    out.add('Ordered for ${_joinNames([for (final t in rules.orderTypes) _orderTypeName(t)])}');
  }
  final minR = rules.minRating;
  final maxR = rules.maxRating;
  if (minR != null && maxR != null) {
    out.add('Average rating between ${_num(minR)} and ${_num(maxR)}');
  } else if (minR != null) {
    out.add('Average rating ${_num(minR)} or higher');
  } else if (maxR != null) {
    out.add('Average rating ${_num(maxR)} or lower');
  }
  if (rules.consentedOnly) out.add('Agreed to receive offers');
  return out;
}

/// One short line for a segment: its group and rules, or what it is based on.
String segmentSummary(
  Segment s, {
  Map<String, String> tierNames = const {},
  Map<String, String> branchNames = const {},
}) {
  final parts = <String>[];
  if (s.presetKey != null) parts.add(groupLabel(s.presetKey));
  parts.addAll(describeRules(s.rules, tierNames: tierNames, branchNames: branchNames));
  return parts.isEmpty ? 'Everyone' : parts.join('. ');
}

/// "12 customers" and "9 can receive offers", for a count and its consent count.
String audienceText(int count, int consented) {
  final customers = _plural(count, 'customer');
  if (count == 0) return 'No customers';
  if (consented == count) return '$customers, all can receive offers';
  if (consented == 0) return '$customers, none agreed to receive offers';
  return '$customers, $consented can receive offers';
}

/// The share of customers who agreed to offers, as a whole percent. 0 when there are none.
int consentPercent(int count, int consented) {
  if (count <= 0) return 0;
  return ((consented * 100) / count).round().clamp(0, 100);
}

/// The text for a customer name that may be empty.
String memberName(String? name) => (name == null || name.trim().isEmpty) ? 'Customer without a name' : name.trim();

/// What the screens edit before saving a segment.
class SegmentDraft {
  const SegmentDraft({
    this.id,
    this.name = '',
    this.description = '',
    this.presetKey,
    this.rules = const SegmentRules(),
    this.isActive = true,
  });

  final String? id;
  final String name;
  final String description;
  final String? presetKey;
  final SegmentRules rules;
  final bool isActive;

  factory SegmentDraft.from(Segment s) => SegmentDraft(
        id: s.id,
        name: s.name,
        description: s.description ?? '',
        presetKey: s.presetKey,
        rules: s.rules,
        isActive: s.isActive,
      );

  SegmentDraft copyWith({
    String? name,
    String? description,
    Object? presetKey = _keep,
    SegmentRules? rules,
    bool? isActive,
  }) =>
      SegmentDraft(
        id: id,
        name: name ?? this.name,
        description: description ?? this.description,
        presetKey: identical(presetKey, _keep) ? this.presetKey : presetKey as String?,
        rules: rules ?? this.rules,
        isActive: isActive ?? this.isActive,
      );

  static const Object _keep = Object();

  /// Field name to message. Empty when the draft can be saved.
  Map<String, String> validate() {
    final problems = <String, String>{};
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      problems['name'] = 'Give the segment a name.';
    } else if (trimmed.length > 80) {
      problems['name'] = 'Use 80 characters or fewer for the name.';
    }
    if (description.trim().length > 240) problems['description'] = 'Use 240 characters or fewer for the description.';
    if (rules.isEmpty && presetKey == null) problems['rules'] = 'Add at least one rule, or start from a group.';
    final minO = rules.minOrders;
    final maxO = rules.maxOrders;
    if (minO != null && maxO != null && minO > maxO) problems['rules'] = 'The least orders cannot be more than the most orders.';
    final minS = rules.minSpend;
    final maxS = rules.maxSpend;
    if (minS != null && maxS != null && minS > maxS) problems['rules'] = 'The least spend cannot be more than the most spend.';
    final minR = rules.minRating;
    final maxR = rules.maxRating;
    if (minR != null && maxR != null && minR > maxR) problems['rules'] = 'The lowest rating cannot be more than the highest rating.';
    return problems;
  }

  /// Parameters for `save_segment`.
  Map<String, dynamic> rpcParams(String businessId) => {
        'p_business_id': businessId,
        'p_name': name.trim(),
        'p_rules': rules.toJson(),
        'p_description': description.trim().isEmpty ? null : description.trim(),
        'p_preset_key': presetKey,
        'p_segment_id': id,
        'p_is_active': isActive,
      };
}

const List<String> _shortMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "11 Dec 2026", in the time zone of the device. An empty text for null.
String formatShortDate(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  return '${local.day} ${_shortMonths[local.month - 1]} ${local.year}';
}

/// "Last order 11 Dec 2026", "No orders yet" for a member row.
String memberOrdersText(SegmentMember m) {
  if (m.orders == 0) return 'No orders yet';
  final orders = m.orders == 1 ? '1 order' : '${m.orders} orders';
  final last = m.lastOrderAt == null ? '' : '. Last order ${formatShortDate(m.lastOrderAt)}';
  return '$orders, ${formatMoney(m.spend)}$last';
}
