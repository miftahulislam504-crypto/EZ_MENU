import 'package:ez_menu/features/ordering/cart_builders.dart';
import 'package:ez_menu/features/ordering/growth_logic.dart';
import 'package:ez_menu/features/ordering/growth_models.dart';
import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'growth_models_test.dart' show comboJson, slotItem;

PublicOffer offer({
  String kind = 'percent',
  double value = 20,
  double minOrder = 0,
  String audience = 'all',
  List<String> types = const [],
  DateTime? ends,
}) =>
    PublicOffer(
      id: 'o1',
      nameEn: 'Lunch deal',
      nameBn: 'লাঞ্চ ডিল',
      kind: kind,
      value: value,
      minOrder: minOrder,
      audience: audience,
      orderTypes: types,
      endsAt: ends,
    );

void main() {
  group('offers', () {
    test('the badge names the discount', () {
      expect(offerBadge(offer(), bangla: false), '20% off');
      expect(offerBadge(offer(value: 12.5), bangla: false), '12.5% off');
      expect(offerBadge(offer(kind: 'fixed', value: 50), bangla: false), contains('50'));
      expect(offerBadge(offer(kind: 'bogo'), bangla: false), 'Buy and get free');
      expect(offerBadge(offer(kind: 'bundle'), bangla: true), isNotEmpty);
      expect(offerBadge(offer(kind: 'other'), bangla: false), 'Special offer');
      expect(offerBadge(offer(), bangla: true), contains('ছাড়'));
    });

    test('conditions list the minimum, the order types, the audience and the end', () {
      final c = offerConditions(
        offer(minOrder: 500, types: ['delivery'], audience: 'new_customers', ends: DateTime(2026, 12, 20, 12)),
        bangla: false,
      );
      expect(c, hasLength(4));
      expect(c[0], contains('500'));
      expect(c[2], 'First order only');
      expect(c[3], 'Until 20 Dec');
      expect(offerConditions(offer(), bangla: false), isEmpty);
    });

    test('an offer for a customer group asks for a sign in', () {
      final c = offerConditions(offer(audience: 'vip'), bangla: false);
      expect(c.single, contains('Sign in'));
    });

    test('offers that need no account come first', () {
      final sorted = sortOffers([offer(audience: 'vip', value: 50), offer(value: 10), offer(value: 30)]);
      expect(sorted.map((o) => o.value), [30, 10, 50]);
    });
  });

  group('combos', () {
    final combo = PublicCombo.fromJson(comboJson());

    test('saving and serving text', () {
      expect(comboSavingText(combo, bangla: false), contains('80'));
      expect(comboSavingText(PublicCombo.fromJson(comboJson(list: 300)), bangla: false), '');
      expect(comboServesText(combo, bangla: false), 'Serves 1');
    });

    test('slot rules read naturally', () {
      expect(slotRuleText(combo.slots[0], bangla: false), 'Choose 1');
      expect(slotRuleText(combo.slots[1], bangla: false), 'Choose up to 2');
      final range = PublicCombo.fromJson(comboJson(slots: [
        {
          'id': 's1',
          'name_en': 'Pick',
          'min_select': 2,
          'max_select': 3,
          'items': [slotItem('a', 'i1'), slotItem('b', 'i2'), slotItem('c', 'i3')],
        },
      ]));
      expect(slotRuleText(range.slots.single, bangla: false), 'Choose 2 to 3');
    });

    test('problems are told per step', () {
      final none = combo.check(const <ComboPick>[]);
      expect(none.ok, isFalse);
      final text = comboProblemText(combo, none, bangla: false);
      expect(text, contains('Main'));
      expect(comboProblemText(combo, combo.check(combo.defaultPicks), bangla: false), isNull);
    });

    test('the extra price shows only when there is one', () {
      expect(slotItemExtraText(combo.slots[0].items[0], bangla: false), '');
      expect(slotItemExtraText(combo.slots[0].items[1], bangla: false), contains('40'));
    });

    test('picks are counted per slot', () {
      final picks = [const ComboPick(slotId: 's2', itemId: 'i3'), const ComboPick(slotId: 's2', itemId: 'i4')];
      expect(picksInSlot(combo.slots[1], picks), 2);
      expect(picksInSlot(combo.slots[0], picks), 0);
    });

    test('the cart line carries the id, the price and the picked dishes', () {
      final picks = [const ComboPick(slotId: 's1', itemId: 'i2'), const ComboPick(slotId: 's2', itemId: 'i3')];
      final line = cartLineForCombo(combo, picks, quantity: 2, note: 'No ice');
      expect(line.isCombo, isTrue);
      expect(line.comboId, 'c1');
      expect(line.itemId, 'c1');
      expect(line.quantity, 2);
      expect(line.unitPrice, combo.priceWith(picks));
      expect(line.unitPrice, 340);
      expect(cartLineChoices(line, bangla: false), contains('Dish i2'));
      final again = cartLineForCombo(combo, picks.reversed.toList(), quantity: 1, note: 'No ice');
      expect(again.id, line.id);
    });
  });

  group('discount rows', () {
    OrderQuote quote(Map<String, dynamic> extra) => OrderQuote.fromJson({
          'ok': true,
          'currency': 'BDT',
          'subtotal': 1000,
          ...extra,
        });

    test('every applied offer gets a line and they add up to the total', () {
      final q = quote({
        'discount_total': 180,
        'promo_discount': 130,
        'loyalty_discount': 50,
        'promotions': [
          {'id': 'p1', 'name_en': 'Lunch deal', 'amount': 100},
          {'id': 'p2', 'name_en': 'Welcome', 'code': 'HELLO', 'amount': 30},
        ],
      });
      final rows = discountRows(q, bangla: false);
      expect(rows.map((r) => r.label), ['Lunch deal', 'Welcome (HELLO)', 'Points used']);
      expect(rows.fold<double>(0, (s, r) => s + r.amount), 180);
    });

    test('a discount from the restaurant shows as the remainder', () {
      final q = quote({'discount_total': 90, 'promo_discount': 40, 'promotions': <Object>[]});
      final rows = discountRows(q, bangla: false);
      expect(rows.map((r) => r.label), ['Offer', 'Discount']);
      expect(rows.last.amount, 50);
    });

    test('no discount means no rows', () {
      expect(discountRows(quote({}), bangla: false), isEmpty);
    });

    test('a discount staff gave gets a line of its own when a label is passed', () {
      final q = quote({
        'discount_total': 150,
        'promo_discount': 100,
        'manual_discount': 50,
        'promotions': [
          {'id': 'p1', 'name_en': 'Lunch deal', 'amount': 100},
        ],
      });
      final rows = discountRows(q, bangla: false, manualLabel: 'Discount from the restaurant');
      expect(rows.map((r) => r.label), ['Lunch deal', 'Discount from the restaurant']);
      expect(rows.map((r) => r.amount), [100, 50]);
      expect(rows.fold<double>(0, (s, r) => s + r.amount), 150);
    });

    test('without a label the staff discount is the plain remainder, so the sum still holds', () {
      final q = quote({
        'discount_total': 150,
        'promo_discount': 100,
        'manual_discount': 50,
        'promotions': [
          {'id': 'p1', 'name_en': 'Lunch deal', 'amount': 100},
        ],
      });
      final rows = discountRows(q, bangla: false);
      expect(rows.map((r) => r.label), ['Lunch deal', 'Discount']);
      expect(rows.fold<double>(0, (s, r) => s + r.amount), 150);
    });

    test('a label with no staff discount adds no row', () {
      final q = quote({'discount_total': 100, 'promo_discount': 100, 'promotions': <Object>[]});
      final rows = discountRows(q, bangla: false, manualLabel: 'Discount from the restaurant');
      expect(rows.map((r) => r.label), ['Offer']);
    });
  });

  group('discount rows of a placed order', () {
    OrderHeader placed(Map<String, dynamic> extra) => OrderHeader.fromJson({
          'id': 'o1',
          'order_no': '1042',
          'currency': 'BDT',
          'subtotal': 1000,
          ...extra,
        });

    test('an offer, a code, points and a discount of the restaurant each get a line', () {
      final order = placed({
        'discount_total': 360,
        'promo_label': 'Lunch deal',
        'promo_code': 'EID10',
        'promo_discount': 100,
        'loyalty_discount': 60,
        'loyalty_points_redeemed': 120,
        'manual_discount': 200,
        'manual_discount_reason': 'Regular guest',
      });
      final rows = orderDiscountRows(order, bangla: false);
      expect(rows.map((r) => r.label), [
        'Lunch deal (EID10)',
        'Points used (120)',
        'Discount: Regular guest',
      ]);
      expect(rows.fold<double>(0, (s, r) => s + r.amount), 360);
    });

    test('a printed receipt leaves the reason out', () {
      final order = placed({
        'discount_total': 200,
        'manual_discount': 200,
        'manual_discount_reason': 'Complaint: cold food',
      });
      final rows = orderDiscountRows(order, bangla: false, showReason: false);
      expect(rows.single.label, 'Discount from the restaurant');
      expect(rows.single.amount, 200);
    });

    test('with no reason on file the line is plain either way', () {
      final order = placed({'discount_total': 80, 'manual_discount': 80});
      expect(orderDiscountRows(order, bangla: false).single.label, 'Discount from the restaurant');
    });

    test('a code without an offer name is shown as the code', () {
      final order = placed({'discount_total': 50, 'promo_code': 'HELLO', 'promo_discount': 50});
      expect(orderDiscountRows(order, bangla: false).single.label, 'Code HELLO');
    });

    test('an offer that already carries the code in its name is not shown twice', () {
      final order = placed({
        'discount_total': 50,
        'promo_label': 'Welcome (HELLO)',
        'promo_code': 'HELLO',
        'promo_discount': 50,
      });
      expect(orderDiscountRows(order, bangla: false).single.label, 'Welcome (HELLO)');
    });

    test('whatever is not explained is one more line, so the lines always add up', () {
      final order = placed({'discount_total': 90, 'promo_discount': 40});
      final rows = orderDiscountRows(order, bangla: false);
      expect(rows.map((r) => r.label), ['Offer', 'Discount']);
      expect(rows.last.amount, 50);
    });

    test('Bangla wording', () {
      final order = placed({
        'discount_total': 300,
        'loyalty_discount': 100,
        'loyalty_points_redeemed': 200,
        'manual_discount': 200,
      });
      final rows = orderDiscountRows(order, bangla: true);
      expect(rows.map((r) => r.label), ['পয়েন্ট ব্যবহার (২০০)', 'রেস্টুরেন্টের ডিসকাউন্ট']);
    });

    test('no discount means no rows', () {
      expect(orderDiscountRows(placed({}), bangla: false), isEmpty);
    });
  });

  group('feedback wording', () {
    test('error codes and ratings', () {
      for (final code in ['already_reviewed', 'too_early', 'rating_invalid', 'comment_required', 'too_many']) {
        expect(feedbackErrorText(code, bangla: false), isNot(feedbackErrorText(null, bangla: false)));
        expect(feedbackErrorText(code, bangla: true), isNotEmpty);
      }
      expect(ratingWord(5, bangla: false), 'Excellent');
      expect(ratingWord(0, bangla: false), '');
      expect(reviewStatusText('published', bangla: false), contains('menu page'));
      expect(reviewStatusText(null, bangla: false), contains('Waiting'));
    });

    test('comments are trimmed and cut', () {
      expect(cleanComment('  '), isNull);
      expect(cleanComment(null), isNull);
      expect(cleanComment(' great '), 'great');
      expect(cleanComment('a' * 20, max: 5), 'aaaaa');
    });
  });
}
