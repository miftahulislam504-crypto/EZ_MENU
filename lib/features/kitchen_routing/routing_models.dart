import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// Models of the station routing screen. They read the JSON of the database
/// functions `get_station_routing`, `preview_station_route` and
/// `reroute_open_orders`, and ignore rows that do not parse.

List<T> _each<T>(List<Map<String, dynamic>> rows, T? Function(Object?) parse) {
  final out = <T>[];
  for (final row in rows) {
    final value = parse(row);
    if (value != null) out.add(value);
  }
  return out;
}

/// The error code of an answer such as `{error: not_allowed}`, or null when the
/// answer is not an error.
String? routingErrorCode(Object? raw) {
  if (raw is! Map) return null;
  final error = raw['error'];
  return error is String && error.isNotEmpty ? error : null;
}

/// The rule kinds, from the most specific to the least.
const List<String> routeKinds = [
  'dish_order_type',
  'dish',
  'category_order_type',
  'category',
  'parent_order_type',
  'parent',
  'catch_all',
  'default',
  'none',
];

/// A kitchen station of the branch.
class RoutingStation {
  const RoutingStation({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.color,
    this.sortOrder = 0,
    this.isActive = true,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? color;
  final int sortOrder;
  final bool isActive;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Station');

  static RoutingStation? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return RoutingStation(
      id: id,
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
      color: j.str('color'),
      sortOrder: j.integer('sort_order'),
      isActive: j.boolean('is_active', fallback: true),
    );
  }
}

/// One routing rule. [source] is `route` for a row of `station_routes` (it can
/// be changed here) or `category_setup` for a category chosen in the kitchen
/// station setup (shown here, changed there).
class RouteRule {
  const RouteRule({
    this.id,
    this.source = 'route',
    required this.stationId,
    this.stationNameEn,
    this.stationNameBn,
    this.stationColor,
    this.stationActive = true,
    this.itemId,
    this.itemNameEn,
    this.itemNameBn,
    this.categoryId,
    this.categoryNameEn,
    this.categoryNameBn,
    this.orderType,
    this.isActive = true,
    required this.kind,
  });

  final String? id;
  final String source;
  final String stationId;
  final String? stationNameEn;
  final String? stationNameBn;
  final String? stationColor;
  final bool stationActive;
  final String? itemId;
  final String? itemNameEn;
  final String? itemNameBn;
  final String? categoryId;
  final String? categoryNameEn;
  final String? categoryNameBn;

  /// `dine_in`, `takeaway`, `delivery` or null for every order type.
  final String? orderType;
  final bool isActive;

  /// `dish_order_type`, `dish`, `category_order_type`, `category` or `catch_all`.
  final String kind;

  bool get isEditable => source == 'route' && id != null;
  bool get fromCategorySetup => source == 'category_setup';

  String get stationName => dashboardName(stationNameEn, stationNameBn, fallback: 'Station');
  String get itemName => dashboardName(itemNameEn, itemNameBn, fallback: 'Dish');
  String get categoryName => dashboardName(categoryNameEn, categoryNameBn, fallback: 'Category');

  static RouteRule? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final stationId = j.str('station_id');
    final kind = j.str('kind');
    if (stationId == null || kind == null) return null;
    return RouteRule(
      id: j.str('id'),
      source: j.str('source') ?? 'route',
      stationId: stationId,
      stationNameEn: j.str('station_name_en'),
      stationNameBn: j.str('station_name_bn'),
      stationColor: j.str('station_color'),
      stationActive: j.boolean('station_active', fallback: true),
      itemId: j.str('item_id'),
      itemNameEn: j.str('item_name_en'),
      itemNameBn: j.str('item_name_bn'),
      categoryId: j.str('category_id'),
      categoryNameEn: j.str('category_name_en'),
      categoryNameBn: j.str('category_name_bn'),
      orderType: j.str('order_type'),
      isActive: j.boolean('is_active', fallback: true),
      kind: kind,
    );
  }
}

/// A menu category, for the pickers.
class RoutingCategory {
  const RoutingCategory({required this.id, this.parentId, this.nameEn, this.nameBn});

  final String id;
  final String? parentId;
  final String? nameEn;
  final String? nameBn;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Category');

  static RoutingCategory? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return RoutingCategory(
      id: id,
      parentId: j.str('parent_id'),
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
    );
  }
}

/// A dish, for the pickers.
class RoutingItem {
  const RoutingItem({required this.id, this.categoryId, this.nameEn, this.nameBn});

  final String id;
  final String? categoryId;
  final String? nameEn;
  final String? nameBn;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Dish');

  static RoutingItem? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return RoutingItem(
      id: id,
      categoryId: j.str('category_id'),
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
    );
  }
}

/// Everything the routing screen shows (`get_station_routing`).
class StationRoutingView {
  const StationRoutingView({
    this.branchId,
    this.defaultStationId,
    this.canManage = false,
    this.stations = const <RoutingStation>[],
    this.rules = const <RouteRule>[],
    this.categories = const <RoutingCategory>[],
    this.items = const <RoutingItem>[],
  });

  final String? branchId;
  final String? defaultStationId;
  final bool canManage;
  final List<RoutingStation> stations;
  final List<RouteRule> rules;
  final List<RoutingCategory> categories;
  final List<RoutingItem> items;

  RoutingStation? stationById(String? id) {
    if (id == null) return null;
    for (final s in stations) {
      if (s.id == id) return s;
    }
    return null;
  }

  RoutingStation? get defaultStation => stationById(defaultStationId);

  List<RoutingStation> get activeStations => stations.where((s) => s.isActive).toList();

  /// Rules that can be changed on this screen.
  List<RouteRule> get editableRules => rules.where((r) => r.isEditable).toList();

  static StationRoutingView? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    if (j['error'] != null) return null;
    return StationRoutingView(
      branchId: j.str('branch_id'),
      defaultStationId: j.str('default_station_id'),
      canManage: j.boolean('can_manage'),
      stations: _each(j.mapList('stations'), RoutingStation.tryParse),
      rules: _each(j.mapList('rules'), RouteRule.tryParse),
      categories: _each(j.mapList('categories'), RoutingCategory.tryParse),
      items: _each(j.mapList('items'), RoutingItem.tryParse),
    );
  }
}

/// The dish of a preview with its category and parent category.
class RoutePreviewItem {
  const RoutePreviewItem({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.categoryId,
    this.categoryNameEn,
    this.categoryNameBn,
    this.parentId,
    this.parentNameEn,
    this.parentNameBn,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? categoryId;
  final String? categoryNameEn;
  final String? categoryNameBn;
  final String? parentId;
  final String? parentNameEn;
  final String? parentNameBn;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Dish');
  String? get categoryName =>
      categoryId == null ? null : dashboardName(categoryNameEn, categoryNameBn, fallback: 'Category');
  String? get parentName =>
      parentId == null ? null : dashboardName(parentNameEn, parentNameBn, fallback: 'Category');

  static RoutePreviewItem? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return RoutePreviewItem(
      id: id,
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
      categoryId: j.str('category_id'),
      categoryNameEn: j.str('category_name_en'),
      categoryNameBn: j.str('category_name_bn'),
      parentId: j.str('parent_id'),
      parentNameEn: j.str('parent_name_en'),
      parentNameBn: j.str('parent_name_bn'),
    );
  }
}

/// The answer of `preview_station_route`: where a dish goes and why.
class RoutePreview {
  const RoutePreview({
    required this.item,
    this.orderType,
    this.station,
    required this.kind,
    this.source = 'none',
    this.routeId,
    this.matchedCategoryId,
    this.matchedCategoryNameEn,
    this.matchedCategoryNameBn,
  });

  final RoutePreviewItem item;

  /// The order type asked about, null for any.
  final String? orderType;

  /// Null when the dish has no station.
  final RoutingStation? station;

  /// One of [routeKinds].
  final String kind;

  /// `route`, `category_setup`, `default` or `none`.
  final String source;
  final String? routeId;
  final String? matchedCategoryId;
  final String? matchedCategoryNameEn;
  final String? matchedCategoryNameBn;

  bool get hasStation => station != null;

  String? get matchedCategoryName => matchedCategoryId == null
      ? null
      : dashboardName(matchedCategoryNameEn, matchedCategoryNameBn, fallback: 'Category');

  static RoutePreview? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    if (j['error'] != null) return null;
    final item = RoutePreviewItem.tryParse(j['item']);
    final kind = j.str('kind');
    if (item == null || kind == null) return null;
    return RoutePreview(
      item: item,
      orderType: j.str('order_type'),
      station: RoutingStation.tryParse(j['station']),
      kind: kind,
      source: j.str('source') ?? 'none',
      routeId: j.str('route_id'),
      matchedCategoryId: j.str('matched_category_id'),
      matchedCategoryNameEn: j.str('matched_category_name_en'),
      matchedCategoryNameBn: j.str('matched_category_name_bn'),
    );
  }
}

/// The answer of `reroute_open_orders`.
class RerouteResult {
  const RerouteResult({this.changed = 0, this.checked = 0});

  /// Order lines that moved to another station.
  final int changed;

  /// Waiting order lines that were looked at.
  final int checked;

  static RerouteResult? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    if (j['error'] != null) return null;
    return RerouteResult(changed: j.integer('changed'), checked: j.integer('checked'));
  }
}
