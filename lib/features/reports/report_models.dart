import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// Sales figures of a period as `_report_totals` returns them.
class ReportTotals {
  const ReportTotals({
    this.orders = 0,
    this.sales = 0,
    this.subtotal = 0,
    this.discounts = 0,
    this.serviceCharge = 0,
    this.tax = 0,
    this.delivery = 0,
    this.averageOrder = 0,
    this.cancelled = 0,
    this.cancelledValue = 0,
    this.refunded = 0,
  });

  final int orders;
  final double sales;
  final double subtotal;
  final double discounts;
  final double serviceCharge;
  final double tax;
  final double delivery;
  final double averageOrder;
  final int cancelled;
  final double cancelledValue;
  final double refunded;

  factory ReportTotals.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const ReportTotals();
    return ReportTotals(
      orders: j.integer('orders'),
      sales: j.number('sales'),
      subtotal: j.number('subtotal'),
      discounts: j.number('discounts'),
      serviceCharge: j.number('service_charge'),
      tax: j.number('tax'),
      delivery: j.number('delivery'),
      averageOrder: j.number('average_order'),
      cancelled: j.integer('cancelled'),
      cancelledValue: j.number('cancelled_value'),
      refunded: j.number('refunded'),
    );
  }
}

/// A count of orders and their value for one label (a day, an hour, a type).
class ReportBucket {
  const ReportBucket({required this.key, this.orders = 0, this.sales = 0});

  /// A date as `2026-12-06`, an hour `0` to `23`, a weekday `1` to `7`, an
  /// order type or a source.
  final String key;
  final int orders;
  final double sales;

  static List<ReportBucket> listFrom(Map<String, dynamic> j, String list, String keyField) => [
        for (final row in j.mapList(list))
          ReportBucket(
            key: '${row[keyField] ?? ''}',
            orders: row.integer('orders'),
            sales: row.number('sales'),
          ),
      ];
}

class ReportOffer {
  const ReportOffer({this.nameEn, this.nameBn, this.code, this.uses = 0, this.amount = 0});

  final String? nameEn;
  final String? nameBn;
  final String? code;
  final int uses;
  final double amount;

  String get name => dashboardName(nameEn, nameBn, fallback: code ?? 'Offer');
}

class DiscountSplit {
  const DiscountSplit({this.offers = 0, this.loyalty = 0, this.manual = 0, this.ordersWithDiscount = 0});

  final double offers;
  final double loyalty;
  final double manual;
  final int ordersWithDiscount;

  double get total => offers + loyalty + manual;
}

/// `get_report_overview`.
class ReportOverview {
  const ReportOverview({
    required this.from,
    required this.to,
    this.totals = const ReportTotals(),
    this.previous = const ReportTotals(),
    this.byType = const [],
    this.bySource = const [],
    this.byDay = const [],
    this.byHour = const [],
    this.byWeekday = const [],
    this.discounts = const DiscountSplit(),
    this.topOffers = const [],
    this.pointsEarned = 0,
    this.pointsRedeemed = 0,
  });

  final DateTime from;
  final DateTime to;
  final ReportTotals totals;
  final ReportTotals previous;
  final List<ReportBucket> byType;
  final List<ReportBucket> bySource;
  final List<ReportBucket> byDay;
  final List<ReportBucket> byHour;
  final List<ReportBucket> byWeekday;
  final DiscountSplit discounts;
  final List<ReportOffer> topOffers;
  final int pointsEarned;
  final int pointsRedeemed;

  factory ReportOverview.parse(Object? data) {
    final now = DateTime.now();
    if (data is! Map) return ReportOverview(from: now, to: now);
    final j = Map<String, dynamic>.from(data);
    final d = j.jsonMap('discounts');
    final l = j.jsonMap('loyalty');
    return ReportOverview(
      from: (j.date('from') ?? now).toLocal(),
      to: (j.date('to') ?? now).toLocal(),
      totals: ReportTotals.fromJson(j.jsonMap('totals')),
      previous: ReportTotals.fromJson(j.jsonMap('previous')),
      byType: ReportBucket.listFrom(j, 'by_type', 'type'),
      bySource: ReportBucket.listFrom(j, 'by_source', 'source'),
      byDay: ReportBucket.listFrom(j, 'by_day', 'date'),
      byHour: ReportBucket.listFrom(j, 'by_hour', 'hour'),
      byWeekday: ReportBucket.listFrom(j, 'by_weekday', 'weekday'),
      discounts: DiscountSplit(
        offers: d.number('offers'),
        loyalty: d.number('loyalty'),
        manual: d.number('manual'),
        ordersWithDiscount: d.integer('orders_with_discount'),
      ),
      topOffers: [
        for (final o in j.mapList('top_offers'))
          ReportOffer(
            nameEn: o.str('name_en'),
            nameBn: o.str('name_bn'),
            code: o.str('code'),
            uses: o.integer('uses'),
            amount: o.number('amount'),
          ),
      ],
      pointsEarned: l.integer('earned'),
      pointsRedeemed: l.integer('redeemed'),
    );
  }
}

/// A dish, category or combo with how much of it sold.
class SoldRow {
  const SoldRow({this.id, this.nameEn, this.nameBn, this.quantity = 0, this.revenue = 0});

  final String? id;
  final String? nameEn;
  final String? nameBn;
  final int quantity;
  final double revenue;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Dish');
}

/// `get_report_items`.
class ReportItems {
  const ReportItems({
    this.byQuantity = const [],
    this.byRevenue = const [],
    this.byCategory = const [],
    this.combos = const [],
    this.slowMovers = const [],
  });

  final List<SoldRow> byQuantity;
  final List<SoldRow> byRevenue;
  final List<SoldRow> byCategory;
  final List<SoldRow> combos;
  final List<SoldRow> slowMovers;

  static ReportItems parse(Object? data) {
    if (data is! Map) return const ReportItems();
    final j = Map<String, dynamic>.from(data);
    List<SoldRow> rows(String key, {String idKey = 'item_id', String qtyKey = 'quantity'}) => [
          for (final r in j.mapList(key))
            SoldRow(
              id: r.str(idKey),
              nameEn: r.str('name_en'),
              nameBn: r.str('name_bn'),
              quantity: r.integer(qtyKey),
              revenue: r.number('revenue'),
            ),
        ];
    return ReportItems(
      byQuantity: rows('top_by_quantity'),
      byRevenue: rows('top_by_revenue'),
      byCategory: rows('by_category', idKey: 'category_id'),
      combos: rows('combos', idKey: 'combo_id', qtyKey: 'sold'),
      slowMovers: rows('slow_movers'),
    );
  }
}

class PaymentMethodRow {
  const PaymentMethodRow({required this.method, this.collected = 0, this.refunded = 0, this.net = 0, this.count = 0});

  final String method;
  final double collected;
  final double refunded;
  final double net;
  final int count;
}

/// `get_report_payments`.
class ReportPayments {
  const ReportPayments({
    this.byMethod = const [],
    this.collected = 0,
    this.refunded = 0,
    this.net = 0,
    this.byDay = const [],
    this.outstandingOrders = 0,
    this.outstandingAmount = 0,
  });

  final List<PaymentMethodRow> byMethod;
  final double collected;
  final double refunded;
  final double net;
  final List<ReportBucket> byDay;
  final int outstandingOrders;
  final double outstandingAmount;

  static ReportPayments parse(Object? data) {
    if (data is! Map) return const ReportPayments();
    final j = Map<String, dynamic>.from(data);
    final t = j.jsonMap('totals');
    final o = j.jsonMap('outstanding');
    return ReportPayments(
      byMethod: [
        for (final r in j.mapList('by_method'))
          PaymentMethodRow(
            method: r.str('method') ?? 'other',
            collected: r.number('collected'),
            refunded: r.number('refunded'),
            net: r.number('net'),
            count: r.integer('count'),
          ),
      ],
      collected: t.number('collected'),
      refunded: t.number('refunded'),
      net: t.number('net'),
      byDay: [
        for (final r in j.mapList('by_day')) ReportBucket(key: '${r['date'] ?? ''}', sales: r.number('net')),
      ],
      outstandingOrders: o.integer('orders'),
      outstandingAmount: o.number('amount'),
    );
  }
}

class TopCustomerRow {
  const TopCustomerRow({required this.id, this.name, this.phoneTail, this.orders = 0, this.spent = 0});

  final String id;
  final String? name;
  final String? phoneTail;
  final int orders;
  final double spent;

  String get label {
    final n = (name ?? '').trim();
    if (n.isNotEmpty) return n;
    return (phoneTail ?? '').isEmpty ? 'Guest' : 'Guest ending ${phoneTail!}';
  }
}

/// `get_report_customers`.
class ReportCustomers {
  const ReportCustomers({
    this.active = 0,
    this.newGuests = 0,
    this.returning = 0,
    this.repeatRate = 0,
    this.ordersWithoutPhone = 0,
    this.signups = 0,
    this.verifiedSignups = 0,
    this.top = const [],
  });

  final int active;
  final int newGuests;
  final int returning;
  final double repeatRate;
  final int ordersWithoutPhone;
  final int signups;
  final int verifiedSignups;
  final List<TopCustomerRow> top;

  static ReportCustomers parse(Object? data) {
    if (data is! Map) return const ReportCustomers();
    final j = Map<String, dynamic>.from(data);
    return ReportCustomers(
      active: j.integer('active'),
      newGuests: j.integer('new'),
      returning: j.integer('returning'),
      repeatRate: j.number('repeat_rate'),
      ordersWithoutPhone: j.integer('orders_without_phone'),
      signups: j.integer('signups'),
      verifiedSignups: j.integer('verified_signups'),
      top: [
        for (final r in j.mapList('top'))
          TopCustomerRow(
            id: r.str('id') ?? '',
            name: r.str('name'),
            phoneTail: r.str('phone_tail'),
            orders: r.integer('orders'),
            spent: r.number('spent'),
          ),
      ],
    );
  }
}

/// A dish with its average sale per weekday (`get_item_demand`).
class DemandItem {
  const DemandItem({
    required this.itemId,
    this.nameEn,
    this.nameBn,
    this.total = 0,
    this.perDay = 0,
    this.weekdayAvg = const [],
    this.last7 = 0,
    this.prev7 = 0,
  });

  final String itemId;
  final String? nameEn;
  final String? nameBn;
  final int total;
  final double perDay;

  /// Seven numbers, Monday first.
  final List<double> weekdayAvg;
  final int last7;
  final int prev7;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Dish');
}

class HourLoad {
  const HourLoad(this.hour, this.ordersPerDay);

  final int hour;
  final double ordersPerDay;
}

class ReportDemand {
  const ReportDemand({this.days = 28, this.items = const [], this.hours = const []});

  final int days;
  final List<DemandItem> items;
  final List<HourLoad> hours;

  static ReportDemand parse(Object? data) {
    if (data is! Map) return const ReportDemand();
    final j = Map<String, dynamic>.from(data);
    return ReportDemand(
      days: j.integer('days', fallback: 28),
      items: [
        for (final r in j.mapList('items'))
          DemandItem(
            itemId: r.str('item_id') ?? '',
            nameEn: r.str('name_en'),
            nameBn: r.str('name_bn'),
            total: r.integer('total'),
            perDay: r.number('per_day'),
            weekdayAvg: [
              for (final v in (r['weekday_avg'] as List? ?? const [])) v is num ? v.toDouble() : (double.tryParse('$v') ?? 0),
            ],
            last7: r.integer('last7'),
            prev7: r.integer('prev7'),
          ),
      ],
      hours: [
        for (final r in j.mapList('busiest_hours')) HourLoad(r.integer('hour'), r.number('orders_per_day')),
      ],
    );
  }
}

/// One branch of the comparison (`get_branch_comparison`).
class BranchStats {
  const BranchStats({
    required this.branchId,
    this.nameEn,
    this.nameBn,
    this.orders = 0,
    this.sales = 0,
    this.averageOrder = 0,
    this.discounts = 0,
    this.cancelled = 0,
    this.cancelRate = 0,
    this.avgPrepMin,
    this.rating,
    this.reviews = 0,
  });

  final String branchId;
  final String? nameEn;
  final String? nameBn;
  final int orders;
  final double sales;
  final double averageOrder;
  final double discounts;
  final int cancelled;
  final double cancelRate;
  final double? avgPrepMin;
  final double? rating;
  final int reviews;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Branch');

  static List<BranchStats> listFrom(Object? data) {
    if (data is! Map) return const [];
    final j = Map<String, dynamic>.from(data);
    return [
      for (final r in j.mapList('branches'))
        BranchStats(
          branchId: r.str('branch_id') ?? '',
          nameEn: r.str('name_en'),
          nameBn: r.str('name_bn'),
          orders: r.integer('orders'),
          sales: r.number('sales'),
          averageOrder: r.number('average_order'),
          discounts: r.number('discounts'),
          cancelled: r.integer('cancelled'),
          cancelRate: r.number('cancel_rate'),
          avgPrepMin: r['avg_prep_min'] is num ? (r['avg_prep_min'] as num).toDouble() : null,
          rating: r['rating'] is num ? (r['rating'] as num).toDouble() : null,
          reviews: r.integer('reviews'),
        ),
    ];
  }
}

/// `get_sales_trend`: the last days for the Home card.
class SalesTrend {
  const SalesTrend({this.days = const [], this.sales = 0, this.previousSales = 0});

  final List<ReportBucket> days;
  final double sales;
  final double previousSales;

  static SalesTrend parse(Object? data) {
    if (data is! Map) return const SalesTrend();
    final j = Map<String, dynamic>.from(data);
    return SalesTrend(
      days: ReportBucket.listFrom(j, 'days', 'date'),
      sales: j.number('sales'),
      previousSales: j.number('previous_sales'),
    );
  }
}
