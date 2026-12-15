import 'kitchen_models.dart';

/// Rules of the kitchen display that need no screen: how late a ticket is,
/// which column it belongs in, and what the next tap does. Kept free of
/// Flutter so it can be tested on its own.

/// How a ticket stands against its time limit.
enum Urgency { onTime, dueSoon, late, ready }

/// The kitchen display columns.
enum KitchenColumn { fresh, preparing, ready }

/// Difference between the server clock and this device when the board was
/// read. Adding it to the device time gives the server time, so a phone with a
/// wrong clock does not show every ticket as late.
Duration clockSkew({DateTime? serverTime, DateTime? fetchedAt}) {
  if (serverTime == null || fetchedAt == null) return Duration.zero;
  return serverTime.difference(fetchedAt);
}

/// Whole minutes from [from] to [now], never below zero.
int minutesSince(DateTime? from, DateTime now) {
  if (from == null) return 0;
  final diff = now.difference(from);
  return diff.isNegative ? 0 : diff.inMinutes;
}

/// "Just now", "7 min", "1 h 05 min".
String elapsedText(int minutes) {
  if (minutes <= 0) return 'Just now';
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')} min';
}

/// How the ticket stands. A ticket turns "due soon" in the last quarter of its
/// time limit (at least two minutes), and "late" once the limit has passed.
Urgency ticketUrgency(KitchenTicket ticket, DateTime now, {bool ready = false}) {
  if (ready || ticket.status == 'ready') return Urgency.ready;
  final due = ticket.dueAt;
  if (due == null) return Urgency.onTime;
  if (!now.isBefore(due)) return Urgency.late;
  final limit = ticket.thresholdMin ?? 0;
  var warn = (limit / 4).ceil();
  if (warn < 2) warn = 2;
  if (!now.isBefore(due.subtract(Duration(minutes: warn)))) return Urgency.dueSoon;
  return Urgency.onTime;
}

/// "Late by 4 min" or "Due in 6 min". Empty for a ticket without a limit.
String dueText(KitchenTicket ticket, DateTime now) {
  final due = ticket.dueAt;
  if (due == null || ticket.status == 'ready') return '';
  if (!now.isBefore(due)) {
    final late = now.difference(due).inMinutes;
    return late <= 0 ? 'Due now' : 'Late by ${elapsedText(late)}';
  }
  final left = (due.difference(now).inSeconds + 59) ~/ 60;
  return 'Due in ${elapsedText(left)}';
}

/// Priority tickets first, then the one that has waited longest.
List<KitchenTicket> sortTickets(Iterable<KitchenTicket> tickets) {
  final list = List<KitchenTicket>.of(tickets);
  list.sort((a, b) {
    if (a.priority != b.priority) return a.priority ? -1 : 1;
    final ta = a.receivedAt;
    final tb = b.receivedAt;
    if (ta == null && tb == null) return a.orderNo.compareTo(b.orderNo);
    if (ta == null) return 1;
    if (tb == null) return -1;
    final byTime = ta.compareTo(tb);
    return byTime != 0 ? byTime : a.orderNo.compareTo(b.orderNo);
  });
  return list;
}

/// Where the ticket sits. With [itemMode] the dishes decide (so a station sees
/// its own dishes only); otherwise the order status does.
KitchenColumn columnOf(KitchenTicket ticket, {required bool itemMode}) {
  if (ticket.status == 'ready') return KitchenColumn.ready;
  if (!itemMode || ticket.items.isEmpty) {
    return ticket.status == 'preparing' ? KitchenColumn.preparing : KitchenColumn.fresh;
  }
  if (ticket.items.every((i) => i.isDone)) return KitchenColumn.ready;
  if (ticket.status == 'preparing' ||
      ticket.items.any((i) => i.itemStatus != ItemStatus.pending)) {
    return KitchenColumn.preparing;
  }
  return KitchenColumn.fresh;
}

/// The board split into its three columns, each sorted.
class KitchenColumns {
  const KitchenColumns({
    this.fresh = const <KitchenTicket>[],
    this.preparing = const <KitchenTicket>[],
    this.ready = const <KitchenTicket>[],
  });

  final List<KitchenTicket> fresh;
  final List<KitchenTicket> preparing;
  final List<KitchenTicket> ready;

  int get total => fresh.length + preparing.length + ready.length;

  List<KitchenTicket> of(KitchenColumn column) {
    switch (column) {
      case KitchenColumn.fresh:
        return fresh;
      case KitchenColumn.preparing:
        return preparing;
      case KitchenColumn.ready:
        return ready;
    }
  }
}

KitchenColumns splitColumns(Iterable<KitchenTicket> tickets, {required bool itemMode}) {
  final fresh = <KitchenTicket>[];
  final preparing = <KitchenTicket>[];
  final ready = <KitchenTicket>[];
  for (final t in tickets) {
    switch (columnOf(t, itemMode: itemMode)) {
      case KitchenColumn.fresh:
        fresh.add(t);
      case KitchenColumn.preparing:
        preparing.add(t);
      case KitchenColumn.ready:
        ready.add(t);
    }
  }
  return KitchenColumns(
    fresh: sortTickets(fresh),
    preparing: sortTickets(preparing),
    ready: sortTickets(ready),
  );
}

/// Tickets still on the stove that are past their limit.
int lateCount(Iterable<KitchenTicket> tickets, DateTime now) =>
    tickets.where((t) => ticketUrgency(t, now) == Urgency.late).length;

/// Keeps only the tickets that have at least one dish for [stationId].
/// The database already filters when asked; this covers a board read before
/// the station was chosen.
List<KitchenTicket> forStation(Iterable<KitchenTicket> tickets, String? stationId) {
  if (stationId == null) return List<KitchenTicket>.of(tickets);
  final out = <KitchenTicket>[];
  for (final t in tickets) {
    final items = t.items.where((i) => i.stationId == stationId).toList();
    if (items.isEmpty) continue;
    out.add(t.copyWith(items: items));
  }
  return out;
}

/// One move of a whole ticket: either the order status (without dish
/// tracking) or the status of the listed dishes.
class TicketAction {
  const TicketAction({
    required this.label,
    required this.doneText,
    this.orderStatus,
    this.itemIds = const <String>[],
    this.itemStatus,
  });

  final String label;
  final String doneText;

  /// Set when the order itself is moved.
  final String? orderStatus;

  /// Set when the dishes are moved.
  final List<String> itemIds;
  final String? itemStatus;

  bool get movesItems => itemStatus != null;
}

/// What the main button of a ticket does. Null for a ticket that is ready.
TicketAction? ticketAction(KitchenTicket ticket, {required bool itemMode}) {
  final column = columnOf(ticket, itemMode: itemMode);
  if (column == KitchenColumn.ready) return null;
  if (column == KitchenColumn.fresh) {
    if (itemMode) {
      final ids = [
        for (final i in ticket.items)
          if (i.itemStatus == ItemStatus.pending) i.id,
      ];
      if (ids.isNotEmpty) {
        return TicketAction(
          label: 'Start preparing',
          doneText: 'Started',
          itemIds: ids,
          itemStatus: ItemStatus.preparing,
        );
      }
    }
    return const TicketAction(
      label: 'Start preparing',
      doneText: 'Started',
      orderStatus: 'preparing',
    );
  }
  if (itemMode) {
    final ids = [
      for (final i in ticket.items)
        if (!i.isDone) i.id,
    ];
    if (ids.isNotEmpty) {
      return TicketAction(
        label: 'Mark all ready',
        doneText: 'Marked ready',
        itemIds: ids,
        itemStatus: ItemStatus.ready,
      );
    }
  }
  return const TicketAction(
    label: 'Mark ready',
    doneText: 'Marked ready',
    orderStatus: 'ready',
  );
}

/// The status a dish moves to on the next tap. Null once it is ready.
String? nextItemStatus(String status) {
  switch (status) {
    case ItemStatus.pending:
      return ItemStatus.preparing;
    case ItemStatus.preparing:
      return ItemStatus.ready;
  }
  return null;
}

/// The status a dish returns to when a tap was a mistake.
String? previousItemStatus(String status) {
  switch (status) {
    case ItemStatus.ready:
      return ItemStatus.preparing;
    case ItemStatus.preparing:
      return ItemStatus.pending;
  }
  return null;
}

String itemActionLabel(String status) {
  switch (status) {
    case ItemStatus.pending:
      return 'Start';
    case ItemStatus.preparing:
      return 'Ready';
  }
  return '';
}

String itemStatusText(String status) {
  switch (status) {
    case ItemStatus.pending:
      return 'Waiting';
    case ItemStatus.preparing:
      return 'Preparing';
    case ItemStatus.ready:
      return 'Ready';
    case ItemStatus.served:
      return 'Served';
  }
  return status;
}

/// "2 of 3 dishes ready" for a ticket whose dishes are tracked.
String progressText(KitchenTicket ticket) {
  final total = ticket.items.length;
  final done = ticket.items.where((i) => i.isDone).length;
  return '$done of $total ${total == 1 ? 'dish' : 'dishes'} ready';
}

/// Applies a dish status change on the screen before the server confirms it.
List<KitchenTicket> applyItemStatus(
  List<KitchenTicket> tickets,
  Set<String> itemIds,
  String status,
) {
  return [
    for (final t in tickets)
      if (t.items.any((i) => itemIds.contains(i.id)))
        t.copyWith(items: [
          for (final i in t.items) itemIds.contains(i.id) ? i.copyWith(itemStatus: status) : i,
        ])
      else
        t,
  ];
}

/// Applies an order status change on the screen before the server confirms it.
List<KitchenTicket> applyOrderStatus(List<KitchenTicket> tickets, String orderId, String status) {
  return [
    for (final t in tickets) t.id == orderId ? t.copyWith(status: status) : t,
  ];
}

/// Orders waiting to be started, the number on the Kitchen tab. Scheduled
/// orders count only once they are close enough to be on the board.
int kitchenQueueCount(
  Iterable<({String status, DateTime? scheduledFor})> orders,
  DateTime now, {
  int leadMin = 60,
}) {
  var n = 0;
  for (final o in orders) {
    if (o.status != 'confirmed') continue;
    final at = o.scheduledFor;
    if (at != null && at.isAfter(now.add(Duration(minutes: leadMin)))) continue;
    n++;
  }
  return n;
}

/// "Wed 7:30 pm" style label for a scheduled time, in the device time zone.
String scheduledText(DateTime at) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final local = at.toLocal();
  final h12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final suffix = local.hour < 12 ? 'am' : 'pm';
  final mm = local.minute.toString().padLeft(2, '0');
  return '${days[local.weekday - 1]} $h12:$mm $suffix';
}

/// A short phrase for the average of a number of minutes: "12.5 min", or a
/// dash when there is no data.
String minutesText(double? minutes) {
  if (minutes == null) return '-';
  if (minutes >= 100) return '${minutes.round()} min';
  final rounded = (minutes * 10).round() / 10;
  final text = rounded == rounded.roundToDouble() ? rounded.toInt().toString() : rounded.toString();
  return '$text min';
}

/// "7 pm" label for an hour of the day (0 to 23).
String hourText(int hour) {
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  return '$h12 ${hour < 12 ? 'am' : 'pm'}';
}
