import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';
import '../reports/report_models.dart';

/// What a business sold today, as `list_my_businesses` returns it. Null for people who may not
/// see sales.
class BrandToday {
  const BrandToday({this.orders = 0, this.sales = 0});

  final int orders;
  final double sales;

  static BrandToday? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    return BrandToday(orders: j.integer('orders'), sales: j.number('sales'));
  }
}

/// One business of the signed-in person: a row of the switcher and of the brands screen.
class MyBusiness {
  const MyBusiness({
    required this.id,
    required this.slug,
    this.nameEn,
    this.nameBn,
    this.businessType = 'restaurant',
    this.logoUrl,
    this.brandColor = '#166A4C',
    this.timezone = 'Asia/Dhaka',
    this.currency = 'BDT',
    this.role = 'owner',
    this.isOwner = false,
    this.groupId,
    this.groupName,
    this.onboardingDone = false,
    this.menuPublished = true,
    this.branchCount = 0,
    this.today,
  });

  final String id;
  final String slug;
  final String? nameEn;
  final String? nameBn;
  final String businessType;
  final String? logoUrl;
  final String brandColor;
  final String timezone;
  final String currency;

  /// owner, admin, manager, cashier, waiter or kitchen.
  final String role;
  final bool isOwner;

  /// The group and its name, only filled for the owner of the business.
  final String? groupId;
  final String? groupName;
  final bool onboardingDone;
  final bool menuPublished;
  final int branchCount;
  final BrandToday? today;

  String get name => dashboardName(nameEn, nameBn, fallback: slug);

  factory MyBusiness.fromJson(Map<String, dynamic> j) {
    return MyBusiness(
      id: j.requireStr('id'),
      slug: j.requireStr('slug'),
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
      businessType: j.str('business_type') ?? 'restaurant',
      logoUrl: j.str('logo_url'),
      brandColor: j.str('brand_color') ?? '#166A4C',
      timezone: j.str('timezone') ?? 'Asia/Dhaka',
      currency: j.str('currency') ?? 'BDT',
      role: j.str('role') ?? 'owner',
      isOwner: j.boolean('is_owner'),
      groupId: j.str('group_id'),
      groupName: j.str('group_name'),
      onboardingDone: j.boolean('onboarding_done'),
      menuPublished: j.boolean('menu_published', fallback: true),
      branchCount: j.integer('branch_count'),
      today: BrandToday.tryParse(j['today']),
    );
  }
}

/// A named set of businesses of one owner.
class BrandGroup {
  const BrandGroup({
    required this.id,
    required this.name,
    this.businessIds = const [],
    this.createdAt,
  });

  final String id;
  final String name;
  final List<String> businessIds;
  final DateTime? createdAt;

  int get brandCount => businessIds.length;

  factory BrandGroup.fromJson(Map<String, dynamic> j) {
    return BrandGroup(
      id: j.requireStr('id'),
      name: j.str('name') ?? 'Group',
      businessIds: j.stringList('business_ids'),
      createdAt: j.date('created_at'),
    );
  }
}

/// `list_my_businesses`: every business of the person and the groups they own.
class MyBusinesses {
  const MyBusinesses({this.businesses = const [], this.groups = const []});

  final List<MyBusiness> businesses;
  final List<BrandGroup> groups;

  static const MyBusinesses empty = MyBusinesses();

  static MyBusinesses parse(Object? data) {
    if (data is! Map) return empty;
    final j = Map<String, dynamic>.from(data);
    return MyBusinesses(
      businesses: [for (final row in j.mapList('businesses')) MyBusiness.fromJson(row)],
      groups: [for (final row in j.mapList('groups')) BrandGroup.fromJson(row)],
    );
  }
}

/// The figures of a period for a brand, a branch or the whole group. The Reports figures plus
/// the three the combined view adds.
class BrandTotals {
  const BrandTotals({
    this.report = const ReportTotals(),
    this.gross = 0,
    this.net = 0,
    this.uniqueCustomers = 0,
  });

  final ReportTotals report;

  /// Dish value before discounts, service charge, tax and delivery.
  final double gross;

  /// Sales without the tax.
  final double net;

  /// Different phone numbers that ordered. Someone who ordered in two brands counts once for the group.
  final int uniqueCustomers;

  int get orders => report.orders;
  double get sales => report.sales;
  double get averageOrder => report.averageOrder;

  factory BrandTotals.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const BrandTotals();
    return BrandTotals(
      report: ReportTotals.fromJson(j),
      gross: j.number('gross'),
      net: j.number('net'),
      uniqueCustomers: j.integer('unique_customers'),
    );
  }
}

/// A brand in the combined overview.
class BrandRow {
  const BrandRow({
    required this.businessId,
    required this.slug,
    this.nameEn,
    this.nameBn,
    this.logoUrl,
    this.brandColor = '#166A4C',
    this.businessType = 'restaurant',
    this.currency = 'BDT',
    this.branchCount = 0,
    this.totals = const BrandTotals(),
    this.previous = const BrandTotals(),
    this.sharePct = 0,
  });

  final String businessId;
  final String slug;
  final String? nameEn;
  final String? nameBn;
  final String? logoUrl;
  final String brandColor;
  final String businessType;
  final String currency;
  final int branchCount;
  final BrandTotals totals;
  final BrandTotals previous;

  /// Share of the group sales, 0 to 100.
  final double sharePct;

  String get name => dashboardName(nameEn, nameBn, fallback: slug);

  factory BrandRow.fromJson(Map<String, dynamic> j) {
    return BrandRow(
      businessId: j.requireStr('business_id'),
      slug: j.requireStr('slug'),
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
      logoUrl: j.str('logo_url'),
      brandColor: j.str('brand_color') ?? '#166A4C',
      businessType: j.str('business_type') ?? 'restaurant',
      currency: j.str('currency') ?? 'BDT',
      branchCount: j.integer('branch_count'),
      totals: BrandTotals.fromJson(j.jsonMap('totals')),
      previous: BrandTotals.fromJson(j.jsonMap('previous')),
      sharePct: j.number('share_pct'),
    );
  }
}

/// A branch in the combined overview, with the brand it belongs to.
class BranchRow {
  const BranchRow({
    required this.branchId,
    required this.businessId,
    this.nameEn,
    this.nameBn,
    this.isActive = true,
    this.totals = const BrandTotals(),
    this.sharePct = 0,
  });

  final String branchId;
  final String businessId;
  final String? nameEn;
  final String? nameBn;
  final bool isActive;
  final BrandTotals totals;
  final double sharePct;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Branch');

  factory BranchRow.fromJson(Map<String, dynamic> j) {
    return BranchRow(
      branchId: j.requireStr('branch_id'),
      businessId: j.requireStr('business_id'),
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
      isActive: j.boolean('is_active', fallback: true),
      totals: BrandTotals.fromJson(j.jsonMap('totals')),
      sharePct: j.number('share_pct'),
    );
  }
}

/// `get_group_overview`.
class GroupOverview {
  const GroupOverview({
    this.from,
    this.to,
    this.brandCount = 0,
    this.currencies = const [],
    this.mixedCurrency = false,
    this.totals = const BrandTotals(),
    this.previous = const BrandTotals(),
    this.brands = const [],
    this.branches = const [],
  });

  final DateTime? from;
  final DateTime? to;
  final int brandCount;
  final List<String> currencies;

  /// True when the brands use more than one currency, so the sums mix currencies.
  final bool mixedCurrency;
  final BrandTotals totals;
  final BrandTotals previous;
  final List<BrandRow> brands;
  final List<BranchRow> branches;

  /// The currency to print the group figures in: the one all brands share, otherwise the first.
  String get currency => currencies.isEmpty ? 'BDT' : currencies.first;

  static GroupOverview parse(Object? data) {
    if (data is! Map) return const GroupOverview();
    final j = Map<String, dynamic>.from(data);
    return GroupOverview(
      from: j.date('from'),
      to: j.date('to'),
      brandCount: j.integer('brand_count'),
      currencies: j.stringList('currencies'),
      mixedCurrency: j.boolean('mixed_currency'),
      totals: BrandTotals.fromJson(j.jsonMap('totals')),
      previous: BrandTotals.fromJson(j.jsonMap('previous')),
      brands: [for (final row in j.mapList('brands')) BrandRow.fromJson(row)],
      branches: [for (final row in j.mapList('branches')) BranchRow.fromJson(row)],
    );
  }
}

/// One brand line in the trend chart.
class TrendSeries {
  const TrendSeries({
    required this.businessId,
    this.nameEn,
    this.nameBn,
    this.brandColor = '#166A4C',
    this.days = const [],
  });

  final String businessId;
  final String? nameEn;
  final String? nameBn;
  final String brandColor;

  /// One bucket per day: the key is the date, such as `2026-12-06`.
  final List<ReportBucket> days;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Brand');

  double get sales => days.fold<double>(0, (sum, d) => sum + d.sales);
}

/// `get_group_trend`.
class GroupTrend {
  const GroupTrend({this.brands = const [], this.total = const []});

  final List<TrendSeries> brands;
  final List<ReportBucket> total;

  static GroupTrend parse(Object? data) {
    if (data is! Map) return const GroupTrend();
    final j = Map<String, dynamic>.from(data);
    return GroupTrend(
      brands: [
        for (final row in j.mapList('brands'))
          TrendSeries(
            businessId: row.requireStr('business_id'),
            nameEn: row.str('name_en'),
            nameBn: row.str('name_bn'),
            brandColor: row.str('brand_color') ?? '#166A4C',
            days: ReportBucket.listFrom(row, 'series', 'date'),
          ),
      ],
      total: ReportBucket.listFrom(j, 'total', 'date'),
    );
  }
}

/// A dish of one brand in the best selling lists.
class GroupItem {
  const GroupItem({
    required this.businessId,
    this.itemId,
    this.nameEn,
    this.nameBn,
    this.brandName = '',
    this.brandColor = '#166A4C',
    this.quantity = 0,
    this.revenue = 0,
  });

  final String businessId;
  final String? itemId;
  final String? nameEn;
  final String? nameBn;
  final String brandName;
  final String brandColor;
  final int quantity;
  final double revenue;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Dish');

  factory GroupItem.fromJson(Map<String, dynamic> j) {
    return GroupItem(
      businessId: j.requireStr('business_id'),
      itemId: j.str('item_id'),
      nameEn: j.str('name_en'),
      nameBn: j.str('name_bn'),
      brandName: j.str('brand_name') ?? '',
      brandColor: j.str('brand_color') ?? '#166A4C',
      quantity: j.integer('quantity'),
      revenue: j.number('revenue'),
    );
  }
}

/// `get_group_best_items`.
class GroupBestItems {
  const GroupBestItems({this.byQuantity = const [], this.byRevenue = const []});

  final List<GroupItem> byQuantity;
  final List<GroupItem> byRevenue;

  bool get isEmpty => byQuantity.isEmpty && byRevenue.isEmpty;

  static GroupBestItems parse(Object? data) {
    if (data is! Map) return const GroupBestItems();
    final j = Map<String, dynamic>.from(data);
    return GroupBestItems(
      byQuantity: [for (final row in j.mapList('top_by_quantity')) GroupItem.fromJson(row)],
      byRevenue: [for (final row in j.mapList('top_by_revenue')) GroupItem.fromJson(row)],
    );
  }
}
