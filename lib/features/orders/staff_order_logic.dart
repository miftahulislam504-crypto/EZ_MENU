import '../../core/logic/bd_phone.dart';
import '../../core/utils/json_utils.dart';
import '../ordering/cart_logic.dart';
import '../ordering/order_labels.dart';
import '../ordering/order_models.dart';

/// How a discount given by staff is worked out. A percentage is taken off the
/// dishes, an amount is taken off as it is.
enum StaffDiscountKind {
  none,
  percent,
  fixed;

  /// The word the database functions expect, null for no discount.
  String? get wire {
    switch (this) {
      case StaffDiscountKind.none:
        return null;
      case StaffDiscountKind.percent:
        return 'percent';
      case StaffDiscountKind.fixed:
        return 'fixed';
    }
  }
}

/// Quick reasons offered when staff give a discount. The words picked here are
/// what the order history and the activity log show.
const List<String> staffDiscountReasons = <String>[
  'Regular guest',
  'Staff meal',
  'Complaint',
  'Owner approved',
  'Other',
];

/// What staff fill in around the dishes when they take an order themselves:
/// where it goes (table, pickup, address) and who it is for, and any promo code
/// or discount that goes with it.
class StaffOrderDraft {
  const StaffOrderDraft({
    this.type = OrderType.dineIn,
    this.tableId,
    this.guests,
    this.name = '',
    this.phone = '',
    this.note = '',
    this.zoneId,
    this.district = '',
    this.thana = '',
    this.area = '',
    this.address = '',
    this.instructions = '',
    this.scheduledFor,
    this.priority = false,
    this.assignedTo,
    this.promoCode = '',
    this.discountKind = StaffDiscountKind.none,
    this.discountValue = 0,
    this.discountReason = '',
  });

  final OrderType type;
  final String? tableId;
  final int? guests;
  final String name;
  final String phone;
  final String note;
  final String? zoneId;
  final String district;
  final String thana;
  final String area;
  final String address;
  final String instructions;
  final DateTime? scheduledFor;
  final bool priority;
  final String? assignedTo;

  /// A promo code the guest gave. Empty when there is none.
  final String promoCode;

  /// A discount given by staff (needs the discount permission). The server
  /// works out what it is worth; [discountValue] is the percentage or the amount.
  final StaffDiscountKind discountKind;
  final double discountValue;
  final String discountReason;

  bool get isDineIn => type == OrderType.dineIn;
  bool get isDelivery => type == OrderType.delivery;

  /// A discount is chosen and has a value.
  bool get hasDiscount => discountKind != StaffDiscountKind.none && discountValue > 0;

  /// The promo code without spaces, or null when none was typed.
  String? get cleanPromoCode {
    final text = promoCode.trim();
    return text.isEmpty ? null : text;
  }

  StaffOrderDraft copyWith({
    OrderType? type,
    Object? tableId = _keep,
    Object? guests = _keep,
    String? name,
    String? phone,
    String? note,
    Object? zoneId = _keep,
    String? district,
    String? thana,
    String? area,
    String? address,
    String? instructions,
    Object? scheduledFor = _keep,
    bool? priority,
    Object? assignedTo = _keep,
    String? promoCode,
    StaffDiscountKind? discountKind,
    double? discountValue,
    String? discountReason,
  }) {
    final nextType = type ?? this.type;
    final nextKind = discountKind ?? this.discountKind;
    return StaffOrderDraft(
      type: nextType,
      tableId: identical(tableId, _keep) ? this.tableId : tableId as String?,
      guests: identical(guests, _keep) ? this.guests : guests as int?,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      note: note ?? this.note,
      zoneId: identical(zoneId, _keep) ? this.zoneId : zoneId as String?,
      district: district ?? this.district,
      thana: thana ?? this.thana,
      area: area ?? this.area,
      address: address ?? this.address,
      instructions: instructions ?? this.instructions,
      // A dine-in order is served now; a time only makes sense for the others.
      scheduledFor: nextType == OrderType.dineIn
          ? null
          : (identical(scheduledFor, _keep) ? this.scheduledFor : scheduledFor as DateTime?),
      priority: priority ?? this.priority,
      assignedTo: identical(assignedTo, _keep) ? this.assignedTo : assignedTo as String?,
      promoCode: promoCode ?? this.promoCode,
      discountKind: nextKind,
      // Switching the discount off forgets its value and reason.
      discountValue: nextKind == StaffDiscountKind.none ? 0 : (discountValue ?? this.discountValue),
      discountReason: nextKind == StaffDiscountKind.none ? '' : (discountReason ?? this.discountReason),
    );
  }
}

const Object _keep = Object();

/// The number typed in the discount box. Anything that is not a positive number
/// counts as nothing typed. A comma is read as a decimal point.
double parseDiscountValue(String text) {
  final value = double.tryParse(text.trim().replaceAll(',', '.'));
  if (value == null || value.isNaN || value.isInfinite || value <= 0) return 0;
  return value;
}

/// The reason sent with a discount: the quick reason picked and what was typed.
String composeDiscountReason(String? picked, String typed) {
  final chip = (picked ?? '').trim();
  final text = typed.trim();
  String reason;
  if (chip.isEmpty || chip == 'Other') {
    reason = text;
  } else {
    reason = text.isEmpty ? chip : '$chip: $text';
  }
  return reason.length > 200 ? reason.substring(0, 200) : reason;
}

/// What is still missing before the order can be sent, in words for staff.
/// The server checks again; this saves a round trip and points at the field.
List<String> staffDraftProblems(
  StaffOrderDraft d, {
  required int lineCount,
  bool zonesExist = false,
}) {
  final out = <String>[];
  if (lineCount == 0) out.add('Add at least one dish.');
  if (d.isDineIn && d.tableId == null) out.add('Choose a table.');
  final phone = d.phone.trim();
  if (phone.isNotEmpty && !BdPhone.isValid(phone)) {
    out.add('The mobile number should look like 01XXXXXXXXX.');
  }
  if (d.isDelivery) {
    if (d.name.trim().isEmpty) out.add('Enter the customer name.');
    if (phone.isEmpty) out.add('Enter the customer mobile number.');
    if (d.address.trim().isEmpty) out.add('Enter the delivery address.');
    if (zonesExist && d.zoneId == null) out.add('Choose a delivery area.');
  }
  final guests = d.guests;
  if (guests != null && (guests < 1 || guests > 200)) out.add('Guests must be from 1 to 200.');
  if (d.discountKind != StaffDiscountKind.none) {
    if (d.discountValue <= 0) {
      out.add('Enter the discount, or switch it off.');
    } else if (d.discountKind == StaffDiscountKind.percent && d.discountValue > 100) {
      out.add('A percentage discount cannot be more than 100.');
    } else if (d.discountReason.trim().isEmpty) {
      out.add('Give a reason for the discount.');
    }
  }
  return out;
}

/// The arguments of `quote_staff_order`. The guest's phone is sent only when it
/// is a valid number, because some offers are meant for chosen or returning guests.
Map<String, dynamic> staffQuoteParams({
  required String branchId,
  required StaffOrderDraft draft,
  required List<CartLine> lines,
}) {
  final phone = draft.phone.trim();
  return <String, dynamic>{
    'p_branch_id': branchId,
    'p_order_type': draft.type.wire,
    'p_lines': cartToRpc(lines),
    'p_zone_id': draft.isDelivery ? draft.zoneId : null,
    'p_scheduled_for': draft.isDineIn ? null : draft.scheduledFor?.toUtc().toIso8601String(),
    'p_customer_phone': phone.isNotEmpty && BdPhone.isValid(phone) ? phone : null,
    'p_promo_code': draft.cleanPromoCode,
    'p_manual_type': draft.hasDiscount ? draft.discountKind.wire : null,
    'p_manual_value': draft.hasDiscount ? draft.discountValue : null,
  };
}

/// What one cart line costs on the screen: the server's price for it once the
/// quote matches the dishes on the screen, otherwise an estimate. A combo is
/// several rows in the quote that share one index, so the rows are added up.
double staffLineTotal(OrderQuote? quote, List<CartLine> lines, int index) {
  if (index < 0 || index >= lines.length) return 0;
  if (quote != null && quote.lines.isNotEmpty) {
    final indexes = <int>{for (final row in quote.lines) row.index};
    if (indexes.length == lines.length && indexes.contains(index)) {
      return quote.lineTotalFor(index);
    }
  }
  return lines[index].estimatedTotal;
}

String? _blankToNull(String value) {
  final text = value.trim();
  return text.isEmpty ? null : text;
}

/// The arguments of `create_staff_order`.
Map<String, dynamic> staffCreateParams({
  required String branchId,
  required StaffOrderDraft draft,
  required List<CartLine> lines,
  required String clientRequestId,
}) {
  return <String, dynamic>{
    'p_branch_id': branchId,
    'p_order_type': draft.type.wire,
    'p_lines': cartToRpc(lines),
    'p_table_id': draft.isDineIn ? draft.tableId : null,
    'p_guests': draft.isDineIn ? draft.guests : null,
    'p_customer_name': _blankToNull(draft.name),
    'p_customer_phone': _blankToNull(draft.phone),
    'p_note': _blankToNull(draft.note),
    'p_zone_id': draft.isDelivery ? draft.zoneId : null,
    'p_district': draft.isDelivery ? _blankToNull(draft.district) : null,
    'p_thana': draft.isDelivery ? _blankToNull(draft.thana) : null,
    'p_area': draft.isDelivery ? _blankToNull(draft.area) : null,
    'p_address': draft.isDelivery ? _blankToNull(draft.address) : null,
    'p_delivery_instructions': draft.isDelivery ? _blankToNull(draft.instructions) : null,
    'p_scheduled_for': draft.isDineIn ? null : draft.scheduledFor?.toUtc().toIso8601String(),
    'p_priority': draft.priority,
    'p_assigned_to': draft.assignedTo,
    'p_client_request_id': clientRequestId,
    'p_promo_code': draft.cleanPromoCode,
    'p_manual_type': draft.hasDiscount ? draft.discountKind.wire : null,
    'p_manual_value': draft.hasDiscount ? draft.discountValue : null,
    'p_manual_reason': draft.hasDiscount ? _blankToNull(draft.discountReason) : null,
  };
}

/// Wording for a refusal code, for staff. Falls back to the customer wording
/// for codes that mean the same thing to both.
String staffBlockerText(String code) {
  switch (code) {
    case 'table_required':
      return 'Choose a table for this order.';
    case 'table_invalid':
      return 'That table is not available any more. Choose another one.';
    case 'name_required':
      return 'Enter the customer name.';
    case 'phone_required':
      return 'Enter the customer mobile number.';
    case 'phone_invalid':
      return 'The mobile number should look like 01XXXXXXXXX.';
    case 'address_required':
      return 'Enter the delivery address.';
    case 'zone_required':
      return 'Choose a delivery area.';
    case 'zone_invalid':
      return 'That delivery area is not available any more. Choose another one.';
    case 'empty_cart':
      return 'Add at least one dish.';
    case 'guests_invalid':
      return 'Guests must be from 1 to 200.';
    case 'schedule_not_allowed':
      return 'A dine-in order cannot be scheduled.';
    case 'type_disabled':
      return 'This kind of order is switched off for the branch. Turn it on in order settings.';
    case 'discount_reason_required':
      return 'Give a reason for the discount.';
    case 'promo_invalid':
      return 'The promo code cannot be used on this order. Remove it or try another one.';
  }
  return blockerText(code, bangla: false);
}

/// The result of `create_staff_order`.
class StaffCreateResult {
  const StaffCreateResult({
    required this.ok,
    this.duplicate = false,
    this.orderId,
    this.orderNo,
    this.sessionId,
    this.total = 0,
    this.currency = 'BDT',
    this.blockers = const <String>[],
    this.issues = const <QuoteIssue>[],
  });

  final bool ok;

  /// The same request was sent twice; the first order is returned.
  final bool duplicate;
  final String? orderId;
  final String? orderNo;
  final String? sessionId;
  final double total;
  final String currency;
  final List<String> blockers;
  final List<QuoteIssue> issues;

  /// Every reason the order was refused, one sentence each.
  List<String> get problems => [
        for (final b in blockers) staffBlockerText(b),
        for (final i in issues) issueText(i.code, bangla: false),
      ];

  static StaffCreateResult parse(Object? data) {
    if (data is! Map) return const StaffCreateResult(ok: false, blockers: ['unknown']);
    final j = Map<String, dynamic>.from(data);
    if (j.boolean('ok')) {
      final order = j.jsonMap('order');
      return StaffCreateResult(
        ok: true,
        duplicate: j.boolean('duplicate'),
        orderId: order.str('id'),
        orderNo: order.str('order_no'),
        sessionId: order.str('session_id'),
        total: order.number('total'),
        currency: order.str('currency') ?? 'BDT',
      );
    }
    return StaffCreateResult(
      ok: false,
      blockers: j.stringList('blockers'),
      issues: [for (final i in j.mapList('issues')) QuoteIssue.fromJson(i)],
    );
  }
}

/// The dishes of an earlier order, to start a new one from (`get_reorder_lines`).
class ReorderPlan {
  const ReorderPlan({required this.type, required this.lines});

  final OrderType? type;
  final List<CartLine> lines;

  static ReorderPlan? tryParse(Object? data) {
    if (data is! Map) return null;
    final j = Map<String, dynamic>.from(data);
    if (j['error'] != null) return null;
    var lines = <CartLine>[];
    for (final row in j.mapList('lines')) {
      final itemId = row.str('item_id');
      if (itemId == null) continue;
      final options = row.stringList('option_ids');
      final note = row.str('note');
      final line = CartLine(
        id: cartLineKey(itemId, options, note),
        itemId: itemId,
        quantity: row.integer('quantity', fallback: 1),
        optionIds: options,
        note: note,
        nameEn: row.str('name_en'),
        nameBn: row.str('name_bn'),
      );
      lines = cartAdd(lines, line).lines;
    }
    return ReorderPlan(type: orderTypeFromWire(j.str('order_type')), lines: lines);
  }
}

/// Dish name for a staff screen: English first, Bangla when that is all there is.
String staffLineName(CartLine line) {
  final en = (line.nameEn ?? '').trim();
  if (en.isNotEmpty) return en;
  final bn = (line.nameBn ?? '').trim();
  return bn.isNotEmpty ? bn : 'Dish';
}

/// The options chosen on a line, as one line of text.
String staffLineChoices(CartLine line) {
  final labels = line.optionLabelsEn.isNotEmpty ? line.optionLabelsEn : line.optionLabelsBn;
  return labels.join(', ');
}
