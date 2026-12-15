import '../ordering/order_labels.dart';
import '../orders/order_stats.dart';
import '../orders/order_summary.dart';

/// Plain rules behind the "Today" panel on Home. No Flutter imports, so they
/// are tested on their own.

/// One number in the "Right now" row.
class LiveTileData {
  const LiveTileData({required this.key, required this.label, required this.count, this.hint});

  final String key;
  final String label;
  final int count;
  final String? hint;
}

/// The four numbers a person running the floor wants first: orders waiting to
/// be accepted, orders in the kitchen, orders ready to hand over or on the
/// road, and orders with money still due.
List<LiveTileData> liveTiles(OrderStats stats) {
  final live = stats.live;
  return [
    LiveTileData(key: 'new', label: 'New', count: live.fresh, hint: 'Waiting to be accepted'),
    LiveTileData(key: 'kitchen', label: 'In kitchen', count: live.inKitchen, hint: 'Accepted or cooking'),
    LiveTileData(
      key: 'ready',
      label: 'Ready',
      count: live.ready + live.outForDelivery,
      hint: 'Ready or out for delivery',
    ),
    LiveTileData(key: 'unpaid', label: 'Unpaid', count: stats.unpaid, hint: 'Money still due'),
  ];
}

/// "1 new order has waited too long" and its plural.
String waitingText(int count) {
  if (count <= 0) return '';
  if (count == 1) return '1 new order has been waiting too long';
  return '$count new orders have been waiting too long';
}

/// One order type's share of today's orders.
class TypeShare {
  const TypeShare(this.type, this.count, this.fraction);

  final String type;
  final int count;

  /// 0 to 1, of all orders today.
  final double fraction;

  String get label => orderTypeLabel(type, bangla: false);
}

/// Order types with at least one order today, in a fixed order.
List<TypeShare> typeShares(OrdersByType byType) {
  final total = byType.total;
  if (total <= 0) return const <TypeShare>[];
  final all = <(String, int)>[
    ('dine_in', byType.dineIn),
    ('takeaway', byType.takeaway),
    ('delivery', byType.delivery),
  ];
  return [
    for (final entry in all)
      if (entry.$2 > 0) TypeShare(entry.$1, entry.$2, entry.$2 / total),
  ];
}

/// "Cash", "Mobile banking" and so on for the collected-today list.
String collectedMethodName(String key) => paymentMethodLabel(key, bangla: false);

/// The best sellers worth showing on Home (the server may send more).
List<BestSeller> topSellers(OrderStats stats, {int limit = 5}) => [
      for (final seller in stats.bestSellers)
        if (seller.quantity > 0 && seller.name.isNotEmpty) seller,
    ].take(limit).toList();

/// A number that changes whenever an order on the live board changes in a way
/// that moves Today's figures (a new order, a new status, a payment, an edited
/// total, an order leaving the board). Home reads its numbers again when this
/// changes, not on every refresh of the board.
int boardSignature(List<OrderSummary> orders) => Object.hashAll([
      for (final o in orders)
        Object.hash(o.id, o.status, o.paymentStatus, o.amountPaid, o.amountRefunded, o.total),
    ]);

/// "12 orders so far today" for the heading of the figures.
String ordersTodayText(int orders) {
  if (orders <= 0) return 'No orders yet today';
  if (orders == 1) return '1 order so far today';
  return '$orders orders so far today';
}
