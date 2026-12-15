import '../../core/logic/bd_phone.dart';
import '../../core/utils/json_utils.dart';
import '../ordering/order_models.dart';

/// One line of an order as the board shows it ("2 x Beef burger").
class OrderLinePreview {
  const OrderLinePreview({this.nameEn, this.nameBn, this.quantity = 1});

  final String? nameEn;
  final String? nameBn;
  final int quantity;

  String get name {
    final en = nameEn?.trim() ?? '';
    final bn = nameBn?.trim() ?? '';
    if (en.isNotEmpty) return en;
    return bn;
  }
}

/// An order as a row of the live board or of the history list. The full order
/// (customer, items with choices, payments, timeline) is loaded by
/// `get_order_view` when a row is opened.
class OrderSummary {
  const OrderSummary({
    required this.id,
    required this.orderNo,
    required this.orderType,
    required this.status,
    this.source = 'customer',
    this.branchId,
    this.tableName,
    this.customerName,
    this.customerPhone,
    this.note,
    this.deliveryArea,
    this.scheduledFor,
    this.estimatedReadyAt,
    this.placedAt,
    this.total = 0,
    this.currency = 'BDT',
    this.paymentMethod = 'cash',
    this.paymentStatus = 'unpaid',
    this.amountPaid = 0,
    this.amountRefunded = 0,
    this.cancelReason,
    this.lines = const <OrderLinePreview>[],
  });

  final String id;
  final String orderNo;
  final String orderType;
  final String status;
  final String source;
  final String? branchId;
  final String? tableName;
  final String? customerName;
  final String? customerPhone;
  final String? note;
  final String? deliveryArea;
  final DateTime? scheduledFor;
  final DateTime? estimatedReadyAt;
  final DateTime? placedAt;
  final double total;
  final String currency;
  final String paymentMethod;
  final String paymentStatus;
  final double amountPaid;
  final double amountRefunded;
  final String? cancelReason;
  final List<OrderLinePreview> lines;

  /// Columns to ask for, including the order lines that still count.
  static const String selectColumns = 'id, order_no, order_type, status, source, branch_id, '
      'table_name, customer_name, customer_phone, note, delivery_area, scheduled_for, '
      'estimated_ready_at, placed_at, total, currency, payment_method, payment_status, '
      'amount_paid, amount_refunded, cancel_reason, '
      'order_items(name_en, name_bn, quantity, is_voided)';

  factory OrderSummary.fromRow(Map<String, dynamic> j) {
    final lines = <OrderLinePreview>[];
    for (final raw in j.mapList('order_items')) {
      if (raw.boolean('is_voided')) continue;
      lines.add(OrderLinePreview(
        nameEn: raw.str('name_en'),
        nameBn: raw.str('name_bn'),
        quantity: raw.integer('quantity', fallback: 1),
      ));
    }
    return OrderSummary(
      id: j.requireStr('id'),
      orderNo: j.requireStr('order_no'),
      orderType: j.str('order_type') ?? 'takeaway',
      status: j.str('status') ?? OrderStatus.fresh,
      source: j.str('source') ?? 'customer',
      branchId: j.str('branch_id'),
      tableName: j.str('table_name'),
      customerName: j.str('customer_name'),
      customerPhone: j.str('customer_phone'),
      note: j.str('note'),
      deliveryArea: j.str('delivery_area'),
      scheduledFor: j.date('scheduled_for'),
      estimatedReadyAt: j.date('estimated_ready_at'),
      placedAt: j.date('placed_at'),
      total: j.number('total'),
      currency: j.str('currency') ?? 'BDT',
      paymentMethod: j.str('payment_method') ?? 'cash',
      paymentStatus: j.str('payment_status') ?? 'unpaid',
      amountPaid: j.number('amount_paid'),
      amountRefunded: j.number('amount_refunded'),
      cancelReason: j.str('cancel_reason'),
      lines: lines,
    );
  }

  /// A row built from the stats function's `recent` list (fewer columns).
  factory OrderSummary.fromRecent(Map<String, dynamic> j) => OrderSummary(
        id: j.requireStr('id'),
        orderNo: j.requireStr('order_no'),
        orderType: j.str('order_type') ?? 'takeaway',
        status: j.str('status') ?? OrderStatus.fresh,
        tableName: j.str('table_name'),
        customerName: j.str('customer_name'),
        placedAt: j.date('placed_at'),
        total: j.number('total'),
        currency: j.str('currency') ?? 'BDT',
        paymentStatus: j.str('payment_status') ?? 'unpaid',
      );

  int get orderNoValue => int.tryParse(orderNo) ?? 0;

  int get itemCount => lines.fold<int>(0, (sum, line) => sum + line.quantity);

  /// What the customer still owes (never negative).
  double get amountDue {
    final due = total - amountPaid + amountRefunded;
    return due < 0.005 ? 0 : due;
  }

  bool get hasDue => amountDue >= 0.005;
  bool get isFinal => OrderStatus.isFinal(status);
  bool get isScheduled => scheduledFor != null;
  bool get hasNote => (note ?? '').trim().isNotEmpty;

  /// When the kitchen should start thinking about it.
  DateTime? get dueTime => scheduledFor ?? placedAt;

  OrderSummary copyWith({String? status}) => OrderSummary(
        id: id,
        orderNo: orderNo,
        orderType: orderType,
        status: status ?? this.status,
        source: source,
        branchId: branchId,
        tableName: tableName,
        customerName: customerName,
        customerPhone: customerPhone,
        note: note,
        deliveryArea: deliveryArea,
        scheduledFor: scheduledFor,
        estimatedReadyAt: estimatedReadyAt,
        placedAt: placedAt,
        total: total,
        currency: currency,
        paymentMethod: paymentMethod,
        paymentStatus: paymentStatus,
        amountPaid: amountPaid,
        amountRefunded: amountRefunded,
        cancelReason: cancelReason,
        lines: lines,
      );
}

// ---- lanes of the live board ------------------------------------------------------------

/// The columns of the live board, in the order work flows through them.
enum OrderLane { fresh, accepted, preparing, ready, onTheWay, served, awaitingPayment }

/// Statuses the live board shows.
const List<String> liveStatuses = [
  OrderStatus.pendingPayment,
  OrderStatus.fresh,
  OrderStatus.confirmed,
  OrderStatus.preparing,
  OrderStatus.ready,
  OrderStatus.outForDelivery,
  OrderStatus.served,
];

/// Statuses of the history list.
const List<String> finishedStatuses = [
  OrderStatus.completed,
  OrderStatus.cancelled,
  OrderStatus.rejected,
];

OrderLane? laneOf(String status) {
  switch (status) {
    case OrderStatus.fresh:
      return OrderLane.fresh;
    case OrderStatus.confirmed:
      return OrderLane.accepted;
    case OrderStatus.preparing:
      return OrderLane.preparing;
    case OrderStatus.ready:
      return OrderLane.ready;
    case OrderStatus.outForDelivery:
      return OrderLane.onTheWay;
    case OrderStatus.served:
      return OrderLane.served;
    case OrderStatus.pendingPayment:
      return OrderLane.awaitingPayment;
  }
  return null;
}

String laneLabel(OrderLane lane) {
  switch (lane) {
    case OrderLane.fresh:
      return 'New';
    case OrderLane.accepted:
      return 'Accepted';
    case OrderLane.preparing:
      return 'Preparing';
    case OrderLane.ready:
      return 'Ready';
    case OrderLane.onTheWay:
      return 'On the way';
    case OrderLane.served:
      return 'Served';
    case OrderLane.awaitingPayment:
      return 'Awaiting payment';
  }
}

/// Where a lane's empty state sends the person's eyes.
String laneEmptyText(OrderLane lane) {
  switch (lane) {
    case OrderLane.fresh:
      return 'No new orders';
    case OrderLane.accepted:
      return 'Nothing waiting to start';
    case OrderLane.preparing:
      return 'Nothing in the kitchen';
    case OrderLane.ready:
      return 'Nothing ready';
    case OrderLane.onTheWay:
      return 'No deliveries on the way';
    case OrderLane.served:
      return 'Nothing waiting for payment';
    case OrderLane.awaitingPayment:
      return 'No orders waiting for online payment';
  }
}

// ---- filters --------------------------------------------------------------------------------

/// What the person narrowed the board or list down to.
class OrderFilter {
  const OrderFilter({this.type, this.unpaidOnly = false, this.query = ''});

  /// `dine_in`, `takeaway`, `delivery`, or null for all.
  final String? type;
  final bool unpaidOnly;
  final String query;

  bool get isActive => type != null || unpaidOnly || query.trim().isNotEmpty;

  OrderFilter copyWith({
    Object? type = _keep,
    bool? unpaidOnly,
    String? query,
  }) =>
      OrderFilter(
        type: identical(type, _keep) ? this.type : type as String?,
        unpaidOnly: unpaidOnly ?? this.unpaidOnly,
        query: query ?? this.query,
      );
}

const Object _keep = Object();

/// True when [order] matches a typed search: the order number (with or
/// without #), the customer's name, phone number (any digits, Bangla or
/// English) or the table.
bool matchesQuery(OrderSummary order, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final bare = q.startsWith('#') ? q.substring(1).trim() : q;
  final digits = BdPhone.asciiDigits(bare).replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isNotEmpty && digits == BdPhone.asciiDigits(bare).trim()) {
    if (order.orderNo == digits) return true;
    final phone = BdPhone.asciiDigits(order.customerPhone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (phone.contains(digits)) return true;
  }
  bool has(String? text) => (text ?? '').toLowerCase().contains(bare);
  return has(order.customerName) || has(order.tableName) || order.orderNo.contains(bare);
}

List<OrderSummary> applyFilter(List<OrderSummary> orders, OrderFilter filter) {
  return [
    for (final order in orders)
      if ((filter.type == null || order.orderType == filter.type) &&
          (!filter.unpaidOnly || (order.hasDue && order.status != OrderStatus.pendingPayment)) &&
          matchesQuery(order, filter.query))
        order,
  ];
}

/// Oldest first: the order that has waited longest is at the top. Scheduled
/// orders sort by the time they are wanted.
List<OrderSummary> sortOldestFirst(List<OrderSummary> orders) {
  final copy = List<OrderSummary>.of(orders);
  copy.sort((a, b) {
    final at = a.dueTime;
    final bt = b.dueTime;
    if (at == null && bt == null) return a.orderNoValue.compareTo(b.orderNoValue);
    if (at == null) return 1;
    if (bt == null) return -1;
    final byTime = at.compareTo(bt);
    return byTime != 0 ? byTime : a.orderNoValue.compareTo(b.orderNoValue);
  });
  return copy;
}

/// Newest first, for history.
List<OrderSummary> sortNewestFirst(List<OrderSummary> orders) {
  final copy = List<OrderSummary>.of(orders);
  copy.sort((a, b) {
    final at = a.placedAt;
    final bt = b.placedAt;
    if (at == null && bt == null) return b.orderNoValue.compareTo(a.orderNoValue);
    if (at == null) return 1;
    if (bt == null) return -1;
    final byTime = bt.compareTo(at);
    return byTime != 0 ? byTime : b.orderNoValue.compareTo(a.orderNoValue);
  });
  return copy;
}

/// Orders of the live list grouped by lane, each lane oldest first. Every lane
/// is present, so empty columns can say so.
Map<OrderLane, List<OrderSummary>> groupByLane(List<OrderSummary> orders) {
  final grouped = <OrderLane, List<OrderSummary>>{
    for (final lane in OrderLane.values) lane: <OrderSummary>[],
  };
  for (final order in sortOldestFirst(orders)) {
    final lane = laneOf(order.status);
    if (lane != null) grouped[lane]!.add(order);
  }
  return grouped;
}

// ---- alerts ---------------------------------------------------------------------------------

/// Orders that need someone to accept them right now.
bool needsAcceptance(OrderSummary order) => order.status == OrderStatus.fresh;

/// How many orders are waiting to be accepted (the badge on the Orders tab).
int attentionCount(List<OrderSummary> orders) => orders.where(needsAcceptance).length;

/// A new order that has waited longer than the branch's alert time.
bool isOverdue(OrderSummary order, DateTime now, int alertMinutes) {
  if (!needsAcceptance(order)) return false;
  final placed = order.placedAt;
  if (placed == null) return false;
  return now.difference(placed) >= Duration(minutes: alertMinutes);
}

int overdueCount(List<OrderSummary> orders, DateTime now, int alertMinutes) =>
    orders.where((o) => isOverdue(o, now, alertMinutes)).length;

/// Statuses that mean "a customer order just arrived": waiting for acceptance,
/// or already accepted by the branch's automatic acceptance.
bool isArrivalStatus(String status) =>
    status == OrderStatus.fresh || status == OrderStatus.confirmed;

/// Orders in [current] that have not been announced yet. [announced] holds the
/// ids already rung for (or already on the board when it first loaded).
List<OrderSummary> detectArrivals({
  required Set<String> announced,
  required List<OrderSummary> current,
}) {
  return [
    for (final order in current)
      if (isArrivalStatus(order.status) && !announced.contains(order.id)) order,
  ];
}

// ---- history --------------------------------------------------------------------------------

enum HistoryRange { today, yesterday, week, month }

String historyRangeLabel(HistoryRange range) {
  switch (range) {
    case HistoryRange.today:
      return 'Today';
    case HistoryRange.yesterday:
      return 'Yesterday';
    case HistoryRange.week:
      return '7 days';
    case HistoryRange.month:
      return '30 days';
  }
}

/// Start (inclusive) and end (exclusive) of [range] in the device's local time.
({DateTime from, DateTime to}) historyBounds(HistoryRange range, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  switch (range) {
    case HistoryRange.today:
      return (from: today, to: tomorrow);
    case HistoryRange.yesterday:
      return (from: DateTime(now.year, now.month, now.day - 1), to: today);
    case HistoryRange.week:
      return (from: DateTime(now.year, now.month, now.day - 6), to: tomorrow);
    case HistoryRange.month:
      return (from: DateTime(now.year, now.month, now.day - 29), to: tomorrow);
  }
}

/// A PostgREST `or` expression that searches history on the server, or null
/// for an empty search. Characters that would break the expression are removed.
String? historySearchFilter(String query) {
  var q = query.trim();
  if (q.startsWith('#')) q = q.substring(1).trim();
  q = BdPhone.asciiDigits(q);
  q = q.replaceAll(RegExp(r'[,()*%\\"]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (q.isEmpty) return null;
  final numeric = RegExp(r'^[0-9]+$').hasMatch(q);
  if (numeric) {
    final parts = <String>[];
    if (q.length <= 9) parts.add('order_no.eq.$q');
    parts.add('customer_phone.ilike.*$q*');
    return parts.join(',');
  }
  return 'customer_name.ilike.*$q*,table_name.ilike.*$q*';
}
