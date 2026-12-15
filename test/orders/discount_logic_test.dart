import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:ez_menu/features/orders/discount_logic.dart';
import 'package:ez_menu/features/orders/staff_order_logic.dart';
import 'package:flutter_test/flutter_test.dart';

OrderHeader order({
  double subtotal = 1000,
  double promo = 0,
  double loyalty = 0,
  double manual = 0,
  String? reason,
}) =>
    OrderHeader.fromJson({
      'id': 'o1',
      'order_no': '1042',
      'subtotal': subtotal,
      'promo_discount': promo,
      'loyalty_discount': loyalty,
      'manual_discount': manual,
      'manual_discount_reason': reason,
      'discount_total': promo + loyalty + manual,
      'currency': 'BDT',
    });

void main() {
  group('room for a discount', () {
    test('the dishes when nothing else was taken off', () {
      expect(discountRoom(order()), 1000);
    });

    test('offers and points come off first', () {
      expect(discountRoom(order(promo: 150, loyalty: 50)), 800);
    });

    test('an earlier discount of the restaurant does not shrink the room, a new one replaces it', () {
      expect(discountRoom(order(promo: 100, manual: 200)), 900);
    });

    test('never below zero', () {
      expect(discountRoom(order(subtotal: 100, promo: 120)), 0);
      expect(discountRoom(order(subtotal: 0)), 0);
    });

    test('money is rounded to two places', () {
      expect(discountRoom(order(subtotal: 100.456, promo: 0.1)), 100.36);
    });
  });

  group('checking a discount', () {
    DiscountCheck check(StaffDiscountKind kind, String value, {String reason = 'Regular guest', double room = 1000}) =>
        checkDiscount(kind: kind, value: value, reason: reason, room: room);

    test('a percentage is worked out on the room', () {
      final c = check(StaffDiscountKind.percent, '10');
      expect(c.ok, isTrue);
      expect(c.amount, 100);
      expect(c.valueError, isNull);
      expect(c.reasonError, isNull);
    });

    test('a percentage with decimals is rounded to money', () {
      final c = check(StaffDiscountKind.percent, '12,5', room: 333);
      expect(c.amount, 41.63);
    });

    test('a hundred percent is allowed, a hundred and one is not', () {
      expect(check(StaffDiscountKind.percent, '100').amount, 1000);
      final over = check(StaffDiscountKind.percent, '101');
      expect(over.ok, isFalse);
      expect(over.valueError, 'A percentage cannot be more than 100.');
      expect(over.amount, 0);
    });

    test('an amount is taken as it is', () {
      final c = check(StaffDiscountKind.fixed, '250');
      expect(c.ok, isTrue);
      expect(c.amount, 250);
    });

    test('an amount can be as much as the room but not more', () {
      expect(check(StaffDiscountKind.fixed, '1000').ok, isTrue);
      final over = check(StaffDiscountKind.fixed, '1000.5');
      expect(over.ok, isFalse);
      expect(over.valueError, contains('more than the dishes cost'));
      expect(over.amount, 0);
    });

    test('nothing typed, or nonsense, asks for the discount', () {
      for (final text in ['', '  ', 'abc', '0', '-3']) {
        final c = check(StaffDiscountKind.percent, text);
        expect(c.ok, isFalse, reason: text);
        expect(c.valueError, 'Enter the discount.', reason: text);
      }
    });

    test('a discount that would take nothing off is refused', () {
      final c = check(StaffDiscountKind.percent, '10', room: 0);
      expect(c.ok, isFalse);
      expect(c.valueError, 'The discount would take nothing off this order.');
    });

    test('a reason is needed', () {
      final c = check(StaffDiscountKind.fixed, '50', reason: '   ');
      expect(c.ok, isFalse);
      expect(c.valueError, isNull);
      expect(c.reasonError, 'Give a reason for the discount.');
      expect(c.amount, 50);
    });

    test('both problems are reported together', () {
      final c = check(StaffDiscountKind.percent, '', reason: '');
      expect(c.valueError, isNotNull);
      expect(c.reasonError, isNotNull);
    });

    test('the room is shown in the order currency', () {
      final c = checkDiscount(
        kind: StaffDiscountKind.fixed,
        value: '5000',
        reason: 'x',
        room: 800,
        currency: 'BDT',
      );
      expect(c.valueError, contains('800'));
    });
  });
}
