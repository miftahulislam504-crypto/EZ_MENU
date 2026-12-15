import '../../core/utils/json_utils.dart';
import 'growth_models.dart';

/// How the customer receives the order.
enum OrderType { dineIn, takeaway, delivery }

extension OrderTypeWire on OrderType {
  /// The value stored in the database (`orders.order_type`).
  String get wire {
    switch (this) {
      case OrderType.dineIn:
        return 'dine_in';
      case OrderType.takeaway:
        return 'takeaway';
      case OrderType.delivery:
        return 'delivery';
    }
  }
}

OrderType? orderTypeFromWire(String? value) {
  switch (value) {
    case 'dine_in':
      return OrderType.dineIn;
    case 'takeaway':
      return OrderType.takeaway;
    case 'delivery':
      return OrderType.delivery;
  }
  return null;
}

/// Order statuses, in the order an order normally moves through them.
class OrderStatus {
  const OrderStatus._();

  static const String pendingPayment = 'pending_payment';
  static const String fresh = 'new';
  static const String confirmed = 'confirmed';
  static const String preparing = 'preparing';
  static const String ready = 'ready';
  static const String outForDelivery = 'out_for_delivery';
  static const String served = 'served';
  static const String completed = 'completed';
  static const String cancelled = 'cancelled';
  static const String rejected = 'rejected';

  static const List<String> all = [
    pendingPayment,
    fresh,
    confirmed,
    preparing,
    ready,
    outForDelivery,
    served,
    completed,
    cancelled,
    rejected,
  ];

  /// No further changes are expected.
  static bool isFinal(String status) =>
      status == completed || status == cancelled || status == rejected;

  static bool isActive(String status) => !isFinal(status);
}

// ---- what a branch offers ------------------------------------------------------------

class DeliveryZone {
  const DeliveryZone({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.charge = 0,
    this.minOrder = 0,
    this.freeDeliveryOver,
    this.etaMin = 0,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final double charge;
  final double minOrder;
  final double? freeDeliveryOver;
  final int etaMin;

  factory DeliveryZone.fromJson(Map<String, dynamic> j) => DeliveryZone(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        charge: j.number('charge'),
        minOrder: j.number('min_order'),
        freeDeliveryOver: j.numberOrNull('free_delivery_over'),
        etaMin: j.integer('eta_min'),
      );
}

class PaymentOptions {
  const PaymentOptions({
    this.cashTypes = const <String>[],
    this.online = false,
    this.onlineRequiredTypes = const <String>[],
    this.advancePercent = 0,
  });

  final List<String> cashTypes;
  final bool online;
  final List<String> onlineRequiredTypes;
  final int advancePercent;

  factory PaymentOptions.fromJson(Map<String, dynamic> j) => PaymentOptions(
        cashTypes: j.stringList('cash_types'),
        online: j.boolean('online'),
        onlineRequiredTypes: j.stringList('online_required_types'),
        advancePercent: j.integer('advance_percent'),
      );
}

/// Everything the checkout needs to know about a branch (`get_order_options`).
class OrderOptions {
  const OrderOptions({
    this.enabled = false,
    this.currency = 'BDT',
    this.dineIn = false,
    this.takeaway = false,
    this.delivery = false,
    this.minOrder = 0,
    this.prepTimeMin = 0,
    this.acceptanceMode = 'manual',
    this.requireNameDineIn = false,
    this.requirePhoneDineIn = false,
    this.payment = const PaymentOptions(),
    this.taxLabel,
    this.taxRate = 0,
    this.taxMode = 'exclusive',
    this.serviceRate = 0,
    this.deliveryDefaultCharge = 0,
    this.deliveryOutOfZone = 'allow',
    this.deliveryEtaMin = 0,
    this.zones = const <DeliveryZone>[],
    this.scheduleAllowed = false,
    this.scheduleLeadMin = 0,
    this.scheduleMaxDays = 0,
    this.whenClosed = 'show_only',
    this.customerCanCancel = true,
  });

  final bool enabled;
  final String currency;
  final bool dineIn;
  final bool takeaway;
  final bool delivery;
  final double minOrder;
  final int prepTimeMin;
  final String acceptanceMode;
  final bool requireNameDineIn;
  final bool requirePhoneDineIn;
  final PaymentOptions payment;
  final String? taxLabel;
  final double taxRate;
  final String taxMode;
  final double serviceRate;
  final double deliveryDefaultCharge;

  /// `block` when a delivery address outside every zone is refused.
  final String deliveryOutOfZone;
  final int deliveryEtaMin;
  final List<DeliveryZone> zones;
  final bool scheduleAllowed;
  final int scheduleLeadMin;
  final int scheduleMaxDays;

  /// What the branch does with orders outside opening hours.
  final String whenClosed;
  final bool customerCanCancel;

  bool allows(OrderType type) {
    switch (type) {
      case OrderType.dineIn:
        return dineIn;
      case OrderType.takeaway:
        return takeaway;
      case OrderType.delivery:
        return delivery;
    }
  }

  List<OrderType> get enabledTypes => [
        for (final type in OrderType.values)
          if (allows(type)) type,
      ];

  factory OrderOptions.fromJson(Map<String, dynamic> j) {
    final types = j.jsonMap('types');
    final tax = j.jsonMap('tax');
    final service = j.jsonMap('service');
    final delivery = j.jsonMap('delivery');
    final schedule = j.jsonMap('schedule');
    return OrderOptions(
      enabled: j.boolean('enabled'),
      currency: j.str('currency') ?? 'BDT',
      dineIn: types.boolean('dine_in'),
      takeaway: types.boolean('takeaway'),
      delivery: types.boolean('delivery'),
      minOrder: j.number('min_order'),
      prepTimeMin: j.integer('prep_time_min'),
      acceptanceMode: j.str('acceptance_mode') ?? 'manual',
      requireNameDineIn: j.boolean('require_name_dine_in'),
      requirePhoneDineIn: j.boolean('require_phone_dine_in'),
      payment: PaymentOptions.fromJson(j.jsonMap('payment')),
      taxLabel: tax.str('label'),
      taxRate: tax.number('rate'),
      taxMode: tax.str('mode') ?? 'exclusive',
      serviceRate: service.number('rate'),
      deliveryDefaultCharge: delivery.number('default_charge'),
      deliveryOutOfZone: delivery.str('out_of_zone') ?? 'allow',
      deliveryEtaMin: delivery.integer('eta_min'),
      zones: [for (final z in delivery.mapList('zones')) DeliveryZone.fromJson(z)],
      scheduleAllowed: schedule.boolean('allowed'),
      scheduleLeadMin: schedule.integer('lead_min'),
      scheduleMaxDays: schedule.integer('max_days'),
      whenClosed: schedule.str('when_closed') ?? 'show_only',
      customerCanCancel: j.boolean('customer_can_cancel', fallback: true),
    );
  }
}

// ---- quote ---------------------------------------------------------------------------

/// A chosen option as it was priced (also stored on the order line).
class OrderOptionLine {
  const OrderOptionLine({
    this.groupId,
    this.groupNameEn,
    this.groupNameBn,
    this.optionId,
    this.nameEn,
    this.nameBn,
    this.price = 0,
    this.mode,
  });

  final String? groupId;
  final String? groupNameEn;
  final String? groupNameBn;
  final String? optionId;
  final String? nameEn;
  final String? nameBn;
  final double price;
  final String? mode;

  factory OrderOptionLine.fromJson(Map<String, dynamic> j) => OrderOptionLine(
        groupId: j.str('group_id'),
        groupNameEn: j.str('group_name_en'),
        groupNameBn: j.str('group_name_bn'),
        optionId: j.str('option_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        price: j.number('price'),
        mode: j.str('mode'),
      );
}

class QuoteLine {
  const QuoteLine({
    required this.index,
    required this.itemId,
    this.nameEn,
    this.nameBn,
    this.quantity = 1,
    this.unitPrice = 0,
    this.originalUnitPrice = 0,
    this.lineTotal = 0,
    this.originalLineTotal = 0,
    this.options = const <OrderOptionLine>[],
    this.note,
    this.prepTimeMin,
    this.combo,
  });

  final int index;
  final String itemId;
  final String? nameEn;
  final String? nameBn;
  final int quantity;
  final double unitPrice;
  final double originalUnitPrice;
  final double lineTotal;
  final double originalLineTotal;
  final List<OrderOptionLine> options;
  final String? note;
  final int? prepTimeMin;

  /// Set when this row is one dish of a combo. Every row of a combo shares the
  /// [index] of the cart line it came from.
  final ComboLineMeta? combo;

  factory QuoteLine.fromJson(Map<String, dynamic> j) => QuoteLine(
        index: j.integer('index'),
        itemId: j.requireStr('item_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        quantity: j.integer('quantity', fallback: 1),
        unitPrice: j.number('unit_price'),
        originalUnitPrice: j.number('original_unit_price'),
        lineTotal: j.number('line_total'),
        originalLineTotal: j.number('original_line_total'),
        options: [for (final o in j.mapList('options')) OrderOptionLine.fromJson(o)],
        note: j.str('note'),
        prepTimeMin: j.intOrNull('prep_time_min'),
        combo: ComboLineMeta.tryParse(j['combo']),
      );
}

/// A problem with one cart line (sold out, removed, a choice missing...).
class QuoteIssue {
  const QuoteIssue({required this.line, required this.code, this.groupId, this.detail});

  final int line;
  final String code;
  final String? groupId;

  /// For a combo dish problem: what was wrong with the dish itself (sold_out...).
  final String? detail;

  factory QuoteIssue.fromJson(Map<String, dynamic> j) => QuoteIssue(
        line: j.integer('line'),
        code: j.requireStr('code'),
        groupId: j.str('group_id'),
        detail: j.str('detail'),
      );
}

/// The server's price for a cart (`quote_order`). The app never works out tax,
/// service charge or delivery itself, it only shows this.
class OrderQuote {
  const OrderQuote({
    this.ok = false,
    this.blockers = const <String>[],
    this.issues = const <QuoteIssue>[],
    this.orderType,
    this.currency = 'BDT',
    this.lines = const <QuoteLine>[],
    this.subtotal = 0,
    this.itemSavings = 0,
    this.discountTotal = 0,
    this.serviceRate = 0,
    this.serviceCharge = 0,
    this.taxLabel,
    this.taxRate = 0,
    this.taxMode = 'exclusive',
    this.taxTotal = 0,
    this.deliveryCharge = 0,
    this.total = 0,
    this.minOrder = 0,
    this.etaMin = 0,
    this.zoneId,
    this.cashAvailable = false,
    this.onlineAvailable = false,
    this.onlineRequired = false,
    this.advancePercent = 0,
    this.promoDiscount = 0,
    this.manualDiscount = 0,
    this.loyaltyDiscount = 0,
    this.promotions = const <QuotePromotion>[],
    this.codeStatus,
    this.loyalty = QuoteLoyalty.off,
  });

  final bool ok;
  final List<String> blockers;
  final List<QuoteIssue> issues;
  final String? orderType;
  final String currency;
  final List<QuoteLine> lines;
  final double subtotal;
  final double itemSavings;
  final double discountTotal;
  final double serviceRate;
  final double serviceCharge;
  final String? taxLabel;
  final double taxRate;
  final String taxMode;
  final double taxTotal;
  final double deliveryCharge;
  final double total;
  final double minOrder;
  final int etaMin;
  final String? zoneId;
  final bool cashAvailable;
  final bool onlineAvailable;
  final bool onlineRequired;
  final int advancePercent;

  /// Offers and promo code, a discount given by staff, and points spent.
  final double promoDiscount;
  final double manualDiscount;
  final double loyaltyDiscount;
  final List<QuotePromotion> promotions;

  /// How the typed promo code fared (ok, expired, min_order...). Null when no
  /// code was typed.
  final String? codeStatus;
  final QuoteLoyalty loyalty;

  bool get hasTax => taxTotal > 0;
  bool get hasService => serviceCharge > 0;

  /// Tax is already inside the prices (the line is informational).
  bool get taxIncluded => taxMode == 'inclusive';

  bool get hasPromo => promoDiscount > 0;
  bool get hasLoyaltyDiscount => loyaltyDiscount > 0;
  bool get hasManualDiscount => manualDiscount > 0;

  /// The typed code was accepted and is part of the price.
  bool get codeApplied => codeStatus == 'ok';

  /// The server rejected the typed code (anything but ok, better_offer or none).
  bool get codeRejected => codeStatus != null && codeStatus != 'ok' && codeStatus != 'better_offer';

  /// Total of the rows that belong to cart line [index]. A combo is several
  /// rows with one index, so this is how a cart line's price is found.
  double lineTotalFor(int index) {
    var sum = 0.0;
    for (final l in lines) {
      if (l.index == index) sum += l.lineTotal;
    }
    return sum;
  }

  double originalLineTotalFor(int index) {
    var sum = 0.0;
    for (final l in lines) {
      if (l.index == index) sum += l.originalLineTotal;
    }
    return sum;
  }

  /// The dish rows of cart line [index], in order.
  List<QuoteLine> rowsFor(int index) => [
        for (final l in lines)
          if (l.index == index) l,
      ];

  QuoteIssue? issueForLine(int index) {
    for (final issue in issues) {
      if (issue.line == index) return issue;
    }
    return null;
  }

  factory OrderQuote.fromJson(Map<String, dynamic> j) {
    final zone = j.jsonMap('zone');
    final payment = j.jsonMap('payment');
    return OrderQuote(
      ok: j.boolean('ok'),
      blockers: j.stringList('blockers'),
      issues: [for (final i in j.mapList('issues')) QuoteIssue.fromJson(i)],
      orderType: j.str('order_type'),
      currency: j.str('currency') ?? 'BDT',
      lines: [for (final l in j.mapList('lines')) QuoteLine.fromJson(l)],
      subtotal: j.number('subtotal'),
      itemSavings: j.number('item_savings'),
      discountTotal: j.number('discount_total'),
      serviceRate: j.number('service_rate'),
      serviceCharge: j.number('service_charge'),
      taxLabel: j.str('tax_label'),
      taxRate: j.number('tax_rate'),
      taxMode: j.str('tax_mode') ?? 'exclusive',
      taxTotal: j.number('tax_total'),
      deliveryCharge: j.number('delivery_charge'),
      total: j.number('total'),
      minOrder: j.number('min_order'),
      etaMin: j.integer('eta_min'),
      zoneId: zone.str('id'),
      cashAvailable: payment.boolean('cash'),
      onlineAvailable: payment.boolean('online'),
      onlineRequired: payment.boolean('online_required'),
      advancePercent: payment.integer('advance_percent'),
      promoDiscount: j.number('promo_discount'),
      manualDiscount: j.number('manual_discount'),
      loyaltyDiscount: j.number('loyalty_discount'),
      promotions: [for (final p in j.mapList('promotions')) QuotePromotion.fromJson(p)],
      codeStatus: j.str('code_status'),
      loyalty: QuoteLoyalty.tryParse(j['loyalty']),
    );
  }
}

// ---- placing an order -------------------------------------------------------------------

class PlacedOrder {
  const PlacedOrder({
    required this.id,
    required this.publicToken,
    required this.orderNo,
    required this.status,
    required this.paymentStatus,
    required this.paymentMethod,
    required this.total,
    required this.currency,
  });

  final String id;
  final String publicToken;
  final String orderNo;
  final String status;
  final String paymentStatus;
  final String paymentMethod;
  final double total;
  final String currency;

  factory PlacedOrder.fromJson(Map<String, dynamic> j) => PlacedOrder(
        id: j.requireStr('id'),
        publicToken: j.requireStr('public_token'),
        orderNo: j.requireStr('order_no'),
        status: j.requireStr('status'),
        paymentStatus: j.requireStr('payment_status'),
        paymentMethod: j.requireStr('payment_method'),
        total: j.number('total'),
        currency: j.str('currency') ?? 'BDT',
      );
}

/// The answer of `place_order`: the new order, or the reasons it was refused.
class PlaceResult {
  const PlaceResult({
    required this.ok,
    this.duplicate = false,
    this.order,
    this.blockers = const <String>[],
    this.issues = const <QuoteIssue>[],
    this.quote,
  });

  final bool ok;
  final bool duplicate;
  final PlacedOrder? order;
  final List<String> blockers;
  final List<QuoteIssue> issues;
  final OrderQuote? quote;

  factory PlaceResult.fromJson(Map<String, dynamic> j) {
    final order = j.jsonMap('order');
    final quote = j.jsonMap('quote');
    return PlaceResult(
      ok: j.boolean('ok') && order.isNotEmpty,
      duplicate: j.boolean('duplicate'),
      order: order.isEmpty ? null : PlacedOrder.fromJson(order),
      blockers: j.stringList('blockers'),
      issues: [for (final i in j.mapList('issues')) QuoteIssue.fromJson(i)],
      quote: quote.isEmpty ? null : OrderQuote.fromJson(quote),
    );
  }
}

// ---- an order, as the customer page, the receipt and the dashboard see it ----------------

class OrderItemView {
  const OrderItemView({
    required this.id,
    this.lineNo = 0,
    this.itemId,
    this.nameEn,
    this.nameBn,
    this.quantity = 1,
    this.unitPrice = 0,
    this.originalUnitPrice = 0,
    this.lineTotal = 0,
    this.options = const <OrderOptionLine>[],
    this.note,
    this.itemStatus,
    this.isAddition = false,
    this.station,
    this.combo,
  });

  final String id;
  final int lineNo;
  final String? itemId;
  final String? nameEn;
  final String? nameBn;
  final int quantity;
  final double unitPrice;
  final double originalUnitPrice;
  final double lineTotal;
  final List<OrderOptionLine> options;
  final String? note;

  /// pending, preparing, ready or served (the kitchen display moves it).
  final String? itemStatus;

  /// Added to a running order after it was first taken.
  final bool isAddition;

  /// The kitchen station that prepares the dish, when the branch has stations.
  final String? station;

  /// Set when the dish was ordered as part of a combo.
  final ComboLineMeta? combo;

  factory OrderItemView.fromJson(Map<String, dynamic> j) => OrderItemView(
        id: j.requireStr('id'),
        lineNo: j.integer('line_no'),
        itemId: j.str('item_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        quantity: j.integer('quantity', fallback: 1),
        unitPrice: j.number('unit_price'),
        originalUnitPrice: j.number('original_unit_price'),
        lineTotal: j.number('line_total'),
        options: [for (final o in j.mapList('options')) OrderOptionLine.fromJson(o)],
        note: j.str('note'),
        itemStatus: j.str('item_status'),
        isAddition: j.boolean('is_addition'),
        station: j.str('station'),
        combo: ComboLineMeta.tryParse(j['combo']),
      );
}

class PaymentView {
  const PaymentView({
    required this.id,
    this.kind = 'payment',
    this.method = 'cash',
    this.channel,
    this.amount = 0,
    this.status = 'succeeded',
    this.createdAt,
    this.completedAt,
    this.reference,
    this.tendered,
    this.changeGiven,
    this.note,
    this.failureReason,
    this.receivedBy,
  });

  final String id;

  /// `payment` or `refund`.
  final String kind;
  final String method;
  final String? channel;
  final double amount;
  final String status;
  final DateTime? createdAt;
  final DateTime? completedAt;
  final String? reference;
  final double? tendered;
  final double? changeGiven;
  final String? note;
  final String? failureReason;
  final String? receivedBy;

  bool get isRefund => kind == 'refund';
  bool get succeeded => status == 'succeeded';

  factory PaymentView.fromJson(Map<String, dynamic> j) => PaymentView(
        id: j.requireStr('id'),
        kind: j.str('kind') ?? 'payment',
        method: j.str('method') ?? 'cash',
        channel: j.str('channel'),
        amount: j.number('amount'),
        status: j.str('status') ?? 'succeeded',
        createdAt: j.date('created_at'),
        completedAt: j.date('completed_at'),
        reference: j.str('reference'),
        tendered: j.numberOrNull('tendered'),
        changeGiven: j.numberOrNull('change_given'),
        note: j.str('note'),
        failureReason: j.str('failure_reason'),
        receivedBy: j.str('received_by'),
      );
}

class OrderEventView {
  const OrderEventView({
    required this.id,
    this.kind = 'status',
    this.fromStatus,
    this.toStatus,
    this.actorKind,
    this.message,
    this.createdAt,
    this.meta = const <String, dynamic>{},
  });

  final String id;
  final String kind;
  final String? fromStatus;
  final String? toStatus;
  final String? actorKind;
  final String? message;
  final DateTime? createdAt;

  /// Details the dashboard shows (amounts, edited lines). Empty on the
  /// customer's page.
  final Map<String, dynamic> meta;

  factory OrderEventView.fromJson(Map<String, dynamic> j) => OrderEventView(
        id: j.requireStr('id'),
        kind: j.str('kind') ?? 'status',
        fromStatus: j.str('from_status'),
        toStatus: j.str('to_status'),
        actorKind: j.str('actor_kind'),
        message: j.str('message'),
        createdAt: j.date('created_at'),
        meta: j.jsonMap('meta'),
      );
}

class DeliveryInfo {
  const DeliveryInfo({
    this.zone,
    this.provider,
    this.district,
    this.thana,
    this.area,
    this.address,
    this.instructions,
  });

  final String? zone;
  final String? provider;
  final String? district;
  final String? thana;
  final String? area;
  final String? address;
  final String? instructions;

  bool get isEmpty => address == null && area == null && thana == null && district == null;

  /// "House 4, Road 2, Dhanmondi, Dhaka" with the parts that exist.
  String get oneLine => [address, area, thana, district]
      .whereType<String>()
      .where((part) => part.trim().isNotEmpty)
      .join(', ');

  factory DeliveryInfo.fromJson(Map<String, dynamic> j) => DeliveryInfo(
        zone: j.str('zone'),
        provider: j.str('provider'),
        district: j.str('district'),
        thana: j.str('thana'),
        area: j.str('area'),
        address: j.str('address'),
        instructions: j.str('instructions'),
      );
}

/// The rider carrying a delivery order.
class RiderInfo {
  const RiderInfo({required this.name, this.phone, this.ref, this.assignedAt});

  final String name;
  final String? phone;

  /// The tracking reference of an outside delivery service, when there is one.
  final String? ref;
  final DateTime? assignedAt;

  static RiderInfo? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    final name = j.str('name');
    if (name == null) return null;
    return RiderInfo(
      name: name,
      phone: j.str('phone'),
      ref: j.str('ref'),
      assignedAt: j.date('assigned_at'),
    );
  }
}

class OrderHeader {
  const OrderHeader({
    required this.id,
    required this.orderNo,
    required this.orderType,
    required this.status,
    this.tableName,
    this.customerName,
    this.customerPhone,
    this.customerEmail,
    this.language = 'bn',
    this.note,
    this.scheduledFor,
    this.estimatedReadyAt,
    this.placedAt,
    this.confirmedAt,
    this.preparingAt,
    this.readyAt,
    this.dispatchedAt,
    this.servedAt,
    this.completedAt,
    this.cancelledAt,
    this.cancelReason,
    this.cancelledBy,
    this.currency = 'BDT',
    this.subtotal = 0,
    this.itemSavings = 0,
    this.discountTotal = 0,
    this.serviceRate = 0,
    this.serviceCharge = 0,
    this.taxLabel,
    this.taxRate = 0,
    this.taxMode = 'exclusive',
    this.taxTotal = 0,
    this.deliveryCharge = 0,
    this.total = 0,
    this.paymentMethod = 'cash',
    this.paymentStatus = 'unpaid',
    this.amountPaid = 0,
    this.amountRefunded = 0,
    this.amountDue = 0,
    this.delivery = const DeliveryInfo(),
    this.branchId,
    this.sessionId,
    this.priority = false,
    this.guests,
    this.source,
    this.rescheduledCount = 0,
    this.rider,
    this.riderId,
    this.assignedTo,
    this.assignedToName,
    this.createdByName,
    this.acceptedByName,
    this.servedByName,
    this.tableNames = const <String>[],
    this.promoLabel,
    this.promoCode,
    this.promoDiscount = 0,
    this.loyaltyDiscount = 0,
    this.loyaltyPointsRedeemed = 0,
    this.loyaltyPointsEarned = 0,
    this.manualDiscount = 0,
    this.manualDiscountReason,
    this.customerId,
  });

  final String id;
  final String orderNo;
  final String orderType;
  final String status;
  final String? tableName;
  final String? customerName;
  final String? customerPhone;
  final String? customerEmail;
  final String language;
  final String? note;
  final DateTime? scheduledFor;
  final DateTime? estimatedReadyAt;
  final DateTime? placedAt;
  final DateTime? confirmedAt;
  final DateTime? preparingAt;
  final DateTime? readyAt;
  final DateTime? dispatchedAt;
  final DateTime? servedAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;
  final String? cancelReason;
  final String? cancelledBy;
  final String currency;
  final double subtotal;
  final double itemSavings;
  final double discountTotal;
  final double serviceRate;
  final double serviceCharge;
  final String? taxLabel;
  final double taxRate;
  final String taxMode;
  final double taxTotal;
  final double deliveryCharge;
  final double total;
  final String paymentMethod;
  final String paymentStatus;
  final double amountPaid;
  final double amountRefunded;
  final double amountDue;
  final DeliveryInfo delivery;
  final String? branchId;

  /// The table sitting the order belongs to (dine-in orders share one bill).
  final String? sessionId;

  /// Staff marked the order to be cooked first.
  final bool priority;
  final int? guests;

  /// Where the order came from: customer, staff, or another channel.
  final String? source;

  /// How many times the time of a scheduled order was changed.
  final int rescheduledCount;
  final RiderInfo? rider;
  final String? riderId;

  /// The staff member in charge of the order (staff view only).
  final String? assignedTo;
  final String? assignedToName;
  final String? createdByName;
  final String? acceptedByName;
  final String? servedByName;

  /// Every table of the sitting, when more than one table was joined.
  final List<String> tableNames;

  /// Offer, promo code, points and staff discount that make up [discountTotal].
  final String? promoLabel;
  final String? promoCode;
  final double promoDiscount;
  final double loyaltyDiscount;
  final int loyaltyPointsRedeemed;
  final int loyaltyPointsEarned;
  final double manualDiscount;

  /// Why staff gave a discount (staff view only).
  final String? manualDiscountReason;

  /// The signed-in customer who placed the order (staff view only).
  final String? customerId;

  bool get hasPromo => promoDiscount > 0;
  bool get hasLoyaltyDiscount => loyaltyDiscount > 0;
  bool get hasManualDiscount => manualDiscount > 0;

  bool get isStaffOrder => source == 'staff';
  bool get hasRider => rider != null;

  OrderType? get type => orderTypeFromWire(orderType);
  bool get isActive => OrderStatus.isActive(status);
  bool get isScheduled => scheduledFor != null;
  bool get hasTax => taxTotal > 0;
  bool get hasService => serviceCharge > 0;
  bool get taxIncluded => taxMode == 'inclusive';

  factory OrderHeader.fromJson(Map<String, dynamic> j) => OrderHeader(
        id: j.requireStr('id'),
        orderNo: j.requireStr('order_no'),
        orderType: j.str('order_type') ?? 'takeaway',
        status: j.str('status') ?? OrderStatus.fresh,
        tableName: j.str('table_name'),
        customerName: j.str('customer_name'),
        customerPhone: j.str('customer_phone'),
        customerEmail: j.str('customer_email'),
        language: j.str('language') ?? 'bn',
        note: j.str('note'),
        scheduledFor: j.date('scheduled_for'),
        estimatedReadyAt: j.date('estimated_ready_at'),
        placedAt: j.date('placed_at'),
        confirmedAt: j.date('confirmed_at'),
        preparingAt: j.date('preparing_at'),
        readyAt: j.date('ready_at'),
        dispatchedAt: j.date('dispatched_at'),
        servedAt: j.date('served_at'),
        completedAt: j.date('completed_at'),
        cancelledAt: j.date('cancelled_at'),
        cancelReason: j.str('cancel_reason'),
        cancelledBy: j.str('cancelled_by'),
        currency: j.str('currency') ?? 'BDT',
        subtotal: j.number('subtotal'),
        itemSavings: j.number('item_savings'),
        discountTotal: j.number('discount_total'),
        serviceRate: j.number('service_rate'),
        serviceCharge: j.number('service_charge'),
        taxLabel: j.str('tax_label'),
        taxRate: j.number('tax_rate'),
        taxMode: j.str('tax_mode') ?? 'exclusive',
        taxTotal: j.number('tax_total'),
        deliveryCharge: j.number('delivery_charge'),
        total: j.number('total'),
        paymentMethod: j.str('payment_method') ?? 'cash',
        paymentStatus: j.str('payment_status') ?? 'unpaid',
        amountPaid: j.number('amount_paid'),
        amountRefunded: j.number('amount_refunded'),
        amountDue: j.number('amount_due'),
        delivery: DeliveryInfo.fromJson(j.jsonMap('delivery')),
        branchId: j.str('branch_id'),
        sessionId: j.str('session_id'),
        priority: j.boolean('priority'),
        guests: j.intOrNull('guests'),
        source: j.str('source'),
        rescheduledCount: j.integer('rescheduled_count'),
        rider: RiderInfo.tryParse(j['rider']),
        riderId: j.str('rider_id'),
        assignedTo: j.str('assigned_to'),
        assignedToName: j.str('assigned_to_name'),
        createdByName: j.str('created_by_name'),
        acceptedByName: j.str('accepted_by_name'),
        servedByName: j.str('served_by_name'),
        tableNames: j.stringList('table_names'),
        promoLabel: j.str('promo_label'),
        promoCode: j.str('promo_code'),
        promoDiscount: j.number('promo_discount'),
        loyaltyDiscount: j.number('loyalty_discount'),
        loyaltyPointsRedeemed: j.integer('loyalty_points_redeemed'),
        loyaltyPointsEarned: j.integer('loyalty_points_earned'),
        manualDiscount: j.number('manual_discount'),
        manualDiscountReason: j.str('manual_discount_reason'),
        customerId: j.str('customer_id'),
      );
}

class OrderBusinessInfo {
  const OrderBusinessInfo({
    required this.id,
    required this.slug,
    this.nameEn,
    this.nameBn,
    this.logoUrl,
    this.brandColor = '#166A4C',
    this.menuTheme = 'light',
    this.menuLayout = 'list',
    this.currency = 'BDT',
    this.defaultLanguage = 'bn',
    this.phone,
    this.whatsappNumber,
    this.timezone,
  });

  final String id;
  final String slug;
  final String? nameEn;
  final String? nameBn;
  final String? logoUrl;
  final String brandColor;
  final String menuTheme;
  final String menuLayout;
  final String currency;
  final String defaultLanguage;
  final String? phone;
  final String? whatsappNumber;
  final String? timezone;

  factory OrderBusinessInfo.fromJson(Map<String, dynamic> j) => OrderBusinessInfo(
        id: j.requireStr('id'),
        slug: j.requireStr('slug'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        logoUrl: j.str('logo_url'),
        brandColor: j.str('brand_color') ?? '#166A4C',
        menuTheme: j.str('menu_theme') ?? 'light',
        menuLayout: j.str('menu_layout') ?? 'list',
        currency: j.str('currency') ?? 'BDT',
        defaultLanguage: j.str('default_language') ?? 'bn',
        phone: j.str('phone'),
        whatsappNumber: j.str('whatsapp_number'),
        timezone: j.str('timezone'),
      );
}

class OrderBranchInfo {
  const OrderBranchInfo({
    required this.id,
    required this.slug,
    this.nameEn,
    this.nameBn,
    this.address,
    this.area,
    this.phone,
    this.mapUrl,
  });

  final String id;
  final String slug;
  final String? nameEn;
  final String? nameBn;
  final String? address;
  final String? area;
  final String? phone;
  final String? mapUrl;

  factory OrderBranchInfo.fromJson(Map<String, dynamic> j) => OrderBranchInfo(
        id: j.requireStr('id'),
        slug: j.requireStr('slug'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        address: j.str('address'),
        area: j.str('area'),
        phone: j.str('phone'),
        mapUrl: j.str('map_url'),
      );
}

class ReceiptInfo {
  const ReceiptInfo({
    this.taxRegistrationNo,
    this.headerEn,
    this.headerBn,
    this.footerEn,
    this.footerBn,
  });

  final String? taxRegistrationNo;
  final String? headerEn;
  final String? headerBn;
  final String? footerEn;
  final String? footerBn;

  factory ReceiptInfo.fromJson(Map<String, dynamic> j) => ReceiptInfo(
        taxRegistrationNo: j.str('tax_registration_no'),
        headerEn: j.str('header_en'),
        headerBn: j.str('header_bn'),
        footerEn: j.str('footer_en'),
        footerBn: j.str('footer_bn'),
      );
}

/// What the customer may still do with the order.
class OrderCan {
  const OrderCan({
    this.cancel = false,
    this.payOnline = false,
    this.advancePercent = 0,
    this.advanceAmount = 0,
    this.reschedule = false,
    this.changeUntil,
    this.callWaiter = false,
    this.requestBill = false,
    this.openRequests = const <String>[],
  });

  final bool cancel;
  final bool payOnline;
  final int advancePercent;
  final double advanceAmount;

  /// The customer may pick another time for a scheduled order.
  final bool reschedule;

  /// The last moment the customer may still cancel or reschedule.
  final DateTime? changeUntil;

  /// Dine-in orders: the customer may call the waiter or ask for the bill.
  final bool callWaiter;
  final bool requestBill;

  /// What the customer has already asked for and nobody has answered yet
  /// (`call_waiter`, `request_bill`).
  final List<String> openRequests;

  bool get waiterCalled => openRequests.contains('call_waiter');
  bool get billRequested => openRequests.contains('request_bill');

  factory OrderCan.fromJson(Map<String, dynamic> j) => OrderCan(
        cancel: j.boolean('cancel'),
        payOnline: j.boolean('pay_online'),
        advancePercent: j.integer('advance_percent'),
        advanceAmount: j.number('advance_amount'),
        reschedule: j.boolean('reschedule'),
        changeUntil: j.date('change_until'),
        callWaiter: j.boolean('call_waiter'),
        requestBill: j.boolean('request_bill'),
        openRequests: j.stringList('open_requests'),
      );
}

/// One order with everything around it. Used by the customer's order page, the
/// receipt and the dashboard's order screen (`get_order_tracking`,
/// `get_order_view`).
class OrderView {
  const OrderView({
    required this.order,
    required this.business,
    required this.branch,
    this.items = const <OrderItemView>[],
    this.payments = const <PaymentView>[],
    this.events = const <OrderEventView>[],
    this.receipt = const ReceiptInfo(),
    this.qrToken,
    this.can = const OrderCan(),
    this.feedback = OrderFeedbackState.off,
  });

  final OrderHeader order;
  final OrderBusinessInfo business;
  final OrderBranchInfo branch;
  final List<OrderItemView> items;
  final List<PaymentView> payments;
  final List<OrderEventView> events;
  final ReceiptInfo receipt;
  final String? qrToken;
  final OrderCan can;

  /// Whether the guest can rate or complain about this order, and what they sent.
  final OrderFeedbackState feedback;

  int get itemCount => items.fold<int>(0, (sum, item) => sum + item.quantity);

  /// Payments that went through (not refunds, not pending or failed ones).
  List<PaymentView> get collected => [
        for (final p in payments)
          if (!p.isRefund && p.succeeded) p,
      ];

  List<PaymentView> get refunds => [
        for (final p in payments)
          if (p.isRefund && p.succeeded) p,
      ];

  /// Null when the server said the order does not exist (or the JSON is empty).
  static OrderView? tryParse(Object? json) {
    if (json is! Map) return null;
    final j = Map<String, dynamic>.from(json);
    if (j.containsKey('error') || j.jsonMap('order').isEmpty) return null;
    return OrderView(
      order: OrderHeader.fromJson(j.jsonMap('order')),
      business: OrderBusinessInfo.fromJson(j.jsonMap('business')),
      branch: OrderBranchInfo.fromJson(j.jsonMap('branch')),
      items: [for (final i in j.mapList('items')) OrderItemView.fromJson(i)],
      payments: [for (final p in j.mapList('payments')) PaymentView.fromJson(p)],
      events: [for (final e in j.mapList('events')) OrderEventView.fromJson(e)],
      receipt: ReceiptInfo.fromJson(j.jsonMap('receipt')),
      qrToken: j.str('qr_token'),
      can: OrderCan.fromJson(j.jsonMap('can')),
      feedback: OrderFeedbackState.tryParse(j['feedback']),
    );
  }
}
