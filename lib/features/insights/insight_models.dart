import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// Models for the Phase 5 insight screens: plain language cards, the sales heatmap, menu
/// engineering, option popularity and emailed report schedules. Pure Dart.

Map<String, dynamic>? _asMap(Object? data) => data is Map ? Map<String, dynamic>.from(data) : null;

/// How an insight card should be read: something to fix, something going well, or a plain fact.
enum InsightSeverity {
  warning,
  good,
  info;

  static InsightSeverity parse(String? value) => switch (value) {
        'warning' => InsightSeverity.warning,
        'good' => InsightSeverity.good,
        _ => InsightSeverity.info,
      };
}

/// One finding from `get_insights`.
class InsightCard {
  const InsightCard({
    required this.key,
    required this.severity,
    required this.title,
    this.detail = '',
    this.metric,
    this.unit,
    this.value,
    this.change,
    this.actionHint,
    this.rank = 0,
    this.extra = const {},
  });

  /// Stable name of the finding, such as `sales_change` or `dish_rising`.
  final String key;
  final InsightSeverity severity;
  final String title;
  final String detail;

  /// The number the card is about: `sales`, `orders`, `prep_minutes` and so on.
  final String? metric;

  /// `money`, `count`, `percent`, `minutes` or `rating`.
  final String? unit;
  final double? value;

  /// How the number moved. Its meaning depends on [unit]: a percent change for money and counts,
  /// percentage points for percent, minutes over the target for minutes, a difference for rating.
  final double? change;
  final String? actionHint;
  final int rank;

  /// Extra fields some cards carry, such as the `hour` of the busiest hour.
  final Map<String, dynamic> extra;

  static InsightCard? tryParse(Object? data) {
    final j = _asMap(data);
    if (j == null) return null;
    final key = j.str('key');
    final title = j.str('title');
    if (key == null || title == null) return null;
    const known = {
      'key', 'severity', 'title', 'detail', 'metric', 'unit', 'value', 'change', 'action_hint', 'rank',
    };
    return InsightCard(
      key: key,
      severity: InsightSeverity.parse(j.str('severity')),
      title: title,
      detail: j.str('detail') ?? '',
      metric: j.str('metric'),
      unit: j.str('unit'),
      value: j.numberOrNull('value'),
      change: j.numberOrNull('change'),
      actionHint: j.str('action_hint'),
      rank: j.integer('rank'),
      extra: {
        for (final e in j.entries)
          if (!known.contains(e.key)) e.key: e.value,
      },
    );
  }
}

/// `get_insights`. [enoughData] is false when the period holds fewer than [minimumOrders] orders; the
/// screen then says so instead of showing thin findings.
class InsightsData {
  const InsightsData({
    required this.from,
    required this.to,
    this.currency = 'BDT',
    this.orders = 0,
    this.enoughData = false,
    this.minimumOrders = 5,
    this.cards = const [],
    this.skipped = const [],
  });

  final DateTime from;
  final DateTime to;
  final String currency;
  final int orders;
  final bool enoughData;
  final int minimumOrders;
  final List<InsightCard> cards;

  /// Keys of findings that were left out for lack of data.
  final List<String> skipped;

  static InsightsData? tryParse(Object? data) {
    final j = _asMap(data);
    if (j == null) return null;
    final from = j.date('from');
    final to = j.date('to');
    if (from == null || to == null) return null;
    return InsightsData(
      from: from,
      to: to,
      currency: j.str('currency') ?? 'BDT',
      orders: j.integer('orders'),
      enoughData: j.boolean('enough_data'),
      minimumOrders: j.integer('minimum_orders', fallback: 5),
      cards: [
        for (final c in j.mapList('cards'))
          if (InsightCard.tryParse(c) case final card?) card,
      ],
      skipped: j.stringList('skipped'),
    );
  }
}

// ---- sales heatmap ----------------------------------------------------------------------------

class HeatmapCell {
  const HeatmapCell({required this.weekday, required this.hour, this.orders = 0, this.sales = 0});

  /// 1 is Monday and 7 is Sunday.
  final int weekday;

  /// 0 to 23, in the business time zone.
  final int hour;
  final int orders;
  final double sales;
}

/// `get_sales_heatmap`: orders and sales for each weekday and hour.
class SalesHeatmap {
  const SalesHeatmap({
    required this.from,
    required this.to,
    this.cells = const [],
    this.weekdayDays = const [],
    this.totalOrders = 0,
    this.totalSales = 0,
    this.maxOrders = 0,
    this.maxSales = 0,
    this.best,
  });

  final DateTime from;
  final DateTime to;

  /// 168 cells, Monday 0:00 first.
  final List<HeatmapCell> cells;

  /// How many of each weekday the period holds, Monday first. Used to show averages per day.
  final List<int> weekdayDays;
  final int totalOrders;
  final double totalSales;
  final int maxOrders;
  final double maxSales;
  final HeatmapCell? best;

  bool get isEmpty => totalOrders == 0;

  HeatmapCell cellAt(int weekday, int hour) {
    for (final c in cells) {
      if (c.weekday == weekday && c.hour == hour) return c;
    }
    return HeatmapCell(weekday: weekday, hour: hour);
  }

  static SalesHeatmap? tryParse(Object? data) {
    final j = _asMap(data);
    if (j == null) return null;
    final from = j.date('from');
    final to = j.date('to');
    if (from == null || to == null) return null;
    HeatmapCell cell(Map<String, dynamic> c) => HeatmapCell(
          weekday: c.integer('weekday', fallback: 1),
          hour: c.integer('hour'),
          orders: c.integer('orders'),
          sales: c.number('sales'),
        );
    final bestJson = j['best'];
    final days = j['weekday_days'];
    return SalesHeatmap(
      from: from,
      to: to,
      cells: [for (final c in j.mapList('cells')) cell(c)],
      weekdayDays: days is List ? [for (final d in days) d is num ? d.toInt() : 0] : const [],
      totalOrders: j.integer('total_orders'),
      totalSales: j.number('total_sales'),
      maxOrders: j.integer('max_orders'),
      maxSales: j.number('max_sales'),
      best: bestJson is Map ? cell(Map<String, dynamic>.from(bestJson)) : null,
    );
  }
}

// ---- menu engineering -------------------------------------------------------------------------

/// The four groups a dish falls in. The database sends them as `star`, `workhorse`, `puzzle`, `dog`.
enum DishGroup {
  star,
  workhorse,
  puzzle,
  dog;

  static DishGroup parse(String? value) => switch (value) {
        'star' => DishGroup.star,
        'workhorse' => DishGroup.workhorse,
        'puzzle' => DishGroup.puzzle,
        _ => DishGroup.dog,
      };
}

class EngineeringItem {
  const EngineeringItem({
    required this.itemId,
    this.nameEn,
    this.nameBn,
    this.categoryEn,
    this.categoryBn,
    this.units = 0,
    this.revenue = 0,
    this.avgPrice = 0,
    this.unitsShare = 0,
    this.revenueShare = 0,
    this.group = DishGroup.dog,
  });

  final String itemId;
  final String? nameEn;
  final String? nameBn;
  final String? categoryEn;
  final String? categoryBn;
  final int units;
  final double revenue;
  final double avgPrice;

  /// Percent of all units sold in the period.
  final double unitsShare;

  /// Percent of all dish revenue in the period.
  final double revenueShare;
  final DishGroup group;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Dish');
  String get category => dashboardName(categoryEn, categoryBn, fallback: 'No category');
}

class UnsoldDish {
  const UnsoldDish({required this.itemId, this.nameEn, this.nameBn});

  final String itemId;
  final String? nameEn;
  final String? nameBn;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Dish');
}

class EngineeringSummary {
  const EngineeringSummary({
    this.dishes = 0,
    this.units = 0,
    this.revenue = 0,
    this.averagePrice = 0,
    this.thresholdPct = 0,
    this.star = 0,
    this.workhorse = 0,
    this.puzzle = 0,
    this.dog = 0,
  });

  final int dishes;
  final int units;
  final double revenue;
  final double averagePrice;

  /// A dish is "liked" when it sells at least this percent of all units.
  final double thresholdPct;
  final int star;
  final int workhorse;
  final int puzzle;
  final int dog;

  int countOf(DishGroup g) => switch (g) {
        DishGroup.star => star,
        DishGroup.workhorse => workhorse,
        DishGroup.puzzle => puzzle,
        DishGroup.dog => dog,
      };
}

/// `get_menu_engineering`. Dish cost is not stored, so the groups are about popularity and price, not profit.
class MenuEngineering {
  const MenuEngineering({
    required this.from,
    required this.to,
    this.enoughData = false,
    this.minimumDishes = 4,
    this.summary = const EngineeringSummary(),
    this.items = const [],
    this.unsoldCount = 0,
    this.unsold = const [],
  });

  final DateTime from;
  final DateTime to;
  final bool enoughData;
  final int minimumDishes;
  final EngineeringSummary summary;

  /// Best revenue first, at most 300.
  final List<EngineeringItem> items;
  final int unsoldCount;

  /// The first few active dishes that sold nothing.
  final List<UnsoldDish> unsold;

  static MenuEngineering? tryParse(Object? data) {
    final j = _asMap(data);
    if (j == null) return null;
    final from = j.date('from');
    final to = j.date('to');
    if (from == null || to == null) return null;
    final s = j.jsonMap('summary');
    return MenuEngineering(
      from: from,
      to: to,
      enoughData: j.boolean('enough_data'),
      minimumDishes: j.integer('minimum_dishes', fallback: 4),
      summary: EngineeringSummary(
        dishes: s.integer('dishes'),
        units: s.integer('units'),
        revenue: s.number('revenue'),
        averagePrice: s.number('average_price'),
        thresholdPct: s.number('popularity_threshold_pct'),
        star: s.integer('star'),
        workhorse: s.integer('workhorse'),
        puzzle: s.integer('puzzle'),
        dog: s.integer('dog'),
      ),
      items: [
        for (final r in j.mapList('items'))
          if (r.str('item_id') case final id?)
            EngineeringItem(
              itemId: id,
              nameEn: r.str('name_en'),
              nameBn: r.str('name_bn'),
              categoryEn: r.str('category_en'),
              categoryBn: r.str('category_bn'),
              units: r.integer('units'),
              revenue: r.number('revenue'),
              avgPrice: r.number('avg_price'),
              unitsShare: r.number('units_share'),
              revenueShare: r.number('revenue_share'),
              group: DishGroup.parse(r.str('quadrant')),
            ),
      ],
      unsoldCount: j.integer('unsold_count'),
      unsold: [
        for (final r in j.mapList('unsold'))
          if (r.str('item_id') case final id?) UnsoldDish(itemId: id, nameEn: r.str('name_en'), nameBn: r.str('name_bn')),
      ],
    );
  }
}

// ---- option and add-on popularity -------------------------------------------------------------

class VariantOption {
  const VariantOption({
    this.optionId,
    this.nameEn,
    this.nameBn,
    this.chosen = 0,
    this.sharePct = 0,
    this.extraRevenue = 0,
    this.lineRevenue = 0,
  });

  final String? optionId;
  final String? nameEn;
  final String? nameBn;

  /// Units sold with this option.
  final int chosen;

  /// Percent of the choices in its group.
  final double sharePct;

  /// What the option added to the price, times the units. Options that replace the price are not counted.
  final double extraRevenue;
  final double lineRevenue;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Option');
}

class VariantGroup {
  const VariantGroup({
    required this.itemId,
    this.itemNameEn,
    this.itemNameBn,
    this.groupId,
    this.groupNameEn,
    this.groupNameBn,
    this.totalChosen = 0,
    this.options = const [],
  });

  final String itemId;
  final String? itemNameEn;
  final String? itemNameBn;
  final String? groupId;
  final String? groupNameEn;
  final String? groupNameBn;
  final int totalChosen;
  final List<VariantOption> options;

  String get itemName => dashboardName(itemNameEn, itemNameBn, fallback: 'Dish');
  String get groupName => dashboardName(groupNameEn, groupNameBn, fallback: 'Options');
}

/// `get_variant_popularity`.
class VariantPopularity {
  const VariantPopularity({required this.from, required this.to, this.totalChoices = 0, this.groups = const []});

  final DateTime from;
  final DateTime to;
  final int totalChoices;
  final List<VariantGroup> groups;

  static VariantPopularity? tryParse(Object? data) {
    final j = _asMap(data);
    if (j == null) return null;
    final from = j.date('from');
    final to = j.date('to');
    if (from == null || to == null) return null;
    return VariantPopularity(
      from: from,
      to: to,
      totalChoices: j.integer('total_choices'),
      groups: [
        for (final g in j.mapList('groups'))
          if (g.str('item_id') case final id?)
            VariantGroup(
              itemId: id,
              itemNameEn: g.str('item_name_en'),
              itemNameBn: g.str('item_name_bn'),
              groupId: g.str('group_id'),
              groupNameEn: g.str('group_name_en'),
              groupNameBn: g.str('group_name_bn'),
              totalChosen: g.integer('total_chosen'),
              options: [
                for (final o in g.mapList('options'))
                  VariantOption(
                    optionId: o.str('option_id'),
                    nameEn: o.str('name_en'),
                    nameBn: o.str('name_bn'),
                    chosen: o.integer('chosen'),
                    sharePct: o.number('share_pct'),
                    extraRevenue: o.number('extra_revenue'),
                    lineRevenue: o.number('line_revenue'),
                  ),
              ],
            ),
      ],
    );
  }
}

// ---- report schedules -------------------------------------------------------------------------

/// A digest that is emailed on a schedule. See `report_schedules` in the database.
class ReportSchedule {
  const ReportSchedule({
    required this.id,
    required this.name,
    required this.frequency,
    required this.sendHour,
    this.branchId,
    this.branchNameEn,
    this.branchNameBn,
    this.weekday,
    this.dayOfMonth,
    this.recipients = const [],
    this.include = const [],
    this.isActive = true,
    this.lastSentAt,
    this.nextRunAt,
  });

  final String id;
  final String name;

  /// `daily`, `weekly` or `monthly`.
  final String frequency;

  /// 0 to 23, business time.
  final int sendHour;

  /// Null means every branch.
  final String? branchId;
  final String? branchNameEn;
  final String? branchNameBn;

  /// 1 (Monday) to 7, weekly only.
  final int? weekday;

  /// 1 to 28, monthly only.
  final int? dayOfMonth;
  final List<String> recipients;
  final List<String> include;
  final bool isActive;
  final DateTime? lastSentAt;

  /// Null while the schedule is off.
  final DateTime? nextRunAt;

  String get branchLabel => branchId == null ? 'All branches' : dashboardName(branchNameEn, branchNameBn, fallback: 'Branch');

  static ReportSchedule? tryParse(Object? data) {
    final j = _asMap(data);
    if (j == null) return null;
    final id = j.str('id');
    final name = j.str('name');
    final frequency = j.str('frequency');
    if (id == null || name == null || frequency == null) return null;
    final include = j['include'];
    return ReportSchedule(
      id: id,
      name: name,
      frequency: frequency,
      sendHour: j.integer('send_hour'),
      branchId: j.str('branch_id'),
      branchNameEn: j.str('branch_name_en'),
      branchNameBn: j.str('branch_name_bn'),
      weekday: j.intOrNull('weekday'),
      dayOfMonth: j.intOrNull('day_of_month'),
      recipients: j.stringList('recipients'),
      include: include is List ? [for (final s in include) '$s'] : const [],
      isActive: j.boolean('is_active', fallback: true),
      lastSentAt: j.date('last_sent_at'),
      nextRunAt: j.date('next_run_at'),
    );
  }

  static List<ReportSchedule> listFrom(Object? data) => [
        if (data is List)
          for (final row in data)
            if (ReportSchedule.tryParse(row) case final s?) s,
      ];
}

/// What the schedule editor works on, and what `save_report_schedule` receives.
class ScheduleDraft {
  const ScheduleDraft({
    this.id,
    this.name = '',
    this.frequency = 'weekly',
    this.sendHour = 8,
    this.weekday = 1,
    this.dayOfMonth = 1,
    this.recipients = const [],
    this.include = const ['sales', 'top_items'],
    this.branchId,
    this.isActive = true,
  });

  final String? id;
  final String name;
  final String frequency;
  final int sendHour;
  final int weekday;
  final int dayOfMonth;
  final List<String> recipients;
  final List<String> include;
  final String? branchId;
  final bool isActive;

  factory ScheduleDraft.from(ReportSchedule s) => ScheduleDraft(
        id: s.id,
        name: s.name,
        frequency: s.frequency,
        sendHour: s.sendHour,
        weekday: s.weekday ?? 1,
        dayOfMonth: s.dayOfMonth ?? 1,
        recipients: s.recipients,
        include: s.include.isEmpty ? const ['sales'] : s.include,
        branchId: s.branchId,
        isActive: s.isActive,
      );

  ScheduleDraft copyWith({
    String? name,
    String? frequency,
    int? sendHour,
    int? weekday,
    int? dayOfMonth,
    List<String>? recipients,
    List<String>? include,
    String? branchId,
    bool clearBranch = false,
    bool? isActive,
  }) =>
      ScheduleDraft(
        id: id,
        name: name ?? this.name,
        frequency: frequency ?? this.frequency,
        sendHour: sendHour ?? this.sendHour,
        weekday: weekday ?? this.weekday,
        dayOfMonth: dayOfMonth ?? this.dayOfMonth,
        recipients: recipients ?? this.recipients,
        include: include ?? this.include,
        branchId: clearBranch ? null : (branchId ?? this.branchId),
        isActive: isActive ?? this.isActive,
      );

  /// Arguments for `save_report_schedule`. The weekday and the day of the month are sent only for the
  /// frequency that uses them, because the database rejects a daily schedule that carries one.
  Map<String, dynamic> rpcParams(String businessId) => {
        'p_business_id': businessId,
        'p_schedule_id': id,
        'p_name': name.trim(),
        'p_frequency': frequency,
        'p_send_hour': sendHour,
        'p_weekday': frequency == 'weekly' ? weekday : null,
        'p_day_of_month': frequency == 'monthly' ? dayOfMonth : null,
        'p_recipients': recipients,
        'p_include': include,
        'p_branch_id': branchId,
        'p_is_active': isActive,
      };
}
