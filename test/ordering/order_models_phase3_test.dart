import 'package:ez_menu/features/ordering/order_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> view({Map<String, dynamic>? order, Map<String, dynamic>? can}) => {
      'order': {
        'id': 'o1',
        'order_no': 'A-17',
        'order_type': 'delivery',
        'status': 'ready',
        'total': 700,
        ...?order,
      },
      'business': {'id': 'b1', 'slug': 'cafe', 'name_en': 'Cafe'},
      'branch': {'id': 'br1', 'slug': 'main'},
      if (can != null) 'can': can,
    };

void main() {
  group('RiderInfo.tryParse', () {
    test('reads the rider of an order', () {
      final rider = RiderInfo.tryParse({
        'name': 'Rafiq',
        'phone': '01712345678',
        'ref': 'PX-9',
        'assigned_at': '2026-12-02T08:30:00Z',
      })!;
      expect(rider.name, 'Rafiq');
      expect(rider.phone, '01712345678');
      expect(rider.ref, 'PX-9');
      expect(rider.assignedAt, isNotNull);
    });

    test('a rider needs a name', () {
      expect(RiderInfo.tryParse({'phone': '01712345678'}), isNull);
      expect(RiderInfo.tryParse(null), isNull);
      expect(RiderInfo.tryParse('Rafiq'), isNull);
      expect(RiderInfo.tryParse({'name': 'Rafiq'})!.phone, isNull);
    });
  });

  group('the order header of Phase 3', () {
    test('reads the people, the rider and the booking', () {
      final parsed = OrderView.tryParse(view(order: {
        'source': 'staff',
        'branch_id': 'br1',
        'session_id': 's1',
        'rider_id': 'r1',
        'rider': {'name': 'Rafiq', 'phone': '01712345678'},
        'assigned_to': 'u1',
        'assigned_to_name': 'Nadia',
        'created_by_name': 'Shuvo',
        'accepted_by_name': 'Nadia',
        'served_by_name': 'Imran',
        'rescheduled_count': 2,
        'scheduled_for': '2026-12-05T10:00:00Z',
        'table_names': ['T1', 'T2'],
      }))!;
      final order = parsed.order;
      expect(order.isStaffOrder, isTrue);
      expect(order.hasRider, isTrue);
      expect(order.rider!.name, 'Rafiq');
      expect(order.riderId, 'r1');
      expect(order.assignedTo, 'u1');
      expect(order.assignedToName, 'Nadia');
      expect(order.createdByName, 'Shuvo');
      expect(order.acceptedByName, 'Nadia');
      expect(order.servedByName, 'Imran');
      expect(order.rescheduledCount, 2);
      expect(order.isScheduled, isTrue);
      expect(order.sessionId, 's1');
      expect(order.branchId, 'br1');
      expect(order.tableNames, ['T1', 'T2']);
    });

    test('a plain customer order has none of it', () {
      final order = OrderView.tryParse(view())!.order;
      expect(order.isStaffOrder, isFalse);
      expect(order.hasRider, isFalse);
      expect(order.rescheduledCount, 0);
      expect(order.assignedToName, isNull);
      expect(order.isScheduled, isFalse);
      expect(order.tableNames, isEmpty);
    });
  });

  group('OrderCan of Phase 3', () {
    test('reads what the guest may do on the order page', () {
      final can = OrderView.tryParse(view(can: {
        'cancel': true,
        'reschedule': true,
        'change_until': '2026-12-05T09:00:00Z',
        'call_waiter': true,
        'request_bill': true,
        'open_requests': ['call_waiter'],
      }))!
          .can;
      expect(can.cancel, isTrue);
      expect(can.reschedule, isTrue);
      expect(can.changeUntil, isNotNull);
      expect(can.callWaiter, isTrue);
      expect(can.requestBill, isTrue);
      expect(can.waiterCalled, isTrue);
      expect(can.billRequested, isFalse);
    });

    test('by default the guest may do nothing extra', () {
      const can = OrderCan();
      expect(can.reschedule, isFalse);
      expect(can.changeUntil, isNull);
      expect(can.callWaiter, isFalse);
      expect(can.requestBill, isFalse);
      expect(can.openRequests, isEmpty);
      expect(can.waiterCalled, isFalse);
      expect(can.billRequested, isFalse);
    });

    test('both requests can be open at once', () {
      final can = OrderCan.fromJson({
        'open_requests': ['call_waiter', 'request_bill'],
      });
      expect(can.waiterCalled, isTrue);
      expect(can.billRequested, isTrue);
    });
  });
}
