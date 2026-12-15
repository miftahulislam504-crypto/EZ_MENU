import 'routing_models.dart';

/// Wording, grouping and validation for the station routing screen. Pure Dart.

const List<String> routeOrderTypes = ['dine_in', 'takeaway', 'delivery'];

/// `Dine-in`, `Takeaway`, `Delivery`; null means every order type.
String routeOrderTypeLabel(String? type) {
  switch (type) {
    case 'dine_in':
      return 'Dine-in';
    case 'takeaway':
      return 'Takeaway';
    case 'delivery':
      return 'Delivery';
  }
  return 'Every order type';
}

/// `dine-in orders`, `takeaway orders`, `delivery orders`, or `every order`.
String _ordersPhrase(String? type) {
  switch (type) {
    case 'dine_in':
      return 'dine-in orders';
    case 'takeaway':
      return 'takeaway orders';
    case 'delivery':
      return 'delivery orders';
  }
  return 'every order';
}

/// Position of a rule kind in the order the database checks them (1 first).
int routeKindRank(String kind) {
  switch (kind) {
    case 'dish_order_type':
      return 1;
    case 'dish':
      return 2;
    case 'category_order_type':
      return 3;
    case 'category':
      return 4;
    case 'parent_order_type':
      return 5;
    case 'parent':
      return 6;
    case 'catch_all':
      return 7;
    case 'default':
      return 8;
  }
  return 9;
}

/// A short name for a kind of rule.
String routeKindLabel(String kind) {
  switch (kind) {
    case 'dish_order_type':
      return 'Dish and order type';
    case 'dish':
      return 'Dish';
    case 'category_order_type':
      return 'Category and order type';
    case 'category':
      return 'Category';
    case 'parent_order_type':
      return 'Parent category and order type';
    case 'parent':
      return 'Parent category';
    case 'catch_all':
      return 'Order type';
    case 'default':
      return 'Default station';
    case 'none':
      return 'No station';
  }
  return 'Rule';
}

/// One line for a rule, for example `Dish Beef burger goes to Grill`,
/// `Category Drinks goes to Bar for delivery orders` or `Delivery orders: Packing`.
String ruleSentence(RouteRule rule) {
  final station = rule.stationName;
  final suffix = rule.orderType == null ? '' : ' for ${_ordersPhrase(rule.orderType)}';
  switch (rule.kind) {
    case 'dish':
    case 'dish_order_type':
      return 'Dish ${rule.itemName} goes to $station$suffix';
    case 'category':
    case 'category_order_type':
      return 'Category ${rule.categoryName} goes to $station$suffix';
    case 'catch_all':
      return '${routeOrderTypeLabel(rule.orderType)} orders: $station';
  }
  return 'Goes to $station';
}

/// A longer explanation of what a rule does, shown under its line.
String ruleExplanation(RouteRule rule) {
  final station = rule.stationName;
  final orders = _ordersPhrase(rule.orderType);
  switch (rule.kind) {
    case 'dish':
      return 'Every order of this dish is made at $station.';
    case 'dish_order_type':
      return 'This dish is made at $station when it is part of $orders.';
    case 'category':
      return rule.fromCategorySetup
          ? 'Set in the kitchen station setup. Every dish of this category is made at $station.'
          : 'Every dish of this category is made at $station, unless a rule for the dish says otherwise.';
    case 'category_order_type':
      return 'Dishes of this category are made at $station when they are part of $orders.';
    case 'catch_all':
      return 'Dishes in $orders that match no other rule go to $station.';
  }
  return 'Goes to $station.';
}

/// What marks a rule that cannot be used right now, or null.
String? ruleWarning(RouteRule rule) {
  if (!rule.stationActive) return 'The station is turned off, so this rule is skipped.';
  if (!rule.isActive) return 'This rule is turned off.';
  return null;
}

/// The explanation of the order in which rules are checked, shown on the screen.
class PrecedenceStep {
  const PrecedenceStep({required this.rank, required this.title, required this.detail});

  final int rank;
  final String title;
  final String detail;
}

const List<PrecedenceStep> routePrecedence = [
  PrecedenceStep(
    rank: 1,
    title: 'Dish and order type',
    detail: 'A rule for this exact dish and this kind of order, such as the Beef burger for delivery orders.',
  ),
  PrecedenceStep(
    rank: 2,
    title: 'Dish',
    detail: 'A rule for this dish for every kind of order.',
  ),
  PrecedenceStep(
    rank: 3,
    title: 'Category and order type',
    detail: 'A rule for the category of the dish and this kind of order.',
  ),
  PrecedenceStep(
    rank: 4,
    title: 'Category',
    detail: 'A rule for the category of the dish, or the station chosen for the category in the kitchen station setup.',
  ),
  PrecedenceStep(
    rank: 5,
    title: 'Parent category',
    detail: 'The same checks again for the parent of the category, with the order type first.',
  ),
  PrecedenceStep(
    rank: 6,
    title: 'Order type',
    detail: 'A rule for all dishes of this kind of order that matched nothing above, such as all delivery orders.',
  ),
  PrecedenceStep(
    rank: 7,
    title: 'Default station',
    detail: 'The default station of the branch.',
  ),
  PrecedenceStep(
    rank: 8,
    title: 'No station',
    detail: 'Nothing matched. The dish has no station and shows only when all stations are shown on the kitchen board.',
  ),
];

/// The sentence under the rule list: the first rule that matches wins.
const String routePrecedenceIntro =
    'Each dish goes to the first station that matches, checking from the most specific rule to the least specific. Rules that are turned off, and stations that are turned off, are skipped.';

/// What happens to the default station, for the default station card.
String defaultStationText(StationRoutingView view) {
  final station = view.defaultStation;
  if (station == null) {
    return 'No default station. Dishes that match no rule have no station.';
  }
  if (!station.isActive) {
    return '${station.name} is the default station but it is turned off, so it is skipped.';
  }
  return 'Dishes that match no rule go to ${station.name}.';
}

/// The headline of a preview, such as `Beef burger goes to Grill`.
String previewHeadline(RoutePreview preview) {
  final station = preview.station;
  if (station == null) return '${preview.item.name} has no station';
  return '${preview.item.name} goes to ${station.name}';
}

/// Why a dish goes where it goes, in one sentence.
String previewReason(RoutePreview preview) {
  final orders = _ordersPhrase(preview.orderType);
  final category = preview.matchedCategoryName ?? preview.item.categoryName ?? 'its category';
  final setup = preview.source == 'category_setup';
  switch (preview.kind) {
    case 'dish_order_type':
      return 'A rule for this dish and $orders applies.';
    case 'dish':
      return 'A rule for this dish applies.';
    case 'category_order_type':
      return 'A rule for the category $category and $orders applies.';
    case 'category':
      return setup
          ? 'The category $category is set to this station in the kitchen station setup.'
          : 'A rule for the category $category applies.';
    case 'parent_order_type':
      return 'A rule for the parent category $category and $orders applies.';
    case 'parent':
      return setup
          ? 'The parent category $category is set to this station in the kitchen station setup.'
          : 'A rule for the parent category $category applies.';
    case 'catch_all':
      return 'No rule for the dish or its categories matched, so the rule for $orders applies.';
    case 'default':
      return 'No rule matched, so the default station of the branch is used.';
  }
  return 'No rule matched and the branch has no default station.';
}

/// The wording for a failed lookup (the `error` key of the answer).
String routingErrorText(String code) {
  switch (code) {
    case 'not_allowed':
      return 'You do not have access to station routing for this branch.';
    case 'item_not_found':
      return 'This dish was not found. It may have been deleted.';
    case 'invalid_order_type':
      return 'Choose dine-in, takeaway or delivery.';
  }
  return 'Station routing could not be loaded. Try again.';
}

// ---- grouping --------------------------------------------------------------------------------

/// The rules of one station.
class StationRuleGroup {
  const StationRuleGroup({required this.station, required this.rules, required this.isDefault});

  final RoutingStation station;
  final List<RouteRule> rules;
  final bool isDefault;

  int get ruleCount => rules.length;
}

String _ruleSortName(RouteRule rule) {
  final text = rule.itemId != null
      ? rule.itemName
      : (rule.categoryId != null ? rule.categoryName : (rule.orderType ?? ''));
  return text.toLowerCase();
}

/// Rules from the most specific kind to the least, then by name.
List<RouteRule> sortRules(Iterable<RouteRule> rules) {
  final list = rules.toList();
  list.sort((a, b) {
    final byRank = routeKindRank(a.kind).compareTo(routeKindRank(b.kind));
    if (byRank != 0) return byRank;
    return _ruleSortName(a).compareTo(_ruleSortName(b));
  });
  return list;
}

/// One group per station in the order of the stations (stations without rules
/// included, so the screen can say so), then the stations only the rules know.
/// The group of the default station is marked.
List<StationRuleGroup> groupRulesByStation(StationRoutingView view) {
  final groups = <StationRuleGroup>[];
  final known = <String>{};
  for (final station in view.stations) {
    known.add(station.id);
    groups.add(StationRuleGroup(
      station: station,
      rules: sortRules(view.rules.where((r) => r.stationId == station.id)),
      isDefault: station.id == view.defaultStationId,
    ));
  }
  final orphans = <String, List<RouteRule>>{};
  for (final rule in view.rules) {
    if (!known.contains(rule.stationId)) orphans.putIfAbsent(rule.stationId, () => <RouteRule>[]).add(rule);
  }
  orphans.forEach((id, rules) {
    final first = rules.first;
    groups.add(StationRuleGroup(
      station: RoutingStation(
        id: id,
        nameEn: first.stationNameEn,
        nameBn: first.stationNameBn,
        color: first.stationColor,
        isActive: first.stationActive,
      ),
      rules: sortRules(rules),
      isDefault: id == view.defaultStationId,
    ));
  });
  return groups;
}

/// How many rules there are in all, for the heading: `3 rules` or `No rules yet`.
String ruleCountText(int count) {
  if (count == 0) return 'No rules yet';
  return count == 1 ? '1 rule' : '$count rules';
}

// ---- pickers ---------------------------------------------------------------------------------

/// The category with its parent, such as `Food / Burgers`.
String categoryPathLabel(String? categoryId, List<RoutingCategory> categories) {
  if (categoryId == null) return '';
  RoutingCategory? find(String? id) {
    if (id == null) return null;
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  final names = <String>[];
  var current = find(categoryId);
  var guard = 0;
  while (current != null && guard < 6) {
    names.insert(0, current.name);
    current = find(current.parentId);
    guard++;
  }
  return names.join(' / ');
}

/// Dishes whose English or Bangla name contains [query] (case does not matter),
/// at most [limit] of them. An empty query lists the first dishes.
List<RoutingItem> filterRoutingItems(List<RoutingItem> items, String query, {int limit = 50}) {
  final q = query.trim().toLowerCase();
  final out = <RoutingItem>[];
  for (final item in items) {
    if (q.isEmpty ||
        (item.nameEn ?? '').toLowerCase().contains(q) ||
        (item.nameBn ?? '').toLowerCase().contains(q)) {
      out.add(item);
      if (out.length >= limit) break;
    }
  }
  return out;
}

// ---- the form --------------------------------------------------------------------------------

/// What a rule is about.
enum RouteTarget { dish, category, orderType }

String routeTargetLabel(RouteTarget target) {
  switch (target) {
    case RouteTarget.dish:
      return 'A dish';
    case RouteTarget.category:
      return 'A category';
    case RouteTarget.orderType:
      return 'An order type';
  }
}

/// The values of the rule form.
class RouteDraft {
  const RouteDraft({
    this.id,
    this.stationId,
    this.target = RouteTarget.dish,
    this.itemId,
    this.categoryId,
    this.orderType,
    this.isActive = true,
  });

  factory RouteDraft.from(RouteRule rule) => RouteDraft(
        id: rule.id,
        stationId: rule.stationId,
        target: rule.itemId != null
            ? RouteTarget.dish
            : (rule.categoryId != null ? RouteTarget.category : RouteTarget.orderType),
        itemId: rule.itemId,
        categoryId: rule.categoryId,
        orderType: rule.orderType,
        isActive: rule.isActive,
      );

  final String? id;
  final String? stationId;
  final RouteTarget target;
  final String? itemId;
  final String? categoryId;

  /// Null means every order type.
  final String? orderType;
  final bool isActive;

  bool get isNew => id == null;

  /// The dish, the category or the order type that the target selects, the other
  /// two are cleared, which is what the database expects.
  String? get effectiveItemId => target == RouteTarget.dish ? itemId : null;
  String? get effectiveCategoryId => target == RouteTarget.category ? categoryId : null;

  RouteDraft copyWith({
    String? stationId,
    RouteTarget? target,
    String? itemId,
    String? categoryId,
    String? orderType,
    bool clearOrderType = false,
    bool? isActive,
  }) {
    return RouteDraft(
      id: id,
      stationId: stationId ?? this.stationId,
      target: target ?? this.target,
      itemId: itemId ?? this.itemId,
      categoryId: categoryId ?? this.categoryId,
      orderType: clearOrderType ? null : (orderType ?? this.orderType),
      isActive: isActive ?? this.isActive,
    );
  }

  /// Field name to message. Empty when the rule can be saved. The database
  /// checks the same things again.
  Map<String, String> validate(StationRoutingView view) {
    final errors = <String, String>{};
    final station = view.stationById(stationId);
    if (stationId == null || stationId!.isEmpty) {
      errors['station'] = 'Choose the station.';
    } else if (station == null) {
      errors['station'] = 'This station does not belong to the branch.';
    } else if (!station.isActive) {
      errors['station'] = 'This station is turned off. Turn it on before sending dishes to it.';
    }
    switch (target) {
      case RouteTarget.dish:
        if (itemId == null || !view.items.any((i) => i.id == itemId)) errors['item'] = 'Choose the dish.';
      case RouteTarget.category:
        if (categoryId == null || !view.categories.any((c) => c.id == categoryId)) {
          errors['category'] = 'Choose the category.';
        }
      case RouteTarget.orderType:
        if (orderType == null) {
          errors['order_type'] =
              'Choose the order type. To cover every order type, use the default station instead.';
        }
    }
    if (orderType != null && !routeOrderTypes.contains(orderType)) {
      errors['order_type'] = 'Choose dine-in, takeaway or delivery.';
    }
    return errors;
  }

  /// The rule that already exists for the same dish or category and order type
  /// (saving replaces it), other than the rule being edited.
  RouteRule? sameTarget(List<RouteRule> rules) {
    for (final rule in rules) {
      if (!rule.isEditable || rule.id == id) continue;
      if (rule.itemId == effectiveItemId && rule.categoryId == effectiveCategoryId && rule.orderType == orderType) {
        return rule;
      }
    }
    return null;
  }

  /// A notice for the form when saving would replace another rule, or null.
  String? replaceNotice(StationRoutingView view) {
    final other = sameTarget(view.rules);
    if (other == null) return null;
    return 'A rule for this already sends it to ${other.stationName}. Saving replaces that rule.';
  }

  /// A rule for every order type of a category also replaces the setting of the
  /// same category in the kitchen station setup.
  String? setupNotice(StationRoutingView view) {
    if (target != RouteTarget.category || orderType != null || categoryId == null) return null;
    final setup = view.rules.where((r) => r.fromCategorySetup && r.categoryId == categoryId);
    if (setup.isEmpty) return null;
    return 'This category is set to ${setup.first.stationName} in the kitchen station setup. Saving replaces that setting.';
  }

  /// Parameters of `save_station_route`.
  Map<String, dynamic> rpcParams(String branchId) => <String, dynamic>{
        'p_branch_id': branchId,
        'p_station_id': stationId,
        'p_item_id': effectiveItemId,
        'p_category_id': effectiveCategoryId,
        'p_order_type': orderType,
        'p_is_active': isActive,
        'p_route_id': id,
      };
}

/// The sentence a new or edited rule will read as, shown in the form.
String draftSentence(RouteDraft draft, StationRoutingView view) {
  final station = view.stationById(draft.stationId)?.name ?? 'the station';
  final suffix = draft.orderType == null ? '' : ' for ${_ordersPhrase(draft.orderType)}';
  switch (draft.target) {
    case RouteTarget.dish:
      RoutingItem? item;
      for (final i in view.items) {
        if (i.id == draft.itemId) item = i;
      }
      return 'Dish ${item?.name ?? 'chosen below'} goes to $station$suffix';
    case RouteTarget.category:
      return 'Category ${categoryPathLabel(draft.categoryId, view.categories).isEmpty ? 'chosen below' : categoryPathLabel(draft.categoryId, view.categories)} goes to $station$suffix';
    case RouteTarget.orderType:
      return '${routeOrderTypeLabel(draft.orderType)} orders: $station';
  }
}

// ---- applying to open orders -----------------------------------------------------------------

const String applyToOpenOrdersTitle = 'Apply to open orders';

const String applyToOpenOrdersBody =
    'Lines that are still waiting in confirmed or preparing orders move to the station the rules give now. Lines already being cooked stay where they are.';

/// The toast after `reroute_open_orders`.
String rerouteResultText(RerouteResult result) {
  if (result.checked == 0) return 'There are no waiting lines in open orders.';
  if (result.changed == 0) {
    return result.checked == 1
        ? 'The waiting line is already at the right station.'
        : 'All ${result.checked} waiting lines are already at the right station.';
  }
  final lines = result.changed == 1 ? '1 waiting line' : '${result.changed} waiting lines';
  return 'Moved $lines to the station the rules give. ${result.checked} checked.';
}
