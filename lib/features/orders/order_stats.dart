import '../../core/utils/json_utils.dart';
import 'order_summary.dart';

/// Live counts of orders that still need work (`get_order_stats`, `live`).
class LiveCounts {
  const LiveCounts({
    this.fresh = 0,
    this.confirmed = 0,
    this.preparing = 0,
    this.ready = 0,
    this.outForDelivery = 0,
    this.served = 0,
  });

  final int fresh;
  final int confirmed;
  final int preparing;
  final int ready;
  final int outForDelivery;
  final int served;

  /// Everything still open, including orders served and waiting for payment.
  int get total => fresh + confirmed + preparing + ready + outForDelivery + served;

  /// Accepted or being cooked.
  int get inKitchen => confirmed + preparing;

  factory LiveCounts.fromJson(Map<String, dynamic> j) => LiveCounts(
        fresh: j.integer('new'),
        confirmed: j.integer('confirmed'),
        preparing: j.integer('preparing'),
        ready: j.integer('ready'),
        outForDelivery: j.integer('out_for_delivery'),
        served: j.integer('served'),
      );
}

/// Money collected today, by how it was paid (refunds taken off).
class CollectedToday {
  const CollectedToday({
    this.cash = 0,
    this.card = 0,
    this.mfs = 0,
    this.online = 0,
    this.other = 0,
    this.total = 0,
  });

  final double cash;
  final double card;
  final double mfs;
  final double online;
  final double other;
  final double total;

  /// Methods with money in them, in a fixed order, for the list on Home.
  List<MapEntry<String, double>> get nonZero => [
        if (cash.abs() >= 0.005) MapEntry('cash', cash),
        if (card.abs() >= 0.005) MapEntry('card', card),
        if (mfs.abs() >= 0.005) MapEntry('mfs', mfs),
        if (online.abs() >= 0.005) MapEntry('online', online),
        if (other.abs() >= 0.005) MapEntry('other', other),
      ];

  factory CollectedToday.fromJson(Map<String, dynamic> j) => CollectedToday(
        cash: j.number('cash'),
        card: j.number('card'),
        mfs: j.number('mfs'),
        online: j.number('online'),
        other: j.number('other'),
        total: j.number('total'),
      );
}

class OrdersByType {
  const OrdersByType({this.dineIn = 0, this.takeaway = 0, this.delivery = 0});

  final int dineIn;
  final int takeaway;
  final int delivery;

  int get total => dineIn + takeaway + delivery;

  factory OrdersByType.fromJson(Map<String, dynamic> j) => OrdersByType(
        dineIn: j.integer('dine_in'),
        takeaway: j.integer('takeaway'),
        delivery: j.integer('delivery'),
      );
}

class BestSeller {
  const BestSeller({this.itemId, this.nameEn, this.nameBn, this.quantity = 0, this.revenue = 0});

  final String? itemId;
  final String? nameEn;
  final String? nameBn;
  final int quantity;
  final double revenue;

  String get name {
    final en = nameEn?.trim() ?? '';
    return en.isNotEmpty ? en : (nameBn?.trim() ?? '');
  }

  factory BestSeller.fromJson(Map<String, dynamic> j) => BestSeller(
        itemId: j.str('item_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        quantity: j.integer('quantity'),
        revenue: j.number('revenue'),
      );
}

/// The numbers on Home (`get_order_stats`): today in the business's time
/// zone, plus what is happening right now.
class OrderStats {
  const OrderStats({
    this.live = const LiveCounts(),
    this.unpaid = 0,
    this.waitingTooLong = 0,
    this.orders = 0,
    this.sales = 0,
    this.cancelled = 0,
    this.averageOrder = 0,
    this.byType = const OrdersByType(),
    this.collected = const CollectedToday(),
    this.bestSellers = const <BestSeller>[],
    this.recent = const <OrderSummary>[],
  });

  static const OrderStats empty = OrderStats();

  final LiveCounts live;

  /// Open orders with money still due.
  final int unpaid;

  /// New orders that waited longer than the branch's alert time.
  final int waitingTooLong;
  final int orders;
  final double sales;
  final int cancelled;
  final double averageOrder;
  final OrdersByType byType;
  final CollectedToday collected;
  final List<BestSeller> bestSellers;
  final List<OrderSummary> recent;

  /// Nothing has happened today and nothing is open.
  bool get isQuiet => orders == 0 && cancelled == 0 && live.total == 0;

  /// Null when the server said the business was not found.
  static OrderStats? tryParse(Object? json) {
    if (json is! Map) return null;
    final j = Map<String, dynamic>.from(json);
    if (j.containsKey('error')) return null;
    final today = j.jsonMap('today');
    return OrderStats(
      live: LiveCounts.fromJson(j.jsonMap('live')),
      unpaid: j.integer('unpaid'),
      waitingTooLong: j.integer('waiting_too_long'),
      orders: today.integer('orders'),
      sales: today.number('sales'),
      cancelled: today.integer('cancelled'),
      averageOrder: today.number('average_order'),
      byType: OrdersByType.fromJson(today.jsonMap('by_type')),
      collected: CollectedToday.fromJson(today.jsonMap('collected')),
      bestSellers: [for (final b in j.mapList('best_sellers')) BestSeller.fromJson(b)],
      recent: [for (final r in j.mapList('recent')) OrderSummary.fromRecent(r)],
    );
  }
}
