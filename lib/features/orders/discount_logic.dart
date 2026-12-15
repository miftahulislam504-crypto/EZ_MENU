import '../../core/logic/money.dart';
import '../ordering/order_models.dart';
import 'payment_logic.dart';
import 'staff_order_logic.dart';

/// How much of an order a discount of the restaurant's own can still take off:
/// the dishes after offers and points. The database uses the same room, so a
/// discount that fits here is accepted there.
double discountRoom(OrderHeader order) {
  final room = order.subtotal - order.promoDiscount - order.loyaltyDiscount;
  return room > 0 ? roundMoney(room) : 0;
}

/// What staff typed in the discount sheet, checked.
class DiscountCheck {
  const DiscountCheck({this.amount = 0, this.valueError, this.reasonError});

  /// What the discount is worth in money. Zero until the value is usable.
  final double amount;
  final String? valueError;
  final String? reasonError;

  bool get ok => valueError == null && reasonError == null && amount > 0;
}

/// Checks a discount before it is sent. [kind] is a percentage or an amount,
/// [value] and [reason] are what was typed, [room] comes from [discountRoom].
DiscountCheck checkDiscount({
  required StaffDiscountKind kind,
  required String value,
  required String reason,
  required double room,
  String currency = 'BDT',
}) {
  final number = parseDiscountValue(value);
  String? valueError;
  var amount = 0.0;
  if (number <= 0) {
    valueError = 'Enter the discount.';
  } else if (kind == StaffDiscountKind.percent) {
    if (number > 100) {
      valueError = 'A percentage cannot be more than 100.';
    } else {
      amount = roundMoney(room * number / 100);
    }
  } else {
    amount = roundMoney(number);
    if (amount > room + 0.004) {
      valueError = 'The discount is more than the dishes cost (${formatMoney(room, currency: currency)}).';
      amount = 0;
    }
  }
  if (valueError == null && amount <= 0) {
    valueError = 'The discount would take nothing off this order.';
  }
  final reasonError = reason.trim().isEmpty ? 'Give a reason for the discount.' : null;
  return DiscountCheck(amount: amount, valueError: valueError, reasonError: reasonError);
}
