import 'package:ez_menu/features/orders/order_stats.dart';
import 'package:ez_menu/features/orders/payment_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OrderStats.tryParse', () {
    final json = {
      'live': {
        'new': 2,
        'confirmed': 1,
        'preparing': 3,
        'ready': 1,
        'out_for_delivery': 1,
        'served': 2,
      },
      'unpaid': 4,
      'waiting_too_long': 1,
      'today': {
        'orders': 18,
        'sales': '14250.50',
        'cancelled': 2,
        'average_order': 791.7,
        'by_type': {'dine_in': 9, 'takeaway': 5, 'delivery': 4},
        'collected': {'cash': 8000, 'card': 0, 'mfs': 4250.5, 'online': 2000, 'other': 0, 'total': 14250.5},
      },
      'best_sellers': [
        {'item_id': 'i1', 'name_en': 'Beef burger', 'name_bn': 'বিফ বার্গার', 'quantity': 12, 'revenue': 4200},
        {'item_id': 'i2', 'name_bn': 'কোলা', 'quantity': 9, 'revenue': 450},
      ],
      'recent': [
        {
          'id': 'o1',
          'order_no': 1042,
          'order_type': 'dine_in',
          'status': 'served',
          'total': 760,
          'table_name': 'T4',
          'payment_status': 'unpaid',
        },
      ],
    };

    test('reads every part', () {
      final s = OrderStats.tryParse(json)!;
      expect(s.live.fresh, 2);
      expect(s.live.outForDelivery, 1);
      expect(s.live.total, 10);
      expect(s.live.inKitchen, 4);
      expect(s.unpaid, 4);
      expect(s.waitingTooLong, 1);
      expect(s.orders, 18);
      expect(s.sales, 14250.5);
      expect(s.cancelled, 2);
      expect(s.averageOrder, closeTo(791.7, 0.001));
      expect(s.byType.total, 18);
      expect(s.byType.delivery, 4);
      expect(s.collected.total, 14250.5);
      expect(s.bestSellers.length, 2);
      expect(s.bestSellers.first.name, 'Beef burger');
      expect(s.bestSellers.last.name, 'কোলা');
      expect(s.recent.single.orderNo, '1042');
      expect(s.recent.single.tableName, 'T4');
      expect(s.isQuiet, isFalse);
    });

    test('money methods with something in them', () {
      final s = OrderStats.tryParse(json)!;
      expect(s.collected.nonZero.map((e) => e.key).toList(), ['cash', 'mfs', 'online']);
      expect(s.collected.nonZero.first.value, 8000);
    });

    test('a refund can make a method negative and still show', () {
      const c = CollectedToday(card: -300);
      expect(c.nonZero.single.key, 'card');
    });

    test('an error answer is not stats', () {
      expect(OrderStats.tryParse({'error': 'not_found'}), isNull);
      expect(OrderStats.tryParse(null), isNull);
      expect(OrderStats.tryParse('x'), isNull);
    });

    test('a quiet day', () {
      final s = OrderStats.tryParse({'live': {}, 'today': {}})!;
      expect(s.isQuiet, isTrue);
      expect(s.bestSellers, isEmpty);
      expect(s.recent, isEmpty);
      expect(OrderStats.empty.isQuiet, isTrue);
    });

    test('open orders keep the day from being quiet', () {
      final s = OrderStats.tryParse({
        'live': {'new': 1},
        'today': {},
      })!;
      expect(s.isQuiet, isFalse);
    });
  });

  group('strict amounts', () {
    test('NaN and Infinity are never an amount', () {
      expect(const PaymentDraft(amount: 'NaN').check(due: 100).ok, isFalse);
      expect(const PaymentDraft(amount: 'Infinity').check(due: 100).ok, isFalse);
      expect(const PaymentDraft(amount: '1e2').check(due: 100).ok, isFalse);
      expect(const RefundDraft(amount: 'NaN', reason: 'x').check(refundable: 100).ok, isFalse);
      expect(const RefundDraft(amount: 'Infinity', reason: 'x').check(refundable: 100).ok, isFalse);
    });

    test('a currency sign is tolerated', () {
      expect(const PaymentDraft(amount: 'tk 100').check(due: 100).ok, isTrue);
      expect(const PaymentDraft(amount: '৳100').check(due: 100).ok, isTrue);
    });
  });
}
