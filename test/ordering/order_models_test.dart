import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> orderJson({Map<String, dynamic>? order, Map<String, dynamic>? can}) => {
      'order': {
        'id': 'o1',
        'order_no': '0042',
        'order_type': 'delivery',
        'status': 'preparing',
        'language': 'en',
        'currency': 'BDT',
        'subtotal': 500,
        'service_charge': 25,
        'tax_total': 40,
        'tax_mode': 'exclusive',
        'delivery_charge': 60,
        'total': 625,
        'payment_method': 'online',
        'payment_status': 'partially_paid',
        'amount_paid': 200,
        'amount_due': 425,
        'delivery': {'address': 'House 4', 'area': 'Dhanmondi', 'district': 'Dhaka'},
        ...?order,
      },
      'business': {'id': 'b1', 'slug': 'cafe', 'name_en': 'Cafe', 'brand_color': '#112233'},
      'branch': {'id': 'br1', 'slug': 'main'},
      'items': [
        {
          'id': 'i1',
          'quantity': 2,
          'unit_price': 250,
          'line_total': 500,
          'name_en': 'Burger',
          'options': [
            {'name_en': 'Cheese', 'price': 20},
          ],
        },
      ],
      'payments': [
        {'id': 'p1', 'kind': 'payment', 'amount': 200, 'status': 'succeeded'},
        {'id': 'p2', 'kind': 'payment', 'amount': 100, 'status': 'failed'},
        {'id': 'p3', 'kind': 'refund', 'amount': 50, 'status': 'succeeded'},
      ],
      'can': {'cancel': false, 'pay_online': true, 'advance_percent': 30, 'advance_amount': 187.5, ...?can},
    };

void main() {
  group('OrderType', () {
    test('wire values round trip', () {
      for (final type in OrderType.values) {
        expect(orderTypeFromWire(type.wire), type);
      }
      expect(orderTypeFromWire('x'), isNull);
      expect(orderTypeFromWire(null), isNull);
    });
  });

  group('OrderOptions.fromJson', () {
    test('reads types, payment, delivery zones and schedule', () {
      final options = OrderOptions.fromJson({
        'enabled': true,
        'currency': 'BDT',
        'types': {'dine_in': true, 'takeaway': true, 'delivery': false},
        'min_order': 200,
        'payment': {
          'cash_types': ['dine_in', 'takeaway'],
          'online': true,
          'online_required_types': ['delivery'],
          'advance_percent': 30,
        },
        'tax': {'label': 'VAT', 'rate': 5, 'mode': 'inclusive'},
        'service': {'rate': 10},
        'delivery': {
          'default_charge': 80,
          'out_of_zone': 'block',
          'zones': [
            {'id': 'z1', 'name_en': 'Dhanmondi', 'charge': 50, 'eta_min': 35},
          ],
        },
        'schedule': {'allowed': true, 'lead_min': 30, 'max_days': 2},
      });
      expect(options.enabled, isTrue);
      expect(options.enabledTypes, [OrderType.dineIn, OrderType.takeaway]);
      expect(options.allows(OrderType.delivery), isFalse);
      expect(options.payment.cashTypes, ['dine_in', 'takeaway']);
      expect(options.payment.online, isTrue);
      expect(options.payment.advancePercent, 30);
      expect(options.taxLabel, 'VAT');
      expect(options.taxMode, 'inclusive');
      expect(options.serviceRate, 10);
      expect(options.deliveryOutOfZone, 'block');
      expect(options.zones.single.charge, 50);
      expect(options.zones.single.etaMin, 35);
      expect(options.scheduleAllowed, isTrue);
      expect(options.scheduleLeadMin, 30);
      expect(options.customerCanCancel, isTrue);
    });

    test('an empty answer means ordering is off', () {
      final options = OrderOptions.fromJson(const {});
      expect(options.enabled, isFalse);
      expect(options.enabledTypes, isEmpty);
      expect(options.zones, isEmpty);
    });
  });

  group('OrderQuote.fromJson', () {
    test('a priced cart', () {
      final quote = OrderQuote.fromJson({
        'ok': true,
        'order_type': 'delivery',
        'lines': [
          {'index': 0, 'item_id': 'a', 'quantity': 2, 'unit_price': 250, 'line_total': 500},
        ],
        'subtotal': 500,
        'service_charge': 25,
        'tax_total': 40,
        'tax_mode': 'inclusive',
        'delivery_charge': 60,
        'total': 585,
        'eta_min': 40,
        'zone': {'id': 'z1'},
        'payment': {'cash': true, 'online': true, 'online_required': false, 'advance_percent': 20},
      });
      expect(quote.ok, isTrue);
      expect(quote.lines.single.lineTotal, 500);
      expect(quote.hasService, isTrue);
      expect(quote.hasTax, isTrue);
      expect(quote.taxIncluded, isTrue);
      expect(quote.zoneId, 'z1');
      expect(quote.cashAvailable && quote.onlineAvailable, isTrue);
      expect(quote.advancePercent, 20);
    });

    test('blockers and issues', () {
      final quote = OrderQuote.fromJson({
        'ok': false,
        'blockers': ['min_order', 'zone_required'],
        'issues': [
          {'line': 1, 'code': 'sold_out'},
          {'line': 0, 'code': 'option_required', 'group_id': 'g1'},
        ],
      });
      expect(quote.ok, isFalse);
      expect(quote.blockers, ['min_order', 'zone_required']);
      expect(quote.issueForLine(1)!.code, 'sold_out');
      expect(quote.issueForLine(0)!.groupId, 'g1');
      expect(quote.issueForLine(5), isNull);
    });
  });

  group('PlaceResult.fromJson', () {
    test('success', () {
      final result = PlaceResult.fromJson({
        'ok': true,
        'order': {
          'id': 'o1',
          'public_token': 'tok',
          'order_no': '0042',
          'status': 'new',
          'payment_status': 'unpaid',
          'payment_method': 'cash',
          'total': 300,
        },
      });
      expect(result.ok, isTrue);
      expect(result.duplicate, isFalse);
      expect(result.order!.publicToken, 'tok');
      expect(result.order!.total, 300);
    });

    test('a repeated request is flagged as a duplicate', () {
      final result = PlaceResult.fromJson({
        'ok': true,
        'duplicate': true,
        'order': {
          'id': 'o1', 'public_token': 'tok', 'order_no': '1', 'status': 'new',
          'payment_status': 'unpaid', 'payment_method': 'cash', 'total': 10,
        },
      });
      expect(result.duplicate, isTrue);
    });

    test('ok without an order is not ok', () {
      expect(PlaceResult.fromJson({'ok': true}).ok, isFalse);
    });

    test('refusal carries blockers and the quote', () {
      final result = PlaceResult.fromJson({
        'ok': false,
        'blockers': ['name_required'],
        'issues': [
          {'line': 0, 'code': 'sold_out'},
        ],
        'quote': {'ok': false, 'blockers': ['name_required']},
      });
      expect(result.ok, isFalse);
      expect(result.order, isNull);
      expect(result.blockers, ['name_required']);
      expect(result.issues.single.code, 'sold_out');
      expect(result.quote, isNotNull);
    });
  });

  group('OrderView.tryParse', () {
    test('a whole order', () {
      final view = OrderView.tryParse(orderJson())!;
      expect(view.order.orderNo, '0042');
      expect(view.order.type, OrderType.delivery);
      expect(view.order.isActive, isTrue);
      expect(view.order.hasService && view.order.hasTax, isTrue);
      expect(view.order.delivery.oneLine, 'House 4, Dhanmondi, Dhaka');
      expect(view.order.amountDue, 425);
      expect(view.business.brandColor, '#112233');
      expect(view.items.single.options.single.nameEn, 'Cheese');
      expect(view.itemCount, 2);
      expect(view.can.payOnline, isTrue);
      expect(view.can.advanceAmount, 187.5);
      expect(view.can.cancel, isFalse);
    });

    test('collected counts only payments that went through', () {
      final view = OrderView.tryParse(orderJson())!;
      expect(view.collected.map((p) => p.id).toList(), ['p1']);
      expect(view.refunds.map((p) => p.id).toList(), ['p3']);
    });

    test('final statuses are not active', () {
      final view = OrderView.tryParse(orderJson(order: {'status': 'cancelled'}))!;
      expect(view.order.isActive, isFalse);
    });

    test('errors and empty answers give null', () {
      expect(OrderView.tryParse(null), isNull);
      expect(OrderView.tryParse('x'), isNull);
      expect(OrderView.tryParse({'error': 'not_found'}), isNull);
      expect(OrderView.tryParse({'order': {}}), isNull);
    });

    test('delivery info that is empty', () {
      expect(const DeliveryInfo().isEmpty, isTrue);
      expect(const DeliveryInfo(address: 'x').isEmpty, isFalse);
    });
  });
}
