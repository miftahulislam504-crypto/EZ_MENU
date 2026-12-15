import 'package:ez_menu/features/delivery/delivery_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeliveryBoard.tryParse', () {
    test('reads orders, riders, rights and the courier service', () {
      final board = DeliveryBoard.tryParse({
        'orders': [
          {
            'id': 'o1',
            'order_no': 'A-101',
            'status': 'ready',
            'customer_name': 'Nadia',
            'customer_phone': '01712345678',
            'address': 'House 4',
            'total': '720.50',
            'amount_due': 720.5,
            'payment_status': 'unpaid',
            'rider_name': 'Rafiq',
            'rider_phone': '01811111111',
            'delivery_ref': 'PX-9',
            'ready_at': '2026-12-02T08:00:00Z',
            'item_count': 3,
          },
        ],
        'riders': [
          {'id': 'r1', 'name': 'Rafiq', 'kind': 'own', 'active_orders': 1, 'delivered_today': 4},
          {'id': 'r2', 'name': 'Pathao', 'kind': 'third_party', 'provider_name': 'Pathao', 'is_active': false},
        ],
        'can': {'manage': true, 'contacts': false},
        'provider': 'Pathao',
      })!;
      expect(board.orders, hasLength(1));
      final order = board.orders.single;
      expect(order.orderNo, 'A-101');
      expect(order.total, 720.5);
      expect(order.amountDue, 720.5);
      expect(order.hasRider, isTrue);
      expect(order.deliveryRef, 'PX-9');
      expect(order.readyAt, isNotNull);
      expect(order.itemCount, 3);
      expect(board.riders, hasLength(2));
      expect(board.riders.first.activeOrders, 1);
      expect(board.riders.first.deliveredToday, 4);
      expect(board.riders.last.isThirdParty, isTrue);
      expect(board.riders.last.isActive, isFalse);
      expect(board.canManage, isTrue);
      expect(board.canContacts, isFalse);
      expect(board.provider, 'Pathao');
    });

    test('a refusal or a wrong shape gives no board', () {
      expect(DeliveryBoard.tryParse({'error': 'forbidden'}), isNull);
      expect(DeliveryBoard.tryParse(null), isNull);
      expect(DeliveryBoard.tryParse('nope'), isNull);
    });

    test('missing fields fall back to safe values', () {
      final board = DeliveryBoard.tryParse(<String, dynamic>{})!;
      expect(board.orders, isEmpty);
      expect(board.riders, isEmpty);
      expect(board.canManage, isFalse);
      expect(board.provider, isNull);
      final order = DeliveryOrder.fromJson({'id': 'x'});
      expect(order.status, 'confirmed');
      expect(order.paymentStatus, 'unpaid');
      expect(order.hasRider, isFalse);
      expect(Rider.fromJson({'id': 'r'}).name, 'Rider');
      expect(Rider.fromJson({'id': 'r'}).isActive, isTrue);
    });
  });

  group('DeliveryStats.tryParse', () {
    test('reads the summary and the riders', () {
      final stats = DeliveryStats.tryParse({
        'summary': {
          'delivered': 12,
          'avg_dispatch_to_door_min': 21.4,
          'avg_order_to_door_min': 48,
          'sales': '9800',
        },
        'riders': [
          {'rider': 'Rafiq', 'deliveries': 7, 'avg_minutes': 19.5},
          {'deliveries': 5},
        ],
      })!;
      expect(stats.delivered, 12);
      expect(stats.avgDispatchToDoor, 21.4);
      expect(stats.avgOrderToDoor, 48);
      expect(stats.sales, 9800);
      expect(stats.riders, hasLength(2));
      expect(stats.riders.first.rider, 'Rafiq');
      expect(stats.riders.last.rider, 'Not recorded');
      expect(stats.riders.last.avgMinutes, isNull);
    });

    test('an empty period has zeros and no averages', () {
      final stats = DeliveryStats.tryParse(<String, dynamic>{})!;
      expect(stats.delivered, 0);
      expect(stats.avgOrderToDoor, isNull);
      expect(stats.riders, isEmpty);
      expect(DeliveryStats.tryParse({'error': 'x'}), isNull);
    });
  });

  test('rider kind labels', () {
    expect(RiderKind.label(RiderKind.own), 'Own rider');
    expect(RiderKind.label(RiderKind.thirdParty), 'Courier service');
  });
}
