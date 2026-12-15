import '../../core/logic/money.dart';
import '../ordering/order_models.dart';

/// How a customer can pay at the counter or to a rider.
class PayMethod {
  const PayMethod._();

  static const String cash = 'cash';
  static const String card = 'card';
  static const String mfs = 'mfs';
  static const String online = 'online';
  static const String other = 'other';

  /// Methods staff can record a payment with. Online payments only ever come
  /// from the gateway.
  static const List<String> collectable = [cash, card, mfs, other];

  /// Card slips and mobile banking messages carry a reference worth keeping.
  static bool needsReference(String method) => method == card || method == mfs;

  static String referenceLabel(String method) {
    switch (method) {
      case card:
        return 'Slip or approval number';
      case mfs:
        return 'Transaction ID (TrxID)';
    }
    return 'Reference';
  }

  static String shortLabel(String method) {
    switch (method) {
      case cash:
        return 'Cash';
      case card:
        return 'Card';
      case mfs:
        return 'bKash / Nagad';
      case online:
        return 'Online';
      case other:
        return 'Other';
    }
    return method;
  }
}

/// Money rounded to whole paisa, so 0.1 + 0.2 never shows as 0.30000000000000004.
double roundMoney(double value) => (value * 100).roundToDouble() / 100;

/// Amounts as plain text for a field ("1250" or "99.5").
String amountFieldText(double value) {
  final rounded = roundMoney(value);
  if (rounded == rounded.roundToDouble()) return rounded.toStringAsFixed(0);
  var text = rounded.toStringAsFixed(2);
  if (text.endsWith('0')) text = text.substring(0, text.length - 1);
  return text;
}

/// Buttons under the cash field: the exact amount, then the notes a customer
/// is likely to hand over (never below the amount).
List<double> cashQuickAmounts(double due) {
  final exact = roundMoney(due);
  if (exact <= 0) return const <double>[];
  double up(double step) => (exact / step).ceil() * step;
  final values = <double>{exact, up(50), up(100), up(500), up(1000)};
  final sorted = values.toList()..sort();
  if (sorted.length > 4) {
    // Keep the exact amount and the three smallest round-ups.
    return sorted.take(4).toList();
  }
  return sorted;
}

// ---- collecting a payment ------------------------------------------------------------------

/// What the person typed into the "Collect payment" sheet.
class PaymentDraft {
  const PaymentDraft({
    this.method = PayMethod.cash,
    this.amount = '',
    this.tendered = '',
    this.reference = '',
    this.note = '',
  });

  final String method;
  final String amount;
  final String tendered;
  final String reference;
  final String note;

  PaymentCheck check({required double due}) {
    final cleanDue = roundMoney(due);
    String? amountError;
    String? tenderedError;
    String? referenceError;

    final parsed = parseMoneyText(amount);
    var value = parsed == null ? 0.0 : roundMoney(parsed);
    if (parsed == null) {
      amountError = amount.trim().isEmpty ? 'Enter the amount received' : 'Enter a valid amount';
    } else if (value <= 0) {
      amountError = 'Enter an amount above zero';
    } else if (value > cleanDue + 0.0049) {
      amountError = 'This is more than what is due (${formatAmount(cleanDue)})';
    }

    double? handed;
    var change = 0.0;
    if (method == PayMethod.cash) {
      final text = tendered.trim();
      if (text.isEmpty) {
        handed = value;
      } else {
        final t = parseMoneyText(text);
        if (t == null) {
          tenderedError = 'Enter a valid amount';
        } else if (amountError == null && roundMoney(t) < value) {
          tenderedError = 'The cash handed over is less than the amount';
        } else {
          handed = roundMoney(t);
        }
      }
      if (handed != null && amountError == null) change = roundMoney(handed - value);
    }

    if (PayMethod.needsReference(method) && reference.trim().isEmpty) {
      referenceError = 'Enter the ${PayMethod.referenceLabel(method).toLowerCase()}';
    }

    return PaymentCheck(
      amount: amountError == null ? value : 0,
      amountError: amountError,
      tendered: handed,
      tenderedError: tenderedError,
      change: change,
      referenceError: referenceError,
    );
  }

  PaymentDraft copyWith({
    String? method,
    String? amount,
    String? tendered,
    String? reference,
    String? note,
  }) =>
      PaymentDraft(
        method: method ?? this.method,
        amount: amount ?? this.amount,
        tendered: tendered ?? this.tendered,
        reference: reference ?? this.reference,
        note: note ?? this.note,
      );
}

class PaymentCheck {
  const PaymentCheck({
    this.amount = 0,
    this.amountError,
    this.tendered,
    this.tenderedError,
    this.change = 0,
    this.referenceError,
  });

  final double amount;
  final String? amountError;
  final double? tendered;
  final String? tenderedError;
  final double change;
  final String? referenceError;

  bool get ok => amountError == null && tenderedError == null && referenceError == null;

  /// Money that stays on the order after this payment.
  double remainingAfter(double due) {
    final left = roundMoney(due - amount);
    return left < 0 ? 0 : left;
  }
}

// ---- refunds ------------------------------------------------------------------------------------

/// What was paid and not yet given back.
double refundableAmount({required double amountPaid, required double amountRefunded}) {
  final left = roundMoney(amountPaid - amountRefunded);
  return left < 0 ? 0 : left;
}

/// How money can be returned. "Online" is offered only when part of the order
/// was paid through the gateway.
List<String> refundMethodsFor(List<PaymentView> payments) {
  final paidOnline = payments.any((p) => !p.isRefund && p.succeeded && p.method == PayMethod.online);
  return [
    PayMethod.cash,
    PayMethod.card,
    PayMethod.mfs,
    if (paidOnline) PayMethod.online,
    PayMethod.other,
  ];
}

/// The refund method that matches how the customer paid last.
String suggestedRefundMethod(List<PaymentView> payments) {
  PaymentView? last;
  for (final p in payments) {
    if (p.isRefund || !p.succeeded) continue;
    final at = p.completedAt ?? p.createdAt;
    final lastAt = last == null ? null : (last.completedAt ?? last.createdAt);
    if (last == null || (at != null && (lastAt == null || at.isAfter(lastAt)))) last = p;
  }
  if (last == null) return PayMethod.cash;
  if (PayMethod.collectable.contains(last.method) || last.method == PayMethod.online) {
    return last.method;
  }
  return PayMethod.other;
}

class RefundDraft {
  const RefundDraft({
    this.method = PayMethod.cash,
    this.amount = '',
    this.reason = '',
    this.reference = '',
  });

  final String method;
  final String amount;
  final String reason;
  final String reference;

  RefundCheck check({required double refundable}) {
    final cleanMax = roundMoney(refundable);
    String? amountError;
    String? reasonError;

    final parsed = parseMoneyText(amount);
    final value = parsed == null ? 0.0 : roundMoney(parsed);
    if (parsed == null) {
      amountError = amount.trim().isEmpty ? 'Enter the amount to refund' : 'Enter a valid amount';
    } else if (value <= 0) {
      amountError = 'Enter an amount above zero';
    } else if (value > cleanMax + 0.0049) {
      amountError = 'You can refund at most ${formatAmount(cleanMax)}';
    }
    if (reason.trim().isEmpty) reasonError = 'Give a reason for the refund';

    return RefundCheck(
      amount: amountError == null ? value : 0,
      amountError: amountError,
      reasonError: reasonError,
    );
  }

  RefundDraft copyWith({String? method, String? amount, String? reason, String? reference}) =>
      RefundDraft(
        method: method ?? this.method,
        amount: amount ?? this.amount,
        reason: reason ?? this.reason,
        reference: reference ?? this.reference,
      );
}

class RefundCheck {
  const RefundCheck({this.amount = 0, this.amountError, this.reasonError});

  final double amount;
  final String? amountError;
  final String? reasonError;

  bool get ok => amountError == null && reasonError == null;
}

/// Reasons offered as chips on the refund sheet.
const List<String> refundReasons = [
  'Order was cancelled',
  'Item removed from the order',
  'Customer was overcharged',
  'Food quality problem',
  'Paid twice',
];

/// The note on the refund sheet for a given method.
String refundMethodNote(String method) {
  switch (method) {
    case PayMethod.online:
      return 'This records the refund in EZ Menu. The money itself must be returned from your '
          'payment gateway panel (for example SSLCommerz).';
    case PayMethod.cash:
      return 'Hand the cash back to the customer, then record it here.';
    case PayMethod.card:
      return 'Reverse the card payment on your terminal first, then record it here.';
    case PayMethod.mfs:
      return 'Send the money back from your merchant account first, then record it here.';
  }
  return 'Return the money first, then record it here.';
}
