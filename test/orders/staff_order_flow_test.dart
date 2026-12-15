import 'package:ez_menu/features/orders/staff_order_flow.dart';
import 'package:ez_menu/features/orders/staff_order_logic.dart';
import 'package:ez_menu/features/ordering/cart_logic.dart';
import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

CartLine line(String item, {int quantity = 1, List<String> options = const [], String? name}) => CartLine(
      id: cartLineKey(item, options, null),
      itemId: item,
      quantity: quantity,
      optionIds: options,
      nameEn: name ?? 'Dish $item',
    );

void main() {
  group('StaffOrderArgs', () {
    test('an addition is an order that exists', () {
      expect(const StaffOrderArgs(addTo: 'o1').isAddition, isTrue);
      expect(const StaffOrderArgs(copyOf: 'o1').isAddition, isFalse);
      expect(const StaffOrderArgs().isAddition, isFalse);
    });

    test('equal arguments are equal, so the screen state is kept', () {
      expect(const StaffOrderArgs(type: 'delivery', tableId: 't'), const StaffOrderArgs(type: 'delivery', tableId: 't'));
      expect(const StaffOrderArgs(sessionId: 's').hashCode, const StaffOrderArgs(sessionId: 's').hashCode);
      expect(const StaffOrderArgs(sessionId: 's') == const StaffOrderArgs(sessionId: 'x'), isFalse);
    });
  });

  group('which kinds of order are offered', () {
    test('everything until the settings are known', () {
      expect(staffTypeChoices(null), OrderType.values);
    });

    test('what the branch has switched on', () {
      expect(staffTypeChoices(const OrderOptions(dineIn: true, delivery: true)), [OrderType.dineIn, OrderType.delivery]);
    });

    test('a branch with nothing switched on still offers every kind and lets the server decide', () {
      expect(staffTypeChoices(const OrderOptions()), OrderType.values);
    });
  });

  group('the draft a screen starts with', () {
    test('a table or a sitting means dine-in', () {
      final fromTable = staffStartDraft(const StaffOrderArgs(tableId: 't1'));
      expect(fromTable.type, OrderType.dineIn);
      expect(fromTable.tableId, 't1');
      expect(staffStartDraft(const StaffOrderArgs(sessionId: 's1')).type, OrderType.dineIn);
    });

    test('a type in the link is used, and a table is dropped from other types', () {
      final draft = staffStartDraft(const StaffOrderArgs(type: 'delivery', tableId: 't1'));
      expect(draft.type, OrderType.delivery);
      expect(draft.tableId, isNull);
    });

    test('a type the branch has switched off falls back to dine-in or the first on', () {
      const options = OrderOptions(dineIn: true, takeaway: true);
      expect(staffStartDraft(const StaffOrderArgs(type: 'delivery'), options: options).type, OrderType.dineIn);
      const takeawayOnly = OrderOptions(takeaway: true);
      expect(staffStartDraft(const StaffOrderArgs(), options: takeawayOnly).type, OrderType.takeaway);
    });

    test('no link and no settings starts as dine-in', () {
      expect(staffStartDraft(const StaffOrderArgs()).type, OrderType.dineIn);
    });
  });

  group('when the price is asked for again', () {
    final lines = [line('a', quantity: 2), line('b')];

    test('the key changes with the dishes and their number', () {
      const draft = StaffOrderDraft(type: OrderType.takeaway);
      final base = staffQuoteKey(draft, lines);
      expect(staffQuoteKey(draft, [line('a', quantity: 3), line('b')]) == base, isFalse);
      expect(staffQuoteKey(draft, [line('a', quantity: 2)]) == base, isFalse);
      expect(staffQuoteKey(draft, lines), base);
    });

    test('notes and the customer name do not change it', () {
      const one = StaffOrderDraft(type: OrderType.takeaway, name: 'A', note: 'x');
      const two = StaffOrderDraft(type: OrderType.takeaway, name: 'B', note: 'y');
      expect(staffQuoteKey(one, lines), staffQuoteKey(two, lines));
    });

    test('the promo code changes it, spaces around it do not', () {
      const none = StaffOrderDraft(type: OrderType.takeaway);
      const code = StaffOrderDraft(type: OrderType.takeaway, promoCode: 'EID10');
      const spaced = StaffOrderDraft(type: OrderType.takeaway, promoCode: ' EID10 ');
      const other = StaffOrderDraft(type: OrderType.takeaway, promoCode: 'WELCOME');
      expect(staffQuoteKey(none, lines) == staffQuoteKey(code, lines), isFalse);
      expect(staffQuoteKey(code, lines) == staffQuoteKey(other, lines), isFalse);
      expect(staffQuoteKey(code, lines), staffQuoteKey(spaced, lines));
    });

    test('a discount changes it, but its reason does not', () {
      const none = StaffOrderDraft(type: OrderType.takeaway);
      final ten = none.copyWith(discountKind: StaffDiscountKind.percent, discountValue: 10, discountReason: 'a');
      final tenAgain = none.copyWith(discountKind: StaffDiscountKind.percent, discountValue: 10, discountReason: 'b');
      final twenty = none.copyWith(discountKind: StaffDiscountKind.percent, discountValue: 20, discountReason: 'a');
      final fixedTen = none.copyWith(discountKind: StaffDiscountKind.fixed, discountValue: 10, discountReason: 'a');
      expect(staffQuoteKey(none, lines) == staffQuoteKey(ten, lines), isFalse);
      expect(staffQuoteKey(ten, lines) == staffQuoteKey(twenty, lines), isFalse);
      expect(staffQuoteKey(ten, lines) == staffQuoteKey(fixedTen, lines), isFalse);
      expect(staffQuoteKey(ten, lines), staffQuoteKey(tenAgain, lines));
    });

    test('a discount kind with no value is the same as no discount', () {
      const none = StaffOrderDraft(type: OrderType.takeaway);
      final empty = none.copyWith(discountKind: StaffDiscountKind.percent);
      expect(staffQuoteKey(empty, lines), staffQuoteKey(none, lines));
    });

    test('a complete mobile number changes it, half a number does not', () {
      const none = StaffOrderDraft(type: OrderType.takeaway);
      const half = StaffOrderDraft(type: OrderType.takeaway, phone: '0171');
      const full = StaffOrderDraft(type: OrderType.takeaway, phone: '01712345678');
      expect(staffQuoteKey(half, lines), staffQuoteKey(none, lines));
      expect(staffQuoteKey(full, lines) == staffQuoteKey(none, lines), isFalse);
    });

    test('a combo line is a line like any other', () {
      const draft = StaffOrderDraft(type: OrderType.takeaway);
      final combo = CartLine(id: 'combo1|p', itemId: 'c1', quantity: 1, comboId: 'c1');
      expect(staffQuoteKey(draft, [combo]) == staffQuoteKey(draft, lines), isFalse);
      expect(staffCountOf([combo], 'c1'), 1);
      expect(staffLastLineOf([combo], 'c1')!.isCombo, isTrue);
    });

    test('the delivery area and the booked time do', () {
      const near = StaffOrderDraft(type: OrderType.delivery, zoneId: 'z1');
      const far = StaffOrderDraft(type: OrderType.delivery, zoneId: 'z2');
      expect(staffQuoteKey(near, lines) == staffQuoteKey(far, lines), isFalse);
      final later = StaffOrderDraft(type: OrderType.takeaway, scheduledFor: DateTime.utc(2026, 12, 5, 10));
      expect(staffQuoteKey(later, lines) == staffQuoteKey(const StaffOrderDraft(type: OrderType.takeaway), lines), isFalse);
    });

    test('a dine-in order ignores a leftover booked time', () {
      final withTime = StaffOrderDraft(type: OrderType.dineIn, scheduledFor: DateTime.utc(2026, 12, 5, 10));
      expect(staffQuoteKey(withTime, lines), staffQuoteKey(const StaffOrderDraft(type: OrderType.dineIn), lines));
    });
  });

  group('counting dishes', () {
    final lines = [
      line('a', quantity: 2),
      line('a', quantity: 1, options: ['x']),
      line('b', quantity: 4),
    ];

    test('all lines of one dish are added together', () {
      expect(staffCountOf(lines, 'a'), 3);
      expect(staffCountOf(lines, 'b'), 4);
      expect(staffCountOf(lines, 'c'), 0);
    });

    test('the last line of a dish is the one that gets lowered', () {
      expect(staffLastLineOf(lines, 'a')!.optionIds, ['x']);
      expect(staffLastLineOf(lines, 'b')!.quantity, 4);
      expect(staffLastLineOf(lines, 'c'), isNull);
    });

    test('dish counts read well', () {
      expect(dishCountText(1), '1 dish');
      expect(dishCountText(0), '0 dishes');
      expect(dishCountText(5), '5 dishes');
    });
  });

  group('the builder state', () {
    test('counts the dishes and knows when it is empty', () {
      expect(const StaffBuilderState().isEmpty, isTrue);
      final state = StaffBuilderState(lines: [line('a', quantity: 2), line('b')]);
      expect(state.isEmpty, isFalse);
      expect(state.count, 3);
    });

    test('copyWith keeps what it is not given and can clear the price', () {
      final state = StaffBuilderState(
        lines: [line('a')],
        quote: const OrderQuote(ok: true, total: 100),
        quoteError: 'x',
        clientRequestId: 'req',
      );
      final same = state.copyWith(sending: true);
      expect(same.quote!.total, 100);
      expect(same.quoteError, 'x');
      expect(same.clientRequestId, 'req');
      expect(same.sending, isTrue);
      final cleared = state.copyWith(quote: null, quoteError: null);
      expect(cleared.quote, isNull);
      expect(cleared.quoteError, isNull);
    });
  });

  group('why an order cannot be sent', () {
    test('an addition only needs a dish', () {
      expect(staffSendProblems(const StaffBuilderState(), isAddition: true), ['Add at least one dish.']);
      expect(staffSendProblems(StaffBuilderState(lines: [line('a')]), isAddition: true), isEmpty);
    });

    test('a new order lists the missing details first', () {
      final problems = staffSendProblems(const StaffBuilderState());
      expect(problems, isNotEmpty);
    });

    test('a complete takeaway order is clear to go', () {
      final state = StaffBuilderState(
        draft: const StaffOrderDraft(type: OrderType.takeaway),
        lines: [line('a')],
        quote: const OrderQuote(ok: true, total: 250),
      );
      expect(staffSendProblems(state), isEmpty);
    });

    test('the price of the server can stop a complete order', () {
      final state = StaffBuilderState(
        draft: const StaffOrderDraft(type: OrderType.takeaway),
        lines: [line('a', name: 'Burger'), line('b', name: 'Fries')],
        quote: const OrderQuote(
          blockers: ['table_required', 'table_required'],
          issues: [QuoteIssue(line: 1, code: 'sold_out')],
        ),
      );
      final problems = staffSendProblems(state);
      expect(problems, contains('Fries: Sold out. Remove it to continue.'));
      expect(problems.where((p) => p == staffBlockerText('table_required')).length, 1);
    });
  });

  group('dish problems in words', () {
    final lines = [line('a', name: 'Burger')];

    test('a dish that must go is told to be removed', () {
      expect(
        issueLineText(const QuoteIssue(line: 0, code: 'item_removed'), lines),
        'Burger: No longer on the menu. Remove it to continue.',
      );
    });

    test('a dish that can be fixed is not told to be removed', () {
      expect(
        issueLineText(const QuoteIssue(line: 0, code: 'option_required'), lines),
        'Burger: A required choice is missing. Edit this item.',
      );
    });

    test('a line the screen does not know is called a dish', () {
      expect(issueLineText(const QuoteIssue(line: 7, code: 'sold_out'), lines), 'A dish: Sold out. Remove it to continue.');
      expect(issueLineText(const QuoteIssue(line: -1, code: 'sold_out'), lines), 'A dish: Sold out. Remove it to continue.');
    });
  });
}
