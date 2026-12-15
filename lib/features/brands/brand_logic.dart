import '../../core/logic/money.dart';
import '../../core/logic/slug.dart';
import '../growth/growth_format.dart';
import '../reports/report_logic.dart';
import 'brand_models.dart';

/// Limits the database enforces. The screens check them first so a refusal is rare.
const int maxGroupsPerOwner = 20;
const int maxBrandsPerGroup = 50;
const int groupNameMin = 2;
const int groupNameMax = 80;

/// The periods the combined overview offers. The same words and the same days as Reports.
const List<ReportRange> brandRanges = [
  ReportRange.today,
  ReportRange.last7,
  ReportRange.last30,
  ReportRange.thisMonth,
  ReportRange.lastMonth,
];

String roleLabel(String role) => switch (role) {
      'owner' => 'Owner',
      'admin' => 'Admin',
      'manager' => 'Manager',
      'cashier' => 'Cashier',
      'waiter' => 'Waiter',
      'kitchen' => 'Kitchen',
      _ => humanize(role),
    };

/// The businesses the person owns. Only those can be grouped.
List<MyBusiness> ownedBrands(MyBusinesses data) => [for (final b in data.businesses) if (b.isOwner) b];

/// Owned businesses that are not in any group yet.
List<MyBusiness> ungroupedOwnedBrands(MyBusinesses data) =>
    [for (final b in data.businesses) if (b.isOwner && b.groupId == null) b];

/// The businesses of one group, in the order of the list.
List<MyBusiness> brandsOfGroup(MyBusinesses data, BrandGroup group) =>
    [for (final b in data.businesses) if (b.groupId == group.id) b];

/// The combined view is for owners who run more than one business.
bool hasMultipleBrands(MyBusinesses data) => ownedBrands(data).length >= 2;

/// Whether one more group may be created.
bool canCreateGroup(MyBusinesses data) => data.groups.length < maxGroupsPerOwner;

/// Whether the group has room for one more brand.
bool groupHasRoom(BrandGroup group) => group.brandCount < maxBrandsPerGroup;

/// A problem with a group name, or null when it is fine. [others] are the groups that already
/// exist; the group being renamed is left out by [exceptId].
String? groupNameError(String? raw, List<BrandGroup> others, {String? exceptId}) {
  final name = (raw ?? '').trim();
  if (name.isEmpty) return 'Enter a name for the group.';
  if (name.length < groupNameMin) return 'A group name needs at least $groupNameMin characters.';
  if (name.length > groupNameMax) return 'A group name can have up to $groupNameMax characters.';
  final lower = name.toLowerCase();
  for (final group in others) {
    if (group.id != exceptId && group.name.trim().toLowerCase() == lower) {
      return 'You already have a group with this name.';
    }
  }
  return null;
}

String? brandNameError(String? raw) {
  final name = (raw ?? '').trim();
  if (name.isEmpty) return 'Enter the name of the brand.';
  if (name.length > 120) return 'A name can have up to 120 characters.';
  return null;
}

/// A menu link suggested from the brand name, or an empty text when the name has no usable letters.
String suggestBrandSlug(String name) {
  final slug = slugify(name, maxLength: 40);
  return slug.length < 3 ? '' : slug;
}

String? brandSlugError(String? raw) {
  final slug = (raw ?? '').trim();
  if (slug.isEmpty) return 'Choose a link name.';
  if (!isValidSlug(slug)) return 'Use 3 to 60 letters, digits or single dashes.';
  return null;
}

/// "12 orders, 4,500 today" or "No orders today". Empty when the person may not see sales.
String todayLine(MyBusiness b) {
  final today = b.today;
  if (today == null) return '';
  if (today.orders == 0) return 'No orders today';
  return '${plural(today.orders, 'order')}, ${formatMoney(today.sales, currency: b.currency)} today';
}

/// The line under a brand name in lists: role, branches and what needs attention.
String brandSubtitle(MyBusiness b) {
  final parts = <String>[
    roleLabel(b.role),
    if (b.branchCount > 0) plural(b.branchCount, 'branch', 'branches'),
    if (!b.onboardingDone) 'Setup not finished',
    if (b.onboardingDone && !b.menuPublished) 'Menu hidden',
  ];
  return parts.join(', ');
}

/// A group of businesses in the switcher: a heading and its brands.
class BrandSection {
  const BrandSection({required this.title, required this.brands});

  /// Null for the businesses that are not in a group.
  final String? title;
  final List<MyBusiness> brands;
}

/// The switcher list. Groups first, in the order of their names, then the businesses without a
/// group. With no groups there is one untitled section.
List<BrandSection> brandSections(MyBusinesses data) {
  final sections = <BrandSection>[];
  final used = <String>{};
  final groups = [...data.groups]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  for (final group in groups) {
    final inGroup = brandsOfGroup(data, group);
    if (inGroup.isEmpty) continue;
    used.addAll(inGroup.map((b) => b.id));
    sections.add(BrandSection(title: group.name, brands: inGroup));
  }
  final rest = [for (final b in data.businesses) if (!used.contains(b.id)) b];
  if (rest.isNotEmpty) {
    sections.add(BrandSection(title: sections.isEmpty ? null : 'Other brands', brands: rest));
  }
  return sections;
}

// ---- The combined overview

/// A figure of the group in its currency. With mixed currencies the amount has no symbol, so it
/// is never read as one currency.
String groupMoney(num value, GroupOverview overview) =>
    overview.mixedCurrency ? formatAmount(value) : formatMoney(value, currency: overview.currency);

String brandMoney(num value, BrandRow brand) => formatMoney(value, currency: brand.currency);

const String mixedCurrencyNote =
    'These brands use different currencies, so the group totals add up amounts in more than one currency. '
    'Compare brands with their own rows.';

/// The brand with the most sales, or null when nothing was sold.
BrandRow? leadingBrand(GroupOverview o) {
  BrandRow? best;
  for (final b in o.brands) {
    if (b.totals.sales > 0 && (best == null || b.totals.sales > best.totals.sales)) best = b;
  }
  return best;
}

/// The brand whose sales grew the most against the period before. Only brands that sold
/// something before are compared. Null when none grew.
BrandRow? fastestGrowingBrand(GroupOverview o) {
  BrandRow? best;
  double bestChange = 0;
  for (final b in o.brands) {
    final change = changePercent(b.totals.sales, b.previous.sales);
    if (change != null && change > bestChange) {
      best = b;
      bestChange = change;
    }
  }
  return best;
}

/// Plain sentences about the period, for the top of the overview.
List<String> overviewHighlights(GroupOverview o) {
  final lines = <String>[];
  final lead = leadingBrand(o);
  if (lead != null && o.brands.length > 1) {
    lines.add('${lead.name} brought in ${lead.sharePct.round()}% of the sales.');
  }
  final grow = fastestGrowingBrand(o);
  if (grow != null) {
    final change = changePercent(grow.totals.sales, grow.previous.sales);
    if (change != null) lines.add('${grow.name} grew the most, up ${change.round()}% on the period before.');
  }
  if (o.totals.uniqueCustomers > 0 && o.brands.length > 1) {
    lines.add('${plural(o.totals.uniqueCustomers, 'guest')} ordered from the group. A guest who ordered from two brands counts once.');
  }
  return lines;
}

/// The label under a bar of the trend chart: "6 Dec".
String trendLabel(String key) => bucketDayLabel(key);

/// What a tap on a bar of the trend chart shows.
String trendCaption(String key) => bucketDayLabel(key);

/// The share of the group sales as text, 63.1 gives "63%".
String sharePctText(double pct) => '${pct.round()}%';

/// Rows of the CSV the person can share: one line per brand.
List<List<String>> overviewCsv(GroupOverview o) {
  String n(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  return [
    ['Brand', 'Orders', 'Sales', 'Average order', 'Guests', 'Share of sales (%)', 'Orders before', 'Sales before'],
    for (final b in o.brands)
      [
        b.name,
        '${b.totals.orders}',
        n(b.totals.sales),
        n(b.totals.averageOrder),
        '${b.totals.uniqueCustomers}',
        n(b.sharePct),
        '${b.previous.orders}',
        n(b.previous.sales),
      ],
    [
      'Group',
      '${o.totals.orders}',
      n(o.totals.sales),
      n(o.totals.averageOrder),
      '${o.totals.uniqueCustomers}',
      '100',
      '${o.previous.orders}',
      n(o.previous.sales),
    ],
  ];
}

// ---- Today across the brands

/// What all brands sold today. [known] is false when the person may not see sales in any of them.
class TodaySummary {
  const TodaySummary({this.orders = 0, this.sales = 0, this.currency = 'BDT', this.mixedCurrency = false, this.known = false});

  final int orders;
  final double sales;
  final String currency;

  /// True when the brands use more than one currency, so the sales are not added up.
  final bool mixedCurrency;
  final bool known;
}

TodaySummary todaySummary(MyBusinesses data) {
  var orders = 0;
  var sales = 0.0;
  var known = false;
  final currencies = <String>{};
  for (final b in data.businesses) {
    final today = b.today;
    if (today == null) continue;
    known = true;
    orders += today.orders;
    sales += today.sales;
    currencies.add(b.currency);
  }
  return TodaySummary(
    orders: orders,
    sales: sales,
    currency: currencies.isEmpty ? 'BDT' : currencies.first,
    mixedCurrency: currencies.length > 1,
    known: known,
  );
}

/// The headline of the brands screen: "3 brands" or "1 brand".
String brandsHeadline(MyBusinesses data) => plural(data.businesses.length, 'brand');
