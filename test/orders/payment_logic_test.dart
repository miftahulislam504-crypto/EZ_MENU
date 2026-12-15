import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:ez_menu/features/orders/item_edit_logic.dart';
import 'package:ez_menu/features/orders/payment_logic.dart';
import 'package:flutter_test/flutter_test.dart';

PaymentView pay(String method, {double amount = 100, bool refund = false, DateTime? at, String status = 'succeeded'}) =>
    PaymentView(
      id: '$method$amount${at?.millisecondsSinceEpoch ?? 0}',
      kind: refund ? 'refund' : 'payment',
      method: method,
      amount: amount,
      status: status,
      completedAt: at,
    );

void main() {
  group('rounding and text', () {
    test('roundMoney removes float noise', () {
      expect(roundMoney(0.1 + 0.2), 0.3);
      expect(roundMoney(10.005), anyOf([10.01, 10.0]));
    });

    test('amountFieldText', () {
      expect(amountFieldText(1250), '1250');
      expect(amountFieldText(99.5), '99.5');
      expect(amountFieldText(99.55), '99.55');
      expect(amountFieldText(0.1 + 0.2), '0.3');
    });

    test('reference labels', () {
      expect(PayMethod.needsReference('card'), isTrue);
      expect(PayMethod.needsReference('mfs'), isTrue);
      expect(PayMethod.needsReference('cash'), isFalse);
      expect(PayMethod.needsReference('other'), isFalse);
      expect(PayMethod.referenceLabel('mfs'), contains('TrxID'));
    });

    test('collectable methods leave out online', () {
      expect(PayMethod.collectable.contains('online'), isFalse);
      expect(PayMethod.collectable.length, 4);
    });
  });

  group('cash quick amounts', () {
    test('exact first, then notes above it', () {
      expect(cashQuickAmounts(740), [740, 750, 800, 1000]);
    });

    test('round amounts do not repeat', () {
      expect(cashQuickAmounts(1000), [1000]);
      expect(cashQuickAmounts(500), [500, 1000]);
    });

    test('never below the amount, at most four', () {
      final list = cashQuickAmounts(1234);
      expect(list.length, lessThanOrEqualTo(4));
      expect(list.every((v) => v >= 1234), isTrue);
      expect(list.first, 1234);
    });

    test('nothing due gives nothing', () {
      expect(cashQuickAmounts(0), isEmpty);
    });
  });

  group('collecting a payment', () {
    test('cash in full with no cash entered means no change', () {
      final c = const PaymentDraft(amount: '500').check(due: 500);
      expect(c.ok, isTrue);
      expect(c.amount, 500);
      expect(c.tendered, 500);
      expect(c.change, 0);
    });

    test('cash with change', () {
      final c = const PaymentDraft(amount: '740', tendered: '1000').check(due: 740);
      expect(c.ok, isTrue);
      expect(c.change, 260);
      expect(c.remainingAfter(740), 0);
    });

    test('part payment leaves the rest', () {
      final c = const PaymentDraft(amount: '300').check(due: 740);
      expect(c.ok, isTrue);
      expect(c.remainingAfter(740), 440);
    });

    test('more than due is refused', () {
      final c = const PaymentDraft(amount: '800').check(due: 740);
      expect(c.ok, isFalse);
      expect(c.amountError, contains('more than'));
    });

    test('empty, zero and nonsense amounts', () {
      expect(const PaymentDraft().check(due: 100).amountError, 'Enter the amount received');
      expect(const PaymentDraft(amount: '0').check(due: 100).ok, isFalse);
      expect(const PaymentDraft(amount: 'abc').check(due: 100).amountError, 'Enter a valid amount');
      expect(const PaymentDraft(amount: '-5').check(due: 100).ok, isFalse);
    });

    test('Bangla digits and commas are understood', () {
      final c = const PaymentDraft(amount: '১,২৫০').check(due: 1250);
      expect(c.ok, isTrue);
      expect(c.amount, 1250);
    });

    test('cash handed over below the amount is refused', () {
      final c = const PaymentDraft(amount: '500', tendered: '400').check(due: 500);
      expect(c.ok, isFalse);
      expect(c.tenderedError, contains('less than'));
    });

    test('card and mobile banking need a reference', () {
      expect(const PaymentDraft(method: 'card', amount: '100').check(due: 100).ok, isFalse);
      expect(const PaymentDraft(method: 'mfs', amount: '100', reference: ' ').check(due: 100).ok, isFalse);
      expect(const PaymentDraft(method: 'mfs', amount: '100', reference: '9XK2LM').check(due: 100).ok, isTrue);
      expect(const PaymentDraft(method: 'card', amount: '100', reference: '1234').check(due: 100).ok, isTrue);
    });

    test('other needs no reference and ignores the cash field', () {
      final c = const PaymentDraft(method: 'other', amount: '100', tendered: 'zzz').check(due: 100);
      expect(c.ok, isTrue);
      expect(c.tendered, isNull);
    });

    test('a one paisa rounding gap is accepted', () {
      expect(const PaymentDraft(amount: '100.004').check(due: 100).ok, isTrue);
    });
  });

  group('refunds', () {
    test('refundable amount', () {
      expect(refundableAmount(amountPaid: 500, amountRefunded: 200), 300);
      expect(refundableAmount(amountPaid: 500, amountRefunded: 500), 0);
      expect(refundableAmount(amountPaid: 0, amountRefunded: 0), 0);
      expect(refundableAmount(amountPaid: 100, amountRefunded: 150), 0);
    });

    test('online is offered only after an online payment', () {
      expect(refundMethodsFor([pay('cash')]), ['cash', 'card', 'mfs', 'other']);
      expect(refundMethodsFor([pay('online')]), ['cash', 'card', 'mfs', 'online', 'other']);
      expect(refundMethodsFor([pay('online', refund: true)]).contains('online'), isFalse);
      expect(refundMethodsFor([pay('online', status: 'failed')]).contains('online'), isFalse);
    });

    test('suggests how the customer paid last', () {
      final early = DateTime(2026, 11, 26, 10);
      final late = DateTime(2026, 11, 26, 12);
      expect(suggestedRefundMethod([pay('cash', at: early), pay('mfs', at: late)]), 'mfs');
      expect(suggestedRefundMethod([pay('mfs', at: late), pay('cash', at: early)]), 'mfs');
      expect(suggestedRefundMethod([pay('online', at: late)]), 'online');
      expect(suggestedRefundMethod(const []), 'cash');
      expect(suggestedRefundMethod([pay('cash', refund: true)]), 'cash');
    });

    test('a valid refund', () {
      final c = const RefundDraft(amount: '200', reason: 'Order was cancelled').check(refundable: 500);
      expect(c.ok, isTrue);
      expect(c.amount, 200);
    });

    test('more than was paid is refused', () {
      final c = const RefundDraft(amount: '501', reason: 'x').check(refundable: 500);
      expect(c.ok, isFalse);
      expect(c.amountError, contains('at most'));
    });

    test('reason and amount are required', () {
      final c = const RefundDraft().check(refundable: 500);
      expect(c.amountError, isNotNull);
      expect(c.reasonError, isNotNull);
      expect(const RefundDraft(amount: '10', reason: '  ').check(refundable: 500).ok, isFalse);
    });

    test('the note explains what the app does and does not do', () {
      expect(refundMethodNote('online'), contains('gateway'));
      expect(refundMethodNote('cash'), contains('cash'));
      expect(refundMethodNote('other'), isNotEmpty);
    });
  });

  group('editing items', () {
    List<OrderItemView> items() => const [
          OrderItemView(
            id: 'l1',
            nameEn: 'Beef burger',
            quantity: 2,
            unitPrice: 350,
            options: [OrderOptionLine(nameEn: 'Extra cheese'), OrderOptionLine(nameBn: 'সস')],
          ),
          OrderItemView(id: 'l2', nameBn: 'কোলা', quantity: 1, unitPrice: 50),
        ];

    test('starts without changes', () {
      final d = ItemEditDraft.fromItems(items());
      expect(d.hasChanges, isFalse);
      expect(d.changes, isEmpty);
      expect(d.remainingLines, 2);
      expect(d.itemsSubtotal, 750);
      expect(d.lines.first.detail, 'Extra cheese, সস');
      expect(d.lines.last.name, 'কোলা');
    });

    test('a changed quantity is sent, an unchanged one is not', () {
      final d = ItemEditDraft.fromItems(items()).setQuantity('l1', 1);
      expect(d.changes, [
        {'line_id': 'l1', 'quantity': 1},
      ]);
      expect(d.itemsSubtotal, 400);
      expect(d.originalSubtotal, 750);
    });

    test('quantity zero removes the line', () {
      final d = ItemEditDraft.fromItems(items()).setQuantity('l2', 0);
      expect(d.removedLines, 1);
      expect(d.remainingLines, 1);
      expect(d.changes.single['quantity'], 0);
    });

    test('changing back to the original is no change', () {
      final d = ItemEditDraft.fromItems(items()).setQuantity('l1', 5).setQuantity('l1', 2);
      expect(d.hasChanges, isFalse);
    });

    test('steps stay between 0 and 99', () {
      var d = ItemEditDraft.fromItems(items());
      d = d.step('l2', -5);
      expect(d.lines.last.quantity, 0);
      d = d.setQuantity('l2', 98).step('l2', 5);
      expect(d.lines.last.quantity, maxLineQuantity);
      expect(d.step('missing', 1).lines.length, 2);
    });

    test('validation', () {
      final base = ItemEditDraft.fromItems(items());
      expect(base.validate(reason: 'x'), contains('at least one quantity'));
      final changed = base.setQuantity('l1', 3);
      expect(changed.validate(reason: ''), contains('reason'));
      expect(changed.validate(reason: 'Customer changed the order'), isNull);
      final allGone = base.setQuantity('l1', 0).setQuantity('l2', 0);
      expect(allGone.validate(reason: 'x'), contains('Cancel the order'));
    });

    test('Bangla names when asked', () {
      final d = ItemEditDraft.fromItems(
        const [OrderItemView(id: 'a', nameEn: 'Tea', nameBn: 'চা', quantity: 1)],
        bangla: true,
      );
      expect(d.lines.single.name, 'চা');
    });
  });
}
