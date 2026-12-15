import 'package:ez_menu/features/orders/staff_order_logic.dart';
import 'package:ez_menu/features/ordering/cart_logic.dart';
import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

CartLine line(String item, {int quantity = 1, List<String> options = const [], String? note}) => CartLine(
      id: cartLineKey(item, options, note),
      itemId: item,
      quantity: quantity,
      optionIds: options,
      note: note,
      nameEn: 'Dish $item',
    );

extension _Priced on CartLine {
  CartLine copyWithPrice(double price) => CartLine(
        id: id,
        itemId: itemId,
        quantity: quantity,
        optionIds: optionIds,
        note: note,
        nameEn: nameEn,
        unitPrice: price,
      );
}

void main() {
  group('draft problems', () {
    test('an empty cart and a missing table are reported', () {
      const draft = StaffOrderDraft();
      final problems = staffDraftProblems(draft, lineCount: 0);
      expect(problems, contains('Add at least one dish.'));
      expect(problems, contains('Choose a table.'));
    });

    test('a dine-in order with a table and dishes is complete', () {
      const draft = StaffOrderDraft(tableId: 't1', guests: 4);
      expect(staffDraftProblems(draft, lineCount: 2), isEmpty);
    });

    test('takeaway needs no table and no name', () {
      const draft = StaffOrderDraft(type: OrderType.takeaway);
      expect(staffDraftProblems(draft, lineCount: 1), isEmpty);
    });

    test('delivery needs a name, number, address and area', () {
      const draft = StaffOrderDraft(type: OrderType.delivery);
      final problems = staffDraftProblems(draft, lineCount: 1, zonesExist: true);
      expect(problems, containsAll([
        'Enter the customer name.',
        'Enter the customer mobile number.',
        'Enter the delivery address.',
        'Choose a delivery area.',
      ]));
      final ready = draft.copyWith(name: 'Rina', phone: '01712-345678', address: 'House 4, Road 2', zoneId: 'z1');
      expect(staffDraftProblems(ready, lineCount: 1, zonesExist: true), isEmpty);
    });

    test('a delivery area is only needed when the branch has areas', () {
      final draft = const StaffOrderDraft(type: OrderType.delivery)
          .copyWith(name: 'Rina', phone: '01712345678', address: 'Road 2');
      expect(staffDraftProblems(draft, lineCount: 1), isEmpty);
    });

    test('a number that is not a mobile number is refused, an empty one is fine', () {
      expect(staffDraftProblems(const StaffOrderDraft(tableId: 't', phone: '123'), lineCount: 1),
          contains('The mobile number should look like 01XXXXXXXXX.'));
      expect(staffDraftProblems(const StaffOrderDraft(tableId: 't', phone: ''), lineCount: 1), isEmpty);
    });

    test('guests must be from 1 to 200', () {
      expect(staffDraftProblems(const StaffOrderDraft(tableId: 't', guests: 0), lineCount: 1),
          contains('Guests must be from 1 to 200.'));
      expect(staffDraftProblems(const StaffOrderDraft(tableId: 't', guests: 201), lineCount: 1),
          contains('Guests must be from 1 to 200.'));
    });
  });

  group('promo code and discount in the draft', () {
    test('a draft starts with no code and no discount', () {
      const draft = StaffOrderDraft();
      expect(draft.cleanPromoCode, isNull);
      expect(draft.hasDiscount, isFalse);
      expect(draft.discountKind, StaffDiscountKind.none);
    });

    test('a code is trimmed and a blank one is nothing', () {
      expect(const StaffOrderDraft(promoCode: '  EID10 ').cleanPromoCode, 'EID10');
      expect(const StaffOrderDraft(promoCode: '   ').cleanPromoCode, isNull);
    });

    test('a discount counts only with a kind and a value above zero', () {
      expect(const StaffOrderDraft(discountKind: StaffDiscountKind.percent).hasDiscount, isFalse);
      expect(const StaffOrderDraft(discountValue: 10).hasDiscount, isFalse);
      expect(
        const StaffOrderDraft(discountKind: StaffDiscountKind.fixed, discountValue: 50).hasDiscount,
        isTrue,
      );
    });

    test('switching the discount off forgets its value and reason', () {
      final draft = const StaffOrderDraft(tableId: 't')
          .copyWith(discountKind: StaffDiscountKind.percent, discountValue: 15, discountReason: 'Regular guest');
      expect(draft.discountValue, 15);
      expect(draft.discountReason, 'Regular guest');
      final off = draft.copyWith(discountKind: StaffDiscountKind.none);
      expect(off.discountValue, 0);
      expect(off.discountReason, '');
      expect(off.hasDiscount, isFalse);
      expect(off.tableId, 't');
    });

    test('other changes keep the code and the discount', () {
      final draft = const StaffOrderDraft(promoCode: 'EID10')
          .copyWith(discountKind: StaffDiscountKind.fixed, discountValue: 40, discountReason: 'Complaint');
      final next = draft.copyWith(name: 'Rina', guests: 2);
      expect(next.promoCode, 'EID10');
      expect(next.discountKind, StaffDiscountKind.fixed);
      expect(next.discountValue, 40);
      expect(next.discountReason, 'Complaint');
    });

    test('the words the database expects', () {
      expect(StaffDiscountKind.none.wire, isNull);
      expect(StaffDiscountKind.percent.wire, 'percent');
      expect(StaffDiscountKind.fixed.wire, 'fixed');
    });

    test('the number typed is read, a comma counts as a point, nonsense is nothing', () {
      expect(parseDiscountValue('15'), 15);
      expect(parseDiscountValue(' 12.5 '), 12.5);
      expect(parseDiscountValue('12,5'), 12.5);
      expect(parseDiscountValue(''), 0);
      expect(parseDiscountValue('abc'), 0);
      expect(parseDiscountValue('-5'), 0);
      expect(parseDiscountValue('0'), 0);
      expect(parseDiscountValue('NaN'), 0);
      expect(parseDiscountValue('Infinity'), 0);
    });

    test('the reason joins the quick reason and the words typed', () {
      expect(composeDiscountReason('Regular guest', ''), 'Regular guest');
      expect(composeDiscountReason('Complaint', ' cold food '), 'Complaint: cold food');
      expect(composeDiscountReason('Other', 'Friend of the owner'), 'Friend of the owner');
      expect(composeDiscountReason('Other', ''), '');
      expect(composeDiscountReason(null, 'Typed only'), 'Typed only');
      expect(composeDiscountReason(null, '   '), '');
    });

    test('a long reason is cut to 200 characters', () {
      expect(composeDiscountReason(null, 'x' * 300).length, 200);
    });

    test('the quick reasons end with Other', () {
      expect(staffDiscountReasons.last, 'Other');
      expect(staffDiscountReasons.toSet().length, staffDiscountReasons.length);
    });

    test('a discount that is switched on must be complete', () {
      const base = StaffOrderDraft(tableId: 't1');
      expect(
        staffDraftProblems(base.copyWith(discountKind: StaffDiscountKind.percent), lineCount: 1),
        contains('Enter the discount, or switch it off.'),
      );
      expect(
        staffDraftProblems(
          base.copyWith(discountKind: StaffDiscountKind.percent, discountValue: 120, discountReason: 'x'),
          lineCount: 1,
        ),
        contains('A percentage discount cannot be more than 100.'),
      );
      expect(
        staffDraftProblems(base.copyWith(discountKind: StaffDiscountKind.fixed, discountValue: 50), lineCount: 1),
        contains('Give a reason for the discount.'),
      );
      expect(
        staffDraftProblems(
          base.copyWith(discountKind: StaffDiscountKind.fixed, discountValue: 50, discountReason: 'Staff meal'),
          lineCount: 1,
        ),
        isEmpty,
      );
    });

    test('a fixed amount may be above 100, a percentage may be exactly 100', () {
      const base = StaffOrderDraft(tableId: 't1');
      expect(
        staffDraftProblems(
          base.copyWith(discountKind: StaffDiscountKind.fixed, discountValue: 500, discountReason: 'Owner approved'),
          lineCount: 1,
        ),
        isEmpty,
      );
      expect(
        staffDraftProblems(
          base.copyWith(discountKind: StaffDiscountKind.percent, discountValue: 100, discountReason: 'Staff meal'),
          lineCount: 1,
        ),
        isEmpty,
      );
    });

    test('a promo code alone never blocks the order', () {
      expect(staffDraftProblems(const StaffOrderDraft(tableId: 't1', promoCode: 'EID10'), lineCount: 1), isEmpty);
    });
  });

  group('quote parameters', () {
    test('dishes, kind of order and area, with no code or discount by default', () {
      final params = staffQuoteParams(
        branchId: 'b1',
        draft: const StaffOrderDraft(type: OrderType.delivery, zoneId: 'z1'),
        lines: [line('i1', quantity: 2)],
      );
      expect(params['p_branch_id'], 'b1');
      expect(params['p_order_type'], 'delivery');
      expect(params['p_zone_id'], 'z1');
      expect(params['p_promo_code'], isNull);
      expect(params['p_manual_type'], isNull);
      expect(params['p_manual_value'], isNull);
      expect(params['p_customer_phone'], isNull);
      expect((params['p_lines'] as List).single['quantity'], 2);
    });

    test('the code, the discount and a valid phone are sent', () {
      final params = staffQuoteParams(
        branchId: 'b1',
        draft: const StaffOrderDraft(
          type: OrderType.takeaway,
          phone: '01712345678',
          promoCode: ' EID10 ',
          discountKind: StaffDiscountKind.percent,
          discountValue: 10,
          discountReason: 'Regular guest',
        ),
        lines: [line('i1')],
      );
      expect(params['p_promo_code'], 'EID10');
      expect(params['p_manual_type'], 'percent');
      expect(params['p_manual_value'], 10);
      expect(params['p_customer_phone'], '01712345678');
      expect(params.containsKey('p_manual_reason'), isFalse);
    });

    test('a half-typed phone number is not sent', () {
      final params = staffQuoteParams(
        branchId: 'b1',
        draft: const StaffOrderDraft(type: OrderType.takeaway, phone: '0171'),
        lines: [line('i1')],
      );
      expect(params['p_customer_phone'], isNull);
    });

    test('an unfinished discount is not sent', () {
      final params = staffQuoteParams(
        branchId: 'b1',
        draft: const StaffOrderDraft(type: OrderType.takeaway, discountKind: StaffDiscountKind.fixed),
        lines: [line('i1')],
      );
      expect(params['p_manual_type'], isNull);
      expect(params['p_manual_value'], isNull);
    });

    test('a dine-in order sends no booked time', () {
      final params = staffQuoteParams(
        branchId: 'b1',
        draft: StaffOrderDraft(type: OrderType.dineIn, scheduledFor: DateTime.utc(2026, 12, 5, 10)),
        lines: [line('i1')],
      );
      expect(params['p_scheduled_for'], isNull);
    });
  });

  group('line prices on the screen', () {
    final lines = [
      line('a', quantity: 2).copyWithPrice(100),
      line('b').copyWithPrice(250),
    ];

    test('without a quote the estimate is used', () {
      expect(staffLineTotal(null, lines, 0), 200);
      expect(staffLineTotal(null, lines, 1), 250);
    });

    test('with a matching quote the server price is used', () {
      const quote = OrderQuote(ok: true, lines: [
        QuoteLine(index: 0, itemId: 'a', quantity: 2, lineTotal: 180),
        QuoteLine(index: 1, itemId: 'b', lineTotal: 250),
      ]);
      expect(staffLineTotal(quote, lines, 0), 180);
      expect(staffLineTotal(quote, lines, 1), 250);
    });

    test('a combo is several quote rows with one index and they are added up', () {
      const quote = OrderQuote(ok: true, lines: [
        QuoteLine(index: 0, itemId: 'burger', lineTotal: 300),
        QuoteLine(index: 0, itemId: 'drink', lineTotal: 90),
        QuoteLine(index: 0, itemId: 'fries', lineTotal: 60),
        QuoteLine(index: 1, itemId: 'b', lineTotal: 250),
      ]);
      expect(staffLineTotal(quote, lines, 0), 450);
      expect(staffLineTotal(quote, lines, 1), 250);
    });

    test('an old quote that does not match the dishes falls back to the estimate', () {
      const quote = OrderQuote(ok: true, lines: [
        QuoteLine(index: 0, itemId: 'a', quantity: 2, lineTotal: 180),
      ]);
      expect(staffLineTotal(quote, lines, 0), 200);
      expect(staffLineTotal(quote, lines, 1), 250);
    });

    test('an index that is not on the screen costs nothing', () {
      expect(staffLineTotal(null, lines, 5), 0);
      expect(staffLineTotal(null, lines, -1), 0);
    });
  });

  group('draft copy', () {
    test('switching to dine-in drops a scheduled time', () {
      final later = DateTime(2026, 12, 1, 19, 30);
      final delivery = const StaffOrderDraft(type: OrderType.delivery).copyWith(scheduledFor: later);
      expect(delivery.scheduledFor, equals(later));
      expect(delivery.copyWith(type: OrderType.dineIn).scheduledFor, isNull);
    });

    test('a value can be cleared by passing null', () {
      final draft = const StaffOrderDraft(tableId: 't1', assignedTo: 'u1', zoneId: 'z1');
      expect(draft.copyWith(tableId: null).tableId, isNull);
      expect(draft.copyWith(assignedTo: null).assignedTo, isNull);
      expect(draft.copyWith(zoneId: null).zoneId, isNull);
      expect(draft.copyWith(name: 'A').tableId, equals('t1'));
    });
  });

  group('create parameters', () {
    test('dine-in sends the table and guests but no address', () {
      final params = staffCreateParams(
        branchId: 'b1',
        draft: const StaffOrderDraft(tableId: 't1', guests: 3, name: ' Karim ', note: '  ', address: 'ignored'),
        lines: [line('i1', quantity: 2, options: ['o2', 'o1'], note: 'no onion')],
        clientRequestId: 'req-1',
      );
      expect(params['p_order_type'], equals('dine_in'));
      expect(params['p_table_id'], equals('t1'));
      expect(params['p_guests'], equals(3));
      expect(params['p_customer_name'], equals('Karim'));
      expect(params['p_note'], isNull);
      expect(params['p_address'], isNull);
      expect(params['p_client_request_id'], equals('req-1'));
      final lines = params['p_lines'] as List;
      expect(lines.single['item_id'], equals('i1'));
      expect(lines.single['quantity'], equals(2));
      expect(lines.single['note'], equals('no onion'));
    });

    test('delivery sends the address and area but no table', () {
      final when = DateTime.utc(2026, 12, 1, 13, 0);
      final params = staffCreateParams(
        branchId: 'b1',
        draft: StaffOrderDraft(
          type: OrderType.delivery,
          tableId: 't1',
          guests: 4,
          name: 'Rina',
          phone: '01712345678',
          zoneId: 'z1',
          area: 'Mirpur',
          address: 'House 4',
          instructions: 'Ring twice',
          scheduledFor: when,
          priority: true,
          assignedTo: 'u9',
        ),
        lines: [line('i1')],
        clientRequestId: 'req-2',
      );
      expect(params['p_order_type'], equals('delivery'));
      expect(params['p_table_id'], isNull);
      expect(params['p_guests'], isNull);
      expect(params['p_zone_id'], equals('z1'));
      expect(params['p_area'], equals('Mirpur'));
      expect(params['p_address'], equals('House 4'));
      expect(params['p_delivery_instructions'], equals('Ring twice'));
      expect(params['p_scheduled_for'], equals('2026-12-01T13:00:00.000Z'));
      expect(params['p_priority'], isTrue);
      expect(params['p_assigned_to'], equals('u9'));
    });
  });

  group('create parameters with offers', () {
    test('no code and no discount send nothing', () {
      final params = staffCreateParams(
        branchId: 'b1',
        draft: const StaffOrderDraft(tableId: 't1'),
        lines: [line('i1')],
        clientRequestId: 'req-3',
      );
      expect(params['p_promo_code'], isNull);
      expect(params['p_manual_type'], isNull);
      expect(params['p_manual_value'], isNull);
      expect(params['p_manual_reason'], isNull);
    });

    test('the code, the discount and its reason are sent', () {
      final params = staffCreateParams(
        branchId: 'b1',
        draft: const StaffOrderDraft(
          tableId: 't1',
          promoCode: ' EID10 ',
          discountKind: StaffDiscountKind.fixed,
          discountValue: 75,
          discountReason: '  Complaint: cold food ',
        ),
        lines: [line('i1')],
        clientRequestId: 'req-4',
      );
      expect(params['p_promo_code'], 'EID10');
      expect(params['p_manual_type'], 'fixed');
      expect(params['p_manual_value'], 75);
      expect(params['p_manual_reason'], 'Complaint: cold food');
    });

    test('a discount with no value sends nothing', () {
      final params = staffCreateParams(
        branchId: 'b1',
        draft: const StaffOrderDraft(tableId: 't1', discountKind: StaffDiscountKind.percent, discountReason: 'x'),
        lines: [line('i1')],
        clientRequestId: 'req-5',
      );
      expect(params['p_manual_type'], isNull);
      expect(params['p_manual_reason'], isNull);
    });
  });

  group('server answers', () {
    test('a created order is read', () {
      final result = StaffCreateResult.parse({
        'ok': true,
        'duplicate': false,
        'order': {'id': 'o1', 'order_no': '1042', 'total': 540.5, 'currency': 'BDT', 'session_id': 's1'},
      });
      expect(result.ok, isTrue);
      expect(result.orderId, equals('o1'));
      expect(result.orderNo, equals('1042'));
      expect(result.sessionId, equals('s1'));
      expect(result.total, equals(540.5));
      expect(result.duplicate, isFalse);
    });

    test('a repeated request is marked as a duplicate', () {
      final result = StaffCreateResult.parse({
        'ok': true,
        'duplicate': true,
        'order': {'id': 'o1', 'order_no': '1042'},
      });
      expect(result.ok, isTrue);
      expect(result.duplicate, isTrue);
    });

    test('a refusal lists readable problems', () {
      final result = StaffCreateResult.parse({
        'ok': false,
        'blockers': ['table_required', 'phone_invalid'],
        'issues': [
          {'line': 0, 'code': 'sold_out'},
        ],
      });
      expect(result.ok, isFalse);
      expect(result.problems, equals([
        'Choose a table for this order.',
        'The mobile number should look like 01XXXXXXXXX.',
        'Sold out.',
      ]));
    });

    test('an unreadable answer is a refusal', () {
      final result = StaffCreateResult.parse('nonsense');
      expect(result.ok, isFalse);
      expect(result.problems, isNotEmpty);
    });

    test('discount and promo code refusals are explained', () {
      expect(staffBlockerText('discount_reason_required'), 'Give a reason for the discount.');
      expect(staffBlockerText('promo_invalid'), contains('promo code'));
      final result = StaffCreateResult.parse({
        'ok': false,
        'blockers': ['discount_reason_required'],
      });
      expect(result.problems, ['Give a reason for the discount.']);
    });

    test('codes with no staff wording use the shared wording', () {
      expect(staffBlockerText('too_many_lines'), contains('Too many different items'));
      expect(staffBlockerText('something_new'), isNotEmpty);
    });
  });

  group('reorder', () {
    test('lines of an earlier order become cart lines, merged when identical', () {
      final plan = ReorderPlan.tryParse({
        'order_type': 'takeaway',
        'lines': [
          {'item_id': 'i1', 'quantity': 2, 'note': null, 'name_en': 'Burger', 'option_ids': ['o1']},
          {'item_id': 'i1', 'quantity': 1, 'name_en': 'Burger', 'option_ids': ['o1']},
          {'item_id': 'i2', 'quantity': 1, 'note': 'hot', 'name_bn': 'চা', 'option_ids': []},
          {'quantity': 1},
        ],
      });
      expect(plan, isNotNull);
      expect(plan!.type, equals(OrderType.takeaway));
      expect(plan.lines.length, equals(2));
      expect(plan.lines.first.quantity, equals(3));
      expect(plan.lines.first.optionIds, equals(['o1']));
      expect(plan.lines.last.note, equals('hot'));
      expect(staffLineName(plan.lines.first), equals('Burger'));
      expect(staffLineName(plan.lines.last), equals('চা'));
    });

    test('an error answer gives no plan', () {
      expect(ReorderPlan.tryParse({'error': 'not_found'}), isNull);
      expect(ReorderPlan.tryParse(null), isNull);
    });
  });
}
