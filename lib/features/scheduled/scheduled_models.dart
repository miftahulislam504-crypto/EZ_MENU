import '../../core/utils/json_utils.dart';

/// One order booked for a later time (`get_scheduled_orders`).
class ScheduledOrder {
  const ScheduledOrder({
    required this.id,
    required this.orderNo,
    required this.scheduledFor,
    this.orderType = 'takeaway',
    this.status = 'confirmed',
    this.rescheduledCount = 0,
    this.customerName,
    this.customerPhone,
    this.total = 0,
    this.paymentStatus = 'unpaid',
    this.source,
    this.itemCount = 0,
  });

  final String id;
  final String orderNo;
  final DateTime scheduledFor;
  final String orderType;
  final String status;
  final int rescheduledCount;
  final String? customerName;

  /// Null when the person may not see customer contacts.
  final String? customerPhone;
  final double total;
  final String paymentStatus;
  final String? source;
  final int itemCount;

  factory ScheduledOrder.fromJson(Map<String, dynamic> j) => ScheduledOrder(
        id: j.requireStr('id'),
        orderNo: j.str('order_no') ?? '',
        scheduledFor: j.date('scheduled_for') ?? DateTime.now(),
        orderType: j.str('order_type') ?? 'takeaway',
        status: j.str('status') ?? 'confirmed',
        rescheduledCount: j.integer('rescheduled_count'),
        customerName: j.str('customer_name'),
        customerPhone: j.str('customer_phone'),
        total: j.number('total'),
        paymentStatus: j.str('payment_status') ?? 'unpaid',
        source: j.str('source'),
        itemCount: j.integer('item_count'),
      );
}

/// How many orders are booked in one quarter hour.
class SlotLoad {
  const SlotLoad({required this.slot, required this.count});

  final DateTime slot;
  final int count;
}

/// The scheduled orders of a branch and how full each quarter hour is.
class ScheduledBoard {
  const ScheduledBoard({
    this.capacity = 0,
    this.orders = const <ScheduledOrder>[],
    this.slots = const <SlotLoad>[],
  });

  /// Orders one quarter hour can take. Zero means no limit.
  final int capacity;
  final List<ScheduledOrder> orders;
  final List<SlotLoad> slots;

  bool get hasLimit => capacity > 0;

  static ScheduledBoard? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    return ScheduledBoard(
      capacity: j.integer('capacity'),
      orders: [for (final o in j.mapList('orders')) ScheduledOrder.fromJson(o)],
      slots: [
        for (final s in j.mapList('slots'))
          if (s.date('slot') != null) SlotLoad(slot: s.date('slot')!, count: s.integer('count')),
      ],
    );
  }
}
