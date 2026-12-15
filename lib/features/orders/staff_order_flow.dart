import '../../core/logic/bd_phone.dart';
import '../ordering/cart_logic.dart';
import '../ordering/order_labels.dart';
import '../ordering/order_models.dart';
import 'staff_order_logic.dart';

/// How the staff order screen was opened. It is the key of the builder, so two
/// different starting points never share a half-filled order.
class StaffOrderArgs {
  const StaffOrderArgs({
    this.type,
    this.tableId,
    this.sessionId,
    this.copyOf,
    this.addTo,
  });

  /// dine_in, takeaway or delivery. Null lets the branch settings choose.
  final String? type;

  /// A table to seat the order at.
  final String? tableId;

  /// A running sitting the order joins (its table is used).
  final String? sessionId;

  /// An earlier order to start from.
  final String? copyOf;

  /// A running order to add dishes to. The screen then only collects dishes.
  final String? addTo;

  bool get isAddition => addTo != null;

  @override
  bool operator ==(Object other) =>
      other is StaffOrderArgs &&
      other.type == type &&
      other.tableId == tableId &&
      other.sessionId == sessionId &&
      other.copyOf == copyOf &&
      other.addTo == addTo;

  @override
  int get hashCode => Object.hash(type, tableId, sessionId, copyOf, addTo);
}

/// Everything the staff order screen holds while dishes are picked.
class StaffBuilderState {
  const StaffBuilderState({
    this.draft = const StaffOrderDraft(),
    this.lines = const <CartLine>[],
    this.quote,
    this.quoting = false,
    this.quoteError,
    this.sending = false,
    this.clientRequestId = '',
    this.typeChosen = false,
  });

  final StaffOrderDraft draft;
  final List<CartLine> lines;

  /// The server's price for [lines]; null until the first answer.
  final OrderQuote? quote;
  final bool quoting;
  final String? quoteError;
  final bool sending;

  /// Sent with the order so a second tap or a retry never makes two orders.
  final String clientRequestId;

  /// The person (or a link) chose the type; the branch default no longer applies.
  final bool typeChosen;

  int get count => cartCount(lines);
  bool get isEmpty => lines.isEmpty;

  StaffBuilderState copyWith({
    StaffOrderDraft? draft,
    List<CartLine>? lines,
    Object? quote = _keep,
    bool? quoting,
    Object? quoteError = _keep,
    bool? sending,
    String? clientRequestId,
    bool? typeChosen,
  }) {
    return StaffBuilderState(
      draft: draft ?? this.draft,
      lines: lines ?? this.lines,
      quote: identical(quote, _keep) ? this.quote : quote as OrderQuote?,
      quoting: quoting ?? this.quoting,
      quoteError: identical(quoteError, _keep) ? this.quoteError : quoteError as String?,
      sending: sending ?? this.sending,
      clientRequestId: clientRequestId ?? this.clientRequestId,
      typeChosen: typeChosen ?? this.typeChosen,
    );
  }
}

const Object _keep = Object();

/// The kinds of order staff may take here: what the branch has switched on.
/// When the settings are not known yet every kind is offered and the server
/// decides.
List<OrderType> staffTypeChoices(OrderOptions? options) {
  if (options == null) return OrderType.values;
  final enabled = options.enabledTypes;
  return enabled.isEmpty ? OrderType.values : enabled;
}

/// The draft a screen starts with.
StaffOrderDraft staffStartDraft(StaffOrderArgs args, {OrderOptions? options}) {
  final choices = staffTypeChoices(options);
  var type = orderTypeFromWire(args.type);
  if (type == null && (args.tableId != null || args.sessionId != null)) type = OrderType.dineIn;
  if (type == null || !choices.contains(type)) {
    type = choices.contains(OrderType.dineIn) ? OrderType.dineIn : choices.first;
  }
  return StaffOrderDraft(type: type, tableId: type == OrderType.dineIn ? args.tableId : null);
}

/// Whether the dishes or the details changed in a way that needs a new price.
/// Notes and the customer's name do not change the price. The promo code, the
/// discount and a valid phone number do: offers can be meant for one guest.
/// The reason for a discount does not.
String staffQuoteKey(StaffOrderDraft draft, List<CartLine> lines) {
  final phone = draft.phone.trim();
  final parts = <String>[
    draft.type.wire,
    draft.isDelivery ? (draft.zoneId ?? '') : '',
    draft.isDineIn ? '' : (draft.scheduledFor?.toUtc().toIso8601String() ?? ''),
    draft.cleanPromoCode ?? '',
    draft.hasDiscount ? '${draft.discountKind.name}:${draft.discountValue}' : '',
    phone.isNotEmpty && BdPhone.isValid(phone) ? phone : '',
    for (final line in lines) '${line.id}x${line.quantity}',
  ];
  return parts.join('|');
}

/// Number of [itemId] on the order, whatever its options.
int staffCountOf(List<CartLine> lines, String itemId) {
  var total = 0;
  for (final line in lines) {
    if (line.itemId == itemId) total += line.quantity;
  }
  return total;
}

/// The line to lower when a dish is tapped "minus" in the menu list: the last
/// line of that dish. A combo line keeps the combo's id as its item id, so this
/// and [staffCountOf] work for combos too.
CartLine? staffLastLineOf(List<CartLine> lines, String itemId) {
  CartLine? found;
  for (final line in lines) {
    if (line.itemId == itemId) found = line;
  }
  return found;
}

/// Why the order cannot be sent yet, in words for staff. Empty means it can.
List<String> staffSendProblems(
  StaffBuilderState state, {
  bool zonesExist = false,
  bool isAddition = false,
}) {
  if (isAddition) {
    return [if (state.lines.isEmpty) 'Add at least one dish.'];
  }
  final out = staffDraftProblems(state.draft, lineCount: state.lines.length, zonesExist: zonesExist);
  final quote = state.quote;
  if (out.isEmpty && quote != null) {
    for (final issue in quote.issues) {
      out.add(issueLineText(issue, state.lines));
    }
    for (final blocker in quote.blockers) {
      final text = staffBlockerText(blocker);
      if (!out.contains(text)) out.add(text);
    }
  }
  return out;
}

/// A sentence for a dish the server cannot take right now. [QuoteIssue.line]
/// counts from zero, in the order the lines were sent.
String issueLineText(QuoteIssue issue, List<CartLine> lines) {
  final name = issue.line >= 0 && issue.line < lines.length ? staffLineName(lines[issue.line]) : 'A dish';
  final what = issueText(issue.code, bangla: false);
  final fix = issueMeansRemove(issue.code) ? ' Remove it to continue.' : '';
  return '$name: $what$fix';
}

/// "3 dishes" / "1 dish".
String dishCountText(int count) => count == 1 ? '1 dish' : '$count dishes';
