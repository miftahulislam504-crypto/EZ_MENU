import '../../core/logic/bd_phone.dart';
import '../kitchen/kitchen_logic.dart';
import 'delivery_models.dart';

/// The lanes of the delivery board, in the order an order moves through them.
enum DeliveryLane { preparing, ready, onTheRoad, delivered }

String laneTitle(DeliveryLane lane) {
  switch (lane) {
    case DeliveryLane.preparing:
      return 'In the kitchen';
    case DeliveryLane.ready:
      return 'Ready to go';
    case DeliveryLane.onTheRoad:
      return 'On the road';
    case DeliveryLane.delivered:
      return 'Delivered';
  }
}

String laneEmpty(DeliveryLane lane) {
  switch (lane) {
    case DeliveryLane.preparing:
      return 'Nothing is being cooked for delivery.';
    case DeliveryLane.ready:
      return 'No order is waiting for a rider.';
    case DeliveryLane.onTheRoad:
      return 'No order is out right now.';
    case DeliveryLane.delivered:
      return 'Nothing delivered in the last 12 hours.';
  }
}

DeliveryLane laneOf(DeliveryOrder order) {
  switch (order.status) {
    case 'ready':
      return DeliveryLane.ready;
    case 'out_for_delivery':
      return DeliveryLane.onTheRoad;
    case 'served':
    case 'completed':
      return DeliveryLane.delivered;
  }
  return DeliveryLane.preparing;
}

/// Orders in each lane. Open lanes are oldest first; delivered is newest first.
Map<DeliveryLane, List<DeliveryOrder>> groupByLane(Iterable<DeliveryOrder> orders) {
  final out = {for (final lane in DeliveryLane.values) lane: <DeliveryOrder>[]};
  for (final order in orders) {
    out[laneOf(order)]!.add(order);
  }
  DateTime key(DeliveryOrder o) => o.scheduledFor ?? o.placedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
  for (final lane in DeliveryLane.values) {
    out[lane]!.sort((a, b) => lane == DeliveryLane.delivered ? key(b).compareTo(key(a)) : key(a).compareTo(key(b)));
  }
  return out;
}

/// The order is cooking or waiting and nobody is chosen to carry it yet.
bool needsRider(DeliveryOrder order) => !order.hasRider && laneOf(order) != DeliveryLane.delivered && laneOf(order) != DeliveryLane.onTheRoad;

/// A rider may be chosen (or changed) while the order is still with the restaurant.
bool canChooseRider(DeliveryOrder order) =>
    const {'confirmed', 'preparing', 'ready', 'out_for_delivery'}.contains(order.status);

/// The order can leave: it is ready and has a rider.
bool canSendOut(DeliveryOrder order) => order.status == 'ready' && order.hasRider;

bool canMarkDelivered(DeliveryOrder order) => order.status == 'out_for_delivery';

/// Orders that are late, with the reason in words, or null when all is well.
String? delayText(DeliveryOrder order, DateTime now, {int roadMinutes = 45, int waitMinutes = 10}) {
  switch (laneOf(order)) {
    case DeliveryLane.onTheRoad:
      final out = minutesSince(order.dispatchedAt, now);
      return out > roadMinutes ? 'Out for ${elapsedText(out)}' : null;
    case DeliveryLane.ready:
      final waited = minutesSince(order.readyAt, now);
      return waited > waitMinutes ? 'Waiting ${elapsedText(waited)}' : null;
    case DeliveryLane.preparing:
    case DeliveryLane.delivered:
      return null;
  }
}

String _ago(int minutes) => minutes <= 0 ? 'just now' : '${elapsedText(minutes)} ago';

/// "In the kitchen for 9 min", "Ready 4 min ago", "Out for 12 min", "Delivered just now".
String progressText(DeliveryOrder order, DateTime now) {
  switch (laneOf(order)) {
    case DeliveryLane.preparing:
      final minutes = minutesSince(order.confirmedAt ?? order.placedAt, now);
      return minutes <= 0 ? 'Just sent to the kitchen' : 'In the kitchen for ${elapsedText(minutes)}';
    case DeliveryLane.ready:
      return 'Ready ${_ago(minutesSince(order.readyAt, now))}';
    case DeliveryLane.onTheRoad:
      final minutes = minutesSince(order.dispatchedAt, now);
      return minutes <= 0 ? 'Just left' : 'Out for ${elapsedText(minutes)}';
    case DeliveryLane.delivered:
      return 'Delivered ${_ago(minutesSince(order.servedAt, now))}';
  }
}

/// The address as one line for a card.
String addressLine(DeliveryOrder order) {
  final parts = <String>[
    for (final value in [order.address, order.area, order.thana, order.district])
      if ((value ?? '').trim().isNotEmpty) value!.trim(),
  ];
  return parts.join(', ');
}

/// Cash the rider must collect, or null when the order is paid.
double? cashToCollect(DeliveryOrder order) => order.amountDue > 0.004 ? order.amountDue : null;

/// "2 on the road", "Free", "1 delivered today".
String riderLoadText(Rider rider) {
  if (rider.activeOrders == 0 && rider.deliveredToday == 0) return 'Free';
  final parts = <String>[
    if (rider.activeOrders > 0) '${rider.activeOrders} active',
    if (rider.deliveredToday > 0) '${rider.deliveredToday} delivered today',
  ];
  return parts.join(', ');
}

/// Riders that can be chosen, the ones with fewest active orders first.
List<Rider> chooseableRiders(Iterable<Rider> riders) {
  final out = [for (final r in riders) if (r.isActive) r];
  out.sort((a, b) {
    final byLoad = a.activeOrders.compareTo(b.activeOrders);
    return byLoad != 0 ? byLoad : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return out;
}

/// Wording for what is wrong with a rider form, or null when it can be saved.
String? riderProblem({required String name, String phone = '', String kind = RiderKind.own, String provider = ''}) {
  if (name.trim().isEmpty) return 'Enter a name.';
  final number = phone.trim();
  if (number.isNotEmpty && !BdPhone.isValid(number)) return 'The mobile number should look like 01XXXXXXXXX.';
  if (kind == RiderKind.thirdParty && provider.trim().isEmpty) return 'Enter the courier service name.';
  return null;
}

/// "42 min" for a number of minutes, or a dash when nothing was recorded.
String averageText(double? minutes) {
  if (minutes == null) return '-';
  return elapsedText(minutes.round());
}

/// The start of the period for a range, at midnight device time.
DateTime rangeStart(DeliveryRange range, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  switch (range) {
    case DeliveryRange.today:
      return today;
    case DeliveryRange.week:
      return today.subtract(const Duration(days: 6));
    case DeliveryRange.month:
      return today.subtract(const Duration(days: 29));
  }
}

/// Count of orders that still need the restaurant's attention on the board.
int boardAttention(Iterable<DeliveryOrder> orders) {
  var total = 0;
  for (final order in orders) {
    final lane = laneOf(order);
    if (lane == DeliveryLane.ready || (lane == DeliveryLane.preparing && !order.hasRider)) total++;
  }
  return total;
}
