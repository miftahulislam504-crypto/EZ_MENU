import '../../core/utils/json_utils.dart';

/// What a table is doing, as the database reports it on the table board.
class TableStatus {
  const TableStatus._();

  static const String available = 'available';
  static const String occupied = 'occupied';
  static const String billRequested = 'bill_requested';
  static const String cleaning = 'cleaning';
  static const String reserved = 'reserved';

  static const List<String> all = [available, occupied, billRequested, cleaning, reserved];

  static String label(String status) {
    switch (status) {
      case available:
        return 'Available';
      case occupied:
        return 'Occupied';
      case billRequested:
        return 'Bill requested';
      case cleaning:
        return 'Cleaning';
      case reserved:
        return 'Reserved';
    }
    return status;
  }
}

class RequestKind {
  const RequestKind._();

  static const String callWaiter = 'call_waiter';
  static const String requestBill = 'request_bill';

  static String label(String kind) => kind == requestBill ? 'Bill requested' : 'Waiter called';
}

class ServiceRequestInfo {
  const ServiceRequestInfo({
    required this.id,
    required this.kind,
    this.status = 'open',
    this.createdAt,
    this.tableId,
    this.tableName,
    this.sessionId,
    this.acknowledgedAt,
    this.note,
  });

  final String id;
  final String kind;

  /// open or acknowledged.
  final String status;
  final DateTime? createdAt;
  final String? tableId;
  final String? tableName;
  final String? sessionId;
  final DateTime? acknowledgedAt;
  final String? note;

  bool get isBill => kind == RequestKind.requestBill;
  bool get acknowledged => status == 'acknowledged';

  factory ServiceRequestInfo.fromJson(Map<String, dynamic> j) => ServiceRequestInfo(
        id: j.requireStr('id'),
        kind: j.str('kind') ?? RequestKind.callWaiter,
        status: j.str('status') ?? 'open',
        createdAt: j.date('created_at'),
        tableId: j.str('table_id'),
        tableName: j.str('table_name'),
        sessionId: j.str('session_id'),
        acknowledgedAt: j.date('acknowledged_at'),
        note: j.str('note'),
      );
}

class FloorInfo {
  const FloorInfo({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.gridCols = 12,
    this.gridRows = 8,
    this.sortOrder = 0,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final int gridCols;
  final int gridRows;
  final int sortOrder;

  String get name => nameEn ?? nameBn ?? 'Floor';

  factory FloorInfo.fromJson(Map<String, dynamic> j) => FloorInfo(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        gridCols: j.integer('grid_cols', fallback: 12),
        gridRows: j.integer('grid_rows', fallback: 8),
        sortOrder: j.integer('sort_order'),
      );
}

/// The sitting at a table, as the table board summarises it.
class SessionBrief {
  const SessionBrief({
    required this.id,
    this.guests,
    this.openedAt,
    this.tableId,
    this.tableName,
    this.waiterId,
    this.waiterName,
    this.billRequestedAt,
    this.billPresentedAt,
    this.orderCount = 0,
    this.readyCount = 0,
    this.newCount = 0,
    this.total = 0,
    this.due = 0,
    this.tables = const <String>[],
  });

  final String id;
  final int? guests;
  final DateTime? openedAt;
  final String? tableId;
  final String? tableName;
  final String? waiterId;
  final String? waiterName;
  final DateTime? billRequestedAt;
  final DateTime? billPresentedAt;
  final int orderCount;
  final int readyCount;
  final int newCount;
  final double total;
  final double due;

  /// Names of every table of the sitting (more than one after a merge).
  final List<String> tables;

  bool get isMerged => tables.length > 1;

  factory SessionBrief.fromJson(Map<String, dynamic> j) => SessionBrief(
        id: j.requireStr('id'),
        guests: j.intOrNull('guests'),
        openedAt: j.date('opened_at'),
        tableId: j.str('table_id'),
        tableName: j.str('table_name'),
        waiterId: j.str('waiter_id'),
        waiterName: j.str('waiter_name'),
        billRequestedAt: j.date('bill_requested_at'),
        billPresentedAt: j.date('bill_presented_at'),
        orderCount: j.integer('order_count'),
        readyCount: j.integer('ready_count'),
        newCount: j.integer('new_count'),
        total: j.number('total'),
        due: j.number('due'),
        tables: j.stringList('tables'),
      );
}

class TableInfo {
  const TableInfo({
    required this.id,
    required this.name,
    this.capacity,
    this.floorId,
    this.zone,
    this.posX,
    this.posY,
    this.spanW = 1,
    this.spanH = 1,
    this.shape = 'square',
    this.assignedWaiterId,
    this.status = TableStatus.available,
    this.manualNote,
    this.reservedFor,
    this.since,
    this.session,
    this.requests = const <ServiceRequestInfo>[],
  });

  final String id;
  final String name;
  final int? capacity;
  final String? floorId;
  final String? zone;
  final int? posX;
  final int? posY;
  final int spanW;
  final int spanH;

  /// square, round or wide.
  final String shape;
  final String? assignedWaiterId;
  final String status;
  final String? manualNote;
  final DateTime? reservedFor;
  final DateTime? since;
  final SessionBrief? session;
  final List<ServiceRequestInfo> requests;

  bool get isPlaced => floorId != null && posX != null && posY != null;
  bool get isOccupied => status == TableStatus.occupied || status == TableStatus.billRequested;
  bool get hasRequest => requests.isNotEmpty;

  factory TableInfo.fromJson(Map<String, dynamic> j) {
    final session = j.jsonMap('session');
    return TableInfo(
      id: j.requireStr('id'),
      name: j.str('name') ?? 'Table',
      capacity: j.intOrNull('capacity'),
      floorId: j.str('floor_id'),
      zone: j.str('zone'),
      posX: j.intOrNull('pos_x'),
      posY: j.intOrNull('pos_y'),
      spanW: j.integer('span_w', fallback: 1),
      spanH: j.integer('span_h', fallback: 1),
      shape: j.str('shape') ?? 'square',
      assignedWaiterId: j.str('assigned_waiter_id'),
      status: j.str('status') ?? TableStatus.available,
      manualNote: j.str('manual_note'),
      reservedFor: j.date('reserved_for'),
      since: j.date('since'),
      session: session.isEmpty ? null : SessionBrief.fromJson(session),
      requests: [for (final r in j.mapList('requests')) ServiceRequestInfo.fromJson(r)],
    );
  }
}

class TableBoard {
  const TableBoard({
    this.floors = const <FloorInfo>[],
    this.tables = const <TableInfo>[],
    this.requests = const <ServiceRequestInfo>[],
  });

  final List<FloorInfo> floors;
  final List<TableInfo> tables;
  final List<ServiceRequestInfo> requests;

  static TableBoard? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    return TableBoard(
      floors: [for (final f in j.mapList('floors')) FloorInfo.fromJson(f)],
      tables: [for (final t in j.mapList('tables')) TableInfo.fromJson(t)],
      requests: [for (final r in j.mapList('requests')) ServiceRequestInfo.fromJson(r)],
    );
  }
}

// ---- one sitting ----------------------------------------------------------------------------------

class SessionItem {
  const SessionItem({
    required this.id,
    this.lineNo = 0,
    this.itemId,
    this.nameEn,
    this.nameBn,
    this.quantity = 1,
    this.unitPrice = 0,
    this.lineTotal = 0,
    this.optionsText = const <String>[],
    this.note,
    this.itemStatus = 'pending',
    this.isAddition = false,
    this.settled = false,
  });

  final String id;
  final int lineNo;
  final String? itemId;
  final String? nameEn;
  final String? nameBn;
  final int quantity;
  final double unitPrice;
  final double lineTotal;
  final List<String> optionsText;
  final String? note;
  final String itemStatus;
  final bool isAddition;

  /// Already paid for (by choosing the item when paying).
  final bool settled;

  String get name => nameEn ?? nameBn ?? 'Dish';

  factory SessionItem.fromJson(Map<String, dynamic> j) => SessionItem(
        id: j.requireStr('id'),
        lineNo: j.integer('line_no'),
        itemId: j.str('item_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        quantity: j.integer('quantity', fallback: 1),
        unitPrice: j.number('unit_price'),
        lineTotal: j.number('line_total'),
        optionsText: [
          for (final o in j.mapList('options'))
            if ((o.str('name_en') ?? o.str('name_bn')) case final name?)
              (o.str('group_name_en') ?? o.str('group_name_bn')) == null
                  ? name
                  : '${o.str('group_name_en') ?? o.str('group_name_bn')}: $name',
        ],
        note: j.str('note'),
        itemStatus: j.str('item_status') ?? 'pending',
        isAddition: j.boolean('is_addition'),
        settled: j.boolean('settled'),
      );
}

class SessionOrder {
  const SessionOrder({
    required this.id,
    required this.orderNo,
    this.orderType = 'dine_in',
    this.status = 'confirmed',
    this.placedAt,
    this.readyAt,
    this.servedAt,
    this.source,
    this.subtotal = 0,
    this.serviceCharge = 0,
    this.taxTotal = 0,
    this.total = 0,
    this.amountPaid = 0,
    this.amountRefunded = 0,
    this.due = 0,
    this.paymentStatus = 'unpaid',
    this.note,
    this.createdByName,
    this.items = const <SessionItem>[],
  });

  final String id;
  final String orderNo;
  final String orderType;
  final String status;
  final DateTime? placedAt;
  final DateTime? readyAt;
  final DateTime? servedAt;
  final String? source;
  final double subtotal;
  final double serviceCharge;
  final double taxTotal;
  final double total;
  final double amountPaid;
  final double amountRefunded;
  final double due;
  final String paymentStatus;
  final String? note;
  final String? createdByName;
  final List<SessionItem> items;

  /// The kitchen can still take more dishes on this order.
  bool get canAddItems => status == 'new' || status == 'confirmed' || status == 'preparing';

  bool get isReady => status == 'ready';

  factory SessionOrder.fromJson(Map<String, dynamic> j) => SessionOrder(
        id: j.requireStr('id'),
        orderNo: j.str('order_no') ?? '',
        orderType: j.str('order_type') ?? 'dine_in',
        status: j.str('status') ?? 'confirmed',
        placedAt: j.date('placed_at'),
        readyAt: j.date('ready_at'),
        servedAt: j.date('served_at'),
        source: j.str('source'),
        subtotal: j.number('subtotal'),
        serviceCharge: j.number('service_charge'),
        taxTotal: j.number('tax_total'),
        total: j.number('total'),
        amountPaid: j.number('amount_paid'),
        amountRefunded: j.number('amount_refunded'),
        due: j.number('due'),
        paymentStatus: j.str('payment_status') ?? 'unpaid',
        note: j.str('note'),
        createdByName: j.str('created_by_name'),
        items: [for (final i in j.mapList('items')) SessionItem.fromJson(i)],
      );
}

class SessionMoney {
  const SessionMoney({
    this.subtotal = 0,
    this.serviceCharge = 0,
    this.taxTotal = 0,
    this.total = 0,
    this.paid = 0,
    this.refunded = 0,
    this.due = 0,
    this.currency = 'BDT',
  });

  final double subtotal;
  final double serviceCharge;
  final double taxTotal;
  final double total;
  final double paid;
  final double refunded;
  final double due;
  final String currency;

  factory SessionMoney.fromJson(Map<String, dynamic> j) => SessionMoney(
        subtotal: j.number('subtotal'),
        serviceCharge: j.number('service_charge'),
        taxTotal: j.number('tax_total'),
        total: j.number('total'),
        paid: j.number('paid'),
        refunded: j.number('refunded'),
        due: j.number('due'),
        currency: j.str('currency') ?? 'BDT',
      );
}

class SessionPayment {
  const SessionPayment({
    required this.id,
    this.orderNo,
    this.kind = 'payment',
    this.method = 'cash',
    this.amount = 0,
    this.reference,
    this.createdAt,
    this.receivedBy,
  });

  final String id;
  final String? orderNo;

  /// payment or refund.
  final String kind;
  final String method;
  final double amount;
  final String? reference;
  final DateTime? createdAt;
  final String? receivedBy;

  bool get isRefund => kind == 'refund';

  factory SessionPayment.fromJson(Map<String, dynamic> j) => SessionPayment(
        id: j.requireStr('id'),
        orderNo: j.str('order_no'),
        kind: j.str('kind') ?? 'payment',
        method: j.str('method') ?? 'cash',
        amount: j.number('amount'),
        reference: j.str('reference'),
        createdAt: j.date('created_at'),
        receivedBy: j.str('received_by'),
      );
}

class SessionTable {
  const SessionTable({required this.id, required this.name, this.isOpen = true});

  final String id;
  final String name;

  /// The guests are still at this table (a released table stays in the history).
  final bool isOpen;

  factory SessionTable.fromJson(Map<String, dynamic> j) => SessionTable(
        id: j.requireStr('id'),
        name: j.str('name') ?? 'Table',
        isOpen: j.boolean('is_open', fallback: true),
      );
}

class SessionHeader {
  const SessionHeader({
    required this.id,
    this.branchId,
    this.status = 'open',
    this.guests,
    this.tableId,
    this.tableName,
    this.waiterId,
    this.waiterName,
    this.source,
    this.openedAt,
    this.billRequestedAt,
    this.billRequestedBy,
    this.billPresentedAt,
    this.closedAt,
    this.closeReason,
    this.note,
  });

  final String id;
  final String? branchId;

  /// open or closed.
  final String status;
  final int? guests;
  final String? tableId;
  final String? tableName;
  final String? waiterId;
  final String? waiterName;
  final String? source;
  final DateTime? openedAt;
  final DateTime? billRequestedAt;
  final String? billRequestedBy;
  final DateTime? billPresentedAt;
  final DateTime? closedAt;
  final String? closeReason;
  final String? note;

  bool get isOpen => status == 'open';

  factory SessionHeader.fromJson(Map<String, dynamic> j) => SessionHeader(
        id: j.requireStr('id'),
        branchId: j.str('branch_id'),
        status: j.str('status') ?? 'open',
        guests: j.intOrNull('guests'),
        tableId: j.str('table_id'),
        tableName: j.str('table_name'),
        waiterId: j.str('waiter_id'),
        waiterName: j.str('waiter_name'),
        source: j.str('source'),
        openedAt: j.date('opened_at'),
        billRequestedAt: j.date('bill_requested_at'),
        billRequestedBy: j.str('bill_requested_by'),
        billPresentedAt: j.date('bill_presented_at'),
        closedAt: j.date('closed_at'),
        closeReason: j.str('close_reason'),
        note: j.str('note'),
      );
}

/// A sitting with everything on its bill (`get_table_session`).
class SessionView {
  const SessionView({
    required this.session,
    this.tables = const <SessionTable>[],
    this.orders = const <SessionOrder>[],
    this.cancelledCount = 0,
    this.money = const SessionMoney(),
    this.payments = const <SessionPayment>[],
    this.requests = const <ServiceRequestInfo>[],
  });

  final SessionHeader session;
  final List<SessionTable> tables;
  final List<SessionOrder> orders;
  final int cancelledCount;
  final SessionMoney money;
  final List<SessionPayment> payments;
  final List<ServiceRequestInfo> requests;

  List<SessionTable> get openTables => [for (final t in tables) if (t.isOpen) t];

  static SessionView? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    final header = j.jsonMap('session');
    if (header.isEmpty) return null;
    return SessionView(
      session: SessionHeader.fromJson(header),
      tables: [for (final t in j.mapList('tables')) SessionTable.fromJson(t)],
      orders: [for (final o in j.mapList('orders')) SessionOrder.fromJson(o)],
      cancelledCount: j.integer('cancelled_count'),
      money: SessionMoney.fromJson(j.jsonMap('money')),
      payments: [for (final p in j.mapList('payments')) SessionPayment.fromJson(p)],
      requests: [for (final r in j.mapList('requests')) ServiceRequestInfo.fromJson(r)],
    );
  }
}

/// What a guest owes for chosen dishes (`quote_items_payment`).
class ItemsQuote {
  const ItemsQuote({this.amount = 0, this.orderCount = 0});

  final double amount;
  final int orderCount;

  static ItemsQuote parse(Object? data) {
    if (data is! Map) return const ItemsQuote();
    final j = Map<String, dynamic>.from(data);
    return ItemsQuote(amount: j.number('amount'), orderCount: j.mapList('parts').length);
  }
}

// ---- waiter -----------------------------------------------------------------------------------------

class ReadyOrder {
  const ReadyOrder({
    required this.orderId,
    required this.orderNo,
    this.tableId,
    this.tableName,
    this.sessionId,
    this.readyAt,
    this.itemCount = 0,
    this.assignedTo,
  });

  final String orderId;
  final String orderNo;
  final String? tableId;
  final String? tableName;
  final String? sessionId;
  final DateTime? readyAt;
  final int itemCount;
  final String? assignedTo;

  factory ReadyOrder.fromJson(Map<String, dynamic> j) => ReadyOrder(
        orderId: j.requireStr('order_id'),
        orderNo: j.str('order_no') ?? '',
        tableId: j.str('table_id'),
        tableName: j.str('table_name'),
        sessionId: j.str('session_id'),
        readyAt: j.date('ready_at'),
        itemCount: j.integer('item_count'),
        assignedTo: j.str('assigned_to'),
      );
}

class BillRequest {
  const BillRequest({
    required this.sessionId,
    this.tableName,
    this.requestedAt,
    this.requestedBy,
    this.presentedAt,
  });

  final String sessionId;
  final String? tableName;
  final DateTime? requestedAt;

  /// customer or staff.
  final String? requestedBy;
  final DateTime? presentedAt;

  factory BillRequest.fromJson(Map<String, dynamic> j) => BillRequest(
        sessionId: j.requireStr('session_id'),
        tableName: j.str('table_name'),
        requestedAt: j.date('requested_at'),
        requestedBy: j.str('requested_by'),
        presentedAt: j.date('presented_at'),
      );
}

class WaiterBoard {
  const WaiterBoard({
    this.me,
    this.myTableIds = const <String>[],
    this.ready = const <ReadyOrder>[],
    this.requests = const <ServiceRequestInfo>[],
    this.bills = const <BillRequest>[],
  });

  final String? me;
  final List<String> myTableIds;
  final List<ReadyOrder> ready;
  final List<ServiceRequestInfo> requests;
  final List<BillRequest> bills;

  static WaiterBoard? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    return WaiterBoard(
      me: j.str('me'),
      myTableIds: j.stringList('my_table_ids'),
      ready: [for (final r in j.mapList('ready')) ReadyOrder.fromJson(r)],
      requests: [for (final r in j.mapList('requests')) ServiceRequestInfo.fromJson(r)],
      bills: [for (final b in j.mapList('bills')) BillRequest.fromJson(b)],
    );
  }
}

class WaiterRow {
  const WaiterRow({
    required this.userId,
    required this.name,
    this.role,
    this.ordersTaken = 0,
    this.salesTaken = 0,
    this.ordersServed = 0,
    this.avgServeMinutes,
    this.tables = 0,
  });

  final String userId;
  final String name;
  final String? role;
  final int ordersTaken;
  final double salesTaken;
  final int ordersServed;
  final double? avgServeMinutes;
  final int tables;

  factory WaiterRow.fromJson(Map<String, dynamic> j) => WaiterRow(
        userId: j.requireStr('user_id'),
        name: j.str('name') ?? 'Staff member',
        role: j.str('role'),
        ordersTaken: j.integer('orders_taken'),
        salesTaken: j.number('sales_taken'),
        ordersServed: j.integer('orders_served'),
        avgServeMinutes: j.numberOrNull('avg_serve_minutes'),
        tables: j.integer('tables'),
      );

  static List<WaiterRow>? tryParseList(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    return [for (final r in j.mapList('rows')) WaiterRow.fromJson(r)];
  }
}
