import 'package:ez_menu/features/orders/order_ops_logic.dart';
import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('canAddDishes', () {
    test('while the kitchen has not finished', () {
      for (final s in ['new', 'confirmed', 'preparing']) {
        expect(canAddDishes(s), isTrue, reason: s);
      }
    });

    test('not before payment, nor once the food is ready or the order is closed', () {
      for (final s in ['pending_payment', 'ready', 'out_for_delivery', 'served', 'completed', 'cancelled', 'rejected']) {
        expect(canAddDishes(s), isFalse, reason: s);
      }
    });
  });

  group('deliveryOrderOf', () {
    test('carries the rider, the money and the status of the order', () {
      final header = OrderHeader(
        id: 'o1',
        orderNo: 'A-17',
        orderType: 'delivery',
        status: 'ready',
        customerName: 'Nadia',
        riderId: 'r1',
        rider: RiderInfo(
          name: 'Rafiq',
          phone: '01712345678',
          ref: 'PX-9',
          assignedAt: DateTime.utc(2026, 12, 2, 8),
        ),
        total: 700,
        amountDue: 450,
        paymentStatus: 'partially_paid',
      );
      final delivery = deliveryOrderOf(header);
      expect(delivery.id, 'o1');
      expect(delivery.orderNo, 'A-17');
      expect(delivery.status, 'ready');
      expect(delivery.customerName, 'Nadia');
      expect(delivery.riderId, 'r1');
      expect(delivery.riderName, 'Rafiq');
      expect(delivery.riderPhone, '01712345678');
      expect(delivery.deliveryRef, 'PX-9');
      expect(delivery.riderAssignedAt, DateTime.utc(2026, 12, 2, 8));
      expect(delivery.hasRider, isTrue);
      expect(delivery.total, 700);
      expect(delivery.amountDue, 450);
      expect(delivery.paymentStatus, 'partially_paid');
    });

    test('an order without a rider has none on the delivery view', () {
      const header = OrderHeader(id: 'o2', orderNo: 'A-18', orderType: 'delivery', status: 'confirmed');
      final delivery = deliveryOrderOf(header);
      expect(delivery.hasRider, isFalse);
      expect(delivery.riderId, isNull);
      expect(delivery.riderName, isNull);
    });
  });
}
