import '../../core/utils/json_utils.dart';

/// One delivery order on the board (`get_delivery_board`).
class DeliveryOrder {
  const DeliveryOrder({
    required this.id,
    required this.orderNo,
    required this.status,
    this.source,
    this.customerName,
    this.customerPhone,
    this.zone,
    this.district,
    this.thana,
    this.area,
    this.address,
    this.instructions,
    this.provider,
    this.total = 0,
    this.paymentMethod,
    this.paymentStatus = 'unpaid',
    this.amountDue = 0,
    this.riderId,
    this.riderName,
    this.riderPhone,
    this.deliveryRef,
    this.riderAssignedAt,
    this.placedAt,
    this.confirmedAt,
    this.readyAt,
    this.dispatchedAt,
    this.servedAt,
    this.scheduledFor,
    this.estimatedReadyAt,
    this.itemCount = 0,
  });

  final String id;
  final String orderNo;
  final String status;
  final String? source;
  final String? customerName;

  /// The address fields are null when the person may not see customer contacts.
  final String? customerPhone;
  final String? zone;
  final String? district;
  final String? thana;
  final String? area;
  final String? address;
  final String? instructions;

  /// The outside delivery service the branch uses, when there is one.
  final String? provider;
  final double total;
  final String? paymentMethod;
  final String paymentStatus;

  /// What the rider must collect at the door.
  final double amountDue;
  final String? riderId;
  final String? riderName;
  final String? riderPhone;
  final String? deliveryRef;
  final DateTime? riderAssignedAt;
  final DateTime? placedAt;
  final DateTime? confirmedAt;
  final DateTime? readyAt;
  final DateTime? dispatchedAt;
  final DateTime? servedAt;
  final DateTime? scheduledFor;
  final DateTime? estimatedReadyAt;
  final int itemCount;

  bool get hasRider => (riderName ?? '').trim().isNotEmpty;

  factory DeliveryOrder.fromJson(Map<String, dynamic> j) => DeliveryOrder(
        id: j.requireStr('id'),
        orderNo: j.str('order_no') ?? '',
        status: j.str('status') ?? 'confirmed',
        source: j.str('source'),
        customerName: j.str('customer_name'),
        customerPhone: j.str('customer_phone'),
        zone: j.str('zone'),
        district: j.str('district'),
        thana: j.str('thana'),
        area: j.str('area'),
        address: j.str('address'),
        instructions: j.str('instructions'),
        provider: j.str('provider'),
        total: j.number('total'),
        paymentMethod: j.str('payment_method'),
        paymentStatus: j.str('payment_status') ?? 'unpaid',
        amountDue: j.number('amount_due'),
        riderId: j.str('rider_id'),
        riderName: j.str('rider_name'),
        riderPhone: j.str('rider_phone'),
        deliveryRef: j.str('delivery_ref'),
        riderAssignedAt: j.date('rider_assigned_at'),
        placedAt: j.date('placed_at'),
        confirmedAt: j.date('confirmed_at'),
        readyAt: j.date('ready_at'),
        dispatchedAt: j.date('dispatched_at'),
        servedAt: j.date('served_at'),
        scheduledFor: j.date('scheduled_for'),
        estimatedReadyAt: j.date('estimated_ready_at'),
        itemCount: j.integer('item_count'),
      );
}

/// A person or courier who carries delivery orders.
class Rider {
  const Rider({
    required this.id,
    required this.name,
    this.phone,
    this.kind = RiderKind.own,
    this.providerName,
    this.note,
    this.isActive = true,
    this.branchId,
    this.activeOrders = 0,
    this.deliveredToday = 0,
  });

  final String id;
  final String name;
  final String? phone;

  /// `own` or `third_party`.
  final String kind;
  final String? providerName;
  final String? note;
  final bool isActive;

  /// Null means the rider works for every branch.
  final String? branchId;
  final int activeOrders;
  final int deliveredToday;

  bool get isThirdParty => kind == RiderKind.thirdParty;

  factory Rider.fromJson(Map<String, dynamic> j) => Rider(
        id: j.requireStr('id'),
        name: j.str('name') ?? 'Rider',
        phone: j.str('phone'),
        kind: j.str('kind') ?? RiderKind.own,
        providerName: j.str('provider_name'),
        note: j.str('note'),
        isActive: j.boolean('is_active', fallback: true),
        branchId: j.str('branch_id'),
        activeOrders: j.integer('active_orders'),
        deliveredToday: j.integer('delivered_today'),
      );
}

class RiderKind {
  const RiderKind._();

  static const String own = 'own';
  static const String thirdParty = 'third_party';

  static String label(String kind) => kind == thirdParty ? 'Courier service' : 'Own rider';
}

/// The delivery board: orders on the road, the riders, and what the person may do.
class DeliveryBoard {
  const DeliveryBoard({
    this.orders = const <DeliveryOrder>[],
    this.riders = const <Rider>[],
    this.canManage = false,
    this.canContacts = false,
    this.provider,
  });

  final List<DeliveryOrder> orders;
  final List<Rider> riders;
  final bool canManage;
  final bool canContacts;

  /// The outside delivery service of the branch (for example Pathao), if any.
  final String? provider;

  static DeliveryBoard? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    final can = j.jsonMap('can');
    return DeliveryBoard(
      orders: [for (final o in j.mapList('orders')) DeliveryOrder.fromJson(o)],
      riders: [for (final r in j.mapList('riders')) Rider.fromJson(r)],
      canManage: can.boolean('manage'),
      canContacts: can.boolean('contacts'),
      provider: j.str('provider'),
    );
  }
}

/// One rider's line in the delivery numbers.
class RiderStat {
  const RiderStat({required this.rider, this.deliveries = 0, this.avgMinutes});

  final String rider;
  final int deliveries;
  final double? avgMinutes;
}

/// Delivery numbers for a period (`get_delivery_stats`).
class DeliveryStats {
  const DeliveryStats({
    this.delivered = 0,
    this.avgDispatchToDoor,
    this.avgOrderToDoor,
    this.sales = 0,
    this.riders = const <RiderStat>[],
  });

  final int delivered;

  /// Minutes from the order leaving to it reaching the door.
  final double? avgDispatchToDoor;

  /// Minutes from the order being placed to it reaching the door.
  final double? avgOrderToDoor;
  final double sales;
  final List<RiderStat> riders;

  static DeliveryStats? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    final s = j.jsonMap('summary');
    return DeliveryStats(
      delivered: s.integer('delivered'),
      avgDispatchToDoor: s.numberOrNull('avg_dispatch_to_door_min'),
      avgOrderToDoor: s.numberOrNull('avg_order_to_door_min'),
      sales: s.number('sales'),
      riders: [
        for (final r in j.mapList('riders'))
          RiderStat(
            rider: r.str('rider') ?? 'Not recorded',
            deliveries: r.integer('deliveries'),
            avgMinutes: r.numberOrNull('avg_minutes'),
          ),
      ],
    );
  }
}

/// Which days the delivery numbers cover.
enum DeliveryRange { today, week, month }
