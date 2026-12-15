import '../ordering/order_models.dart';
import 'order_permissions.dart';

/// One move of an order to its next status.
class OrderStep {
  const OrderStep({required this.toStatus, required this.label, required this.doneText});

  /// The status the database is asked to move the order to.
  final String toStatus;

  /// The button text ("Accept order").
  final String label;

  /// The confirmation shown afterwards ("Order accepted").
  final String doneText;
}

/// The next step for an order, following the same rules as the database
/// (`set_order_status`). Null when the order is waiting for something that is
/// not a status change (online payment) or is finished.
///
/// A served order moves to `completed` only when nothing is left to pay; that
/// case is handled by [primaryActionFor], which offers "Collect payment"
/// first.
OrderStep? nextStep(String status, String orderType) {
  switch (status) {
    case OrderStatus.fresh:
      return const OrderStep(
        toStatus: OrderStatus.confirmed,
        label: 'Accept order',
        doneText: 'Order accepted',
      );
    case OrderStatus.confirmed:
      return const OrderStep(
        toStatus: OrderStatus.preparing,
        label: 'Start preparing',
        doneText: 'Kitchen started',
      );
    case OrderStatus.preparing:
      return const OrderStep(
        toStatus: OrderStatus.ready,
        label: 'Mark ready',
        doneText: 'Order is ready',
      );
    case OrderStatus.ready:
      if (orderType == 'delivery') {
        return const OrderStep(
          toStatus: OrderStatus.outForDelivery,
          label: 'Send out for delivery',
          doneText: 'Out for delivery',
        );
      }
      if (orderType == 'takeaway') {
        return const OrderStep(
          toStatus: OrderStatus.served,
          label: 'Mark handed over',
          doneText: 'Handed over to the customer',
        );
      }
      return const OrderStep(
        toStatus: OrderStatus.served,
        label: 'Mark served',
        doneText: 'Order served',
      );
    case OrderStatus.outForDelivery:
      return const OrderStep(
        toStatus: OrderStatus.served,
        label: 'Mark delivered',
        doneText: 'Order delivered',
      );
    case OrderStatus.served:
      return const OrderStep(
        toStatus: OrderStatus.completed,
        label: 'Complete order',
        doneText: 'Order completed',
      );
  }
  return null;
}

/// The statuses an order can still be cancelled from (the database allows it
/// for every live status, and for one waiting for online payment).
bool canCancelStatus(String status) {
  switch (status) {
    case OrderStatus.pendingPayment:
    case OrderStatus.fresh:
    case OrderStatus.confirmed:
    case OrderStatus.preparing:
    case OrderStatus.ready:
    case OrderStatus.outForDelivery:
      return true;
  }
  return false;
}

/// A brand new order is declined; one the kitchen already knows about is
/// cancelled.
bool isDecline(String status) => status == OrderStatus.fresh;

/// The status the order moves to when it is declined or cancelled.
String cancelTarget(String status) =>
    isDecline(status) ? OrderStatus.rejected : OrderStatus.cancelled;

String cancelButtonLabel(String status) => isDecline(status) ? 'Decline order' : 'Cancel order';

enum PrimaryKind { advance, collectPayment }

/// What the big button on the board card and the detail screen does.
class PrimaryAction {
  const PrimaryAction.advance(OrderStep this.step)
      : kind = PrimaryKind.advance,
        label = '';

  const PrimaryAction.collect()
      : kind = PrimaryKind.collectPayment,
        step = null,
        label = 'Collect payment';

  final PrimaryKind kind;
  final OrderStep? step;
  final String label;

  String get text => step?.label ?? label;
}

/// The one thing to do next, or null when the person has nothing to do here
/// (not allowed, waiting for the customer, or finished).
PrimaryAction? primaryActionFor({
  required String status,
  required String orderType,
  required double amountDue,
  required OrderPermissions can,
}) {
  if (status == OrderStatus.served) {
    if (amountDue >= 0.005) {
      return can.canTakePayments ? const PrimaryAction.collect() : null;
    }
    return can.canOperate ? PrimaryAction.advance(nextStep(status, orderType)!) : null;
  }
  final step = nextStep(status, orderType);
  if (step == null || !can.canOperate) return null;
  return PrimaryAction.advance(step);
}

/// A sentence under the actions when the person cannot do the next step.
String? waitingNote({
  required String status,
  required double amountDue,
  required OrderPermissions can,
}) {
  if (status == OrderStatus.pendingPayment) {
    return 'Waiting for the customer to pay online. The order moves on by itself once the payment is confirmed.';
  }
  if (status == OrderStatus.served && amountDue >= 0.005 && !can.canTakePayments && can.canOperate) {
    return 'Payment is still due. A cashier or manager has to collect it before the order is completed.';
  }
  return null;
}

/// Extra actions beside the primary one, in the order they are listed.
enum SecondaryAction { collectPayment, editItems, discount, refund, receipt, cancel }

/// Whether the order can be edited in terms of its status (before ready).
bool statusAllowsItemEdit(String status) =>
    status == OrderStatus.fresh || status == OrderStatus.confirmed || status == OrderStatus.preparing;

/// Money can still be collected: the order is open, is not waiting for the
/// gateway and something is due.
bool statusAllowsPayment(String status) =>
    status != OrderStatus.cancelled &&
    status != OrderStatus.rejected &&
    status != OrderStatus.completed &&
    status != OrderStatus.pendingPayment;

/// A discount can be given or changed while the order is open. An online order
/// that still waits for the gateway keeps its price, because the guest is asked
/// to pay that exact amount.
bool statusAllowsDiscount(String status) =>
    status != OrderStatus.cancelled &&
    status != OrderStatus.rejected &&
    status != OrderStatus.completed &&
    status != OrderStatus.pendingPayment;

List<SecondaryAction> secondaryActionsFor({
  required String status,
  required double amountDue,
  required double refundable,
  required OrderPermissions can,
  bool primaryIsCollect = false,
}) {
  return [
    if (!primaryIsCollect &&
        can.canTakePayments &&
        statusAllowsPayment(status) &&
        amountDue >= 0.005)
      SecondaryAction.collectPayment,
    if (can.canEditItems && statusAllowsItemEdit(status)) SecondaryAction.editItems,
    if (can.canDiscount && statusAllowsDiscount(status)) SecondaryAction.discount,
    if (can.canRefund && refundable >= 0.005) SecondaryAction.refund,
    SecondaryAction.receipt,
    if (can.canCancel && canCancelStatus(status)) SecondaryAction.cancel,
  ];
}

// ---- reasons ----------------------------------------------------------------------------

const String otherReason = 'Other';

/// Quick reasons offered when declining or cancelling. The text the person
/// picks is what the customer and the order history show.
List<String> cancelReasonsFor(String status, String orderType) {
  if (isDecline(status)) {
    return [
      'An item is sold out',
      'The kitchen is too busy',
      'We are closing soon',
      if (orderType == 'delivery') 'We do not deliver to that address',
      'We could not reach the customer',
      otherReason,
    ];
  }
  return [
    'The customer asked to cancel',
    'An item is sold out',
    'The kitchen cannot make it',
    if (orderType == 'delivery') 'We could not reach the customer',
    'Duplicate order',
    'Placed by mistake',
    otherReason,
  ];
}

class ReasonCheck {
  const ReasonCheck({this.reason, this.error});

  final String? reason;
  final String? error;

  bool get ok => error == null && reason != null;
}

/// Turns the picked chip and the typed text into the reason sent to the
/// database (at most 300 characters).
ReasonCheck checkReason({String? picked, String typed = ''}) {
  final text = typed.trim();
  final chip = picked?.trim() ?? '';
  if (chip.isEmpty && text.isEmpty) {
    return const ReasonCheck(error: 'Choose a reason or write one');
  }
  if (chip == otherReason && text.isEmpty) {
    return const ReasonCheck(error: 'Write the reason');
  }
  var reason = chip.isEmpty || chip == otherReason ? text : chip;
  if (chip.isNotEmpty && chip != otherReason && text.isNotEmpty) {
    reason = '$chip: $text';
  }
  if (reason.length > 300) reason = reason.substring(0, 300);
  return ReasonCheck(reason: reason);
}
