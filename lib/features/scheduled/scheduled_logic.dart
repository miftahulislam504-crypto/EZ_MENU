import '../../core/logic/hours.dart';
import '../ordering/order_models.dart';
import 'scheduled_models.dart';

/// The statuses in which the time of an order may still be moved by staff
/// (the same rule as `reschedule_order_staff`).
bool canRescheduleStatus(String status) =>
    status == OrderStatus.pendingPayment || status == OrderStatus.fresh || status == OrderStatus.confirmed;

/// The next quarter hour at or after [time], with seconds dropped. Orders are
/// booked in quarter hours.
DateTime roundUpQuarter(DateTime time) {
  final local = time.toLocal();
  final whole = DateTime(local.year, local.month, local.day, local.hour, local.minute);
  final exact = local.second == 0 && local.millisecond == 0 && local.microsecond == 0;
  if (whole.minute % 15 == 0 && exact) return whole;
  return whole.add(Duration(minutes: 15 - whole.minute % 15));
}

/// The start of the quarter hour that holds [time] (device time).
DateTime quarterStart(DateTime time) {
  final t = time.toLocal();
  return DateTime(t.year, t.month, t.day, t.hour, t.minute - t.minute % 15);
}

/// Orders already booked in the quarter hour of [time].
int slotCount(ScheduledBoard board, DateTime time, {String? excludeOrderId}) {
  final key = quarterStart(time);
  var total = 0;
  for (final slot in board.slots) {
    if (quarterStart(slot.slot) == key) total += slot.count;
  }
  if (excludeOrderId != null) {
    for (final order in board.orders) {
      if (order.id == excludeOrderId && quarterStart(order.scheduledFor) == key && total > 0) total -= 1;
    }
  }
  return total;
}

enum SlotState { free, busy, full }

/// How full a quarter hour is: busy from three quarters of the limit, full at
/// the limit. Without a limit it is always free.
SlotState slotState(int count, int capacity) {
  if (capacity <= 0) return SlotState.free;
  if (count >= capacity) return SlotState.full;
  if (count * 4 >= capacity * 3) return SlotState.busy;
  return SlotState.free;
}

String slotStateText(int count, int capacity) {
  if (capacity <= 0) return count == 1 ? '1 order' : '$count orders';
  return '$count of $capacity booked';
}

/// One day of the scheduled list.
class ScheduleDay {
  const ScheduleDay({required this.day, required this.label, required this.orders});

  final DateTime day;
  final String label;
  final List<ScheduledOrder> orders;
}

DateTime dayOf(DateTime time) {
  final t = time.toLocal();
  return DateTime(t.year, t.month, t.day);
}

/// "Today", "Tomorrow" or "Wed 2 Dec".
String dayLabel(DateTime day, DateTime now) {
  final today = dayOf(now);
  final diff = dayOf(day).difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${weekdayName(day.weekday, short: true)} ${day.day} ${months[day.month - 1]}';
}

/// Orders grouped by day, earliest first, and by time within the day.
List<ScheduleDay> groupByDay(Iterable<ScheduledOrder> orders, DateTime now) {
  final sorted = orders.toList()..sort((a, b) => a.scheduledFor.compareTo(b.scheduledFor));
  final days = <DateTime, List<ScheduledOrder>>{};
  for (final order in sorted) {
    days.putIfAbsent(dayOf(order.scheduledFor), () => <ScheduledOrder>[]).add(order);
  }
  return [
    for (final entry in days.entries)
      ScheduleDay(day: entry.key, label: dayLabel(entry.key, now), orders: entry.value),
  ];
}

/// The booking starts within [minutes] (or is already late).
bool startsSoon(ScheduledOrder order, DateTime now, {int minutes = 60}) =>
    order.scheduledFor.difference(now).inMinutes <= minutes;

/// What is wrong with a new time for an order, or null when it is fine.
String? rescheduleProblem(DateTime? time, DateTime now, {DateTime? current}) {
  if (time == null) return 'Choose a new time.';
  if (!time.isAfter(now)) return 'Choose a time in the future.';
  if (current != null && time.difference(current).inMinutes.abs() < 1) {
    return 'That is the time the order already has.';
  }
  return null;
}

/// How many orders start in each hour of a day, for the busy-hours strip.
Map<int, int> ordersPerHour(Iterable<ScheduledOrder> orders) {
  final out = <int, int>{};
  for (final order in orders) {
    final hour = order.scheduledFor.toLocal().hour;
    out[hour] = (out[hour] ?? 0) + 1;
  }
  return out;
}

/// The quarter hours of a day that have bookings, with their load, in time order.
List<SlotLoad> slotsOfDay(ScheduledBoard board, DateTime day) {
  final key = dayOf(day);
  final rows = [
    for (final slot in board.slots)
      if (dayOf(slot.slot) == key) slot,
  ];
  rows.sort((a, b) => a.slot.compareTo(b.slot));
  return rows;
}
