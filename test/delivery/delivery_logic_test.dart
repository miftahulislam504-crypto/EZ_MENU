import 'package:ez_menu/features/delivery/delivery_logic.dart';
import 'package:ez_menu/features/delivery/delivery_models.dart';
import 'package:flutter_test/flutter_test.dart';

DeliveryOrder order(
  String status, {
  String id = 'o1',
  String? rider,
  double due = 0,
  DateTime? placedAt,
  DateTime? confirmedAt,
  DateTime? readyAt,
  DateTime? dispatchedAt,
  DateTime? servedAt,
  DateTime? scheduledFor,
}) =>
    DeliveryOrder(
      id: id,
      orderNo: '#$id',
      status: status,
      riderName: rider,
      amountDue: due,
      placedAt: placedAt,
      confirmedAt: confirmedAt,
      readyAt: readyAt,
      dispatchedAt: dispatchedAt,
      servedAt: servedAt,
      scheduledFor: scheduledFor,
    );

void main() {
  final now = DateTime(2026, 12, 2, 14, 0);

  group('lanes', () {
    test('an order sits in the lane of its status', () {
      expect(laneOf(order('confirmed')), DeliveryLane.preparing);
      expect(laneOf(order('preparing')), DeliveryLane.preparing);
      expect(laneOf(order('ready')), DeliveryLane.ready);
      expect(laneOf(order('out_for_delivery')), DeliveryLane.onTheRoad);
      expect(laneOf(order('served')), DeliveryLane.delivered);
      expect(laneOf(order('completed')), DeliveryLane.delivered);
    });

    test('every lane has a title and an empty text', () {
      for (final lane in DeliveryLane.values) {
        expect(laneTitle(lane), isNotEmpty);
        expect(laneEmpty(lane), isNotEmpty);
      }
    });

    test('open lanes list the oldest first and delivered lists the newest first', () {
      final groups = groupByLane([
        order('ready', id: 'late', placedAt: now.subtract(const Duration(minutes: 5))),
        order('ready', id: 'early', placedAt: now.subtract(const Duration(minutes: 50))),
        order('served', id: 'old', placedAt: now.subtract(const Duration(hours: 3))),
        order('served', id: 'new', placedAt: now.subtract(const Duration(hours: 1))),
      ]);
      expect([for (final o in groups[DeliveryLane.ready]!) o.id], ['early', 'late']);
      expect([for (final o in groups[DeliveryLane.delivered]!) o.id], ['new', 'old']);
      expect(groups[DeliveryLane.preparing], isEmpty);
      expect(groups[DeliveryLane.onTheRoad], isEmpty);
    });

    test('a booked order is sorted by its booked time', () {
      final groups = groupByLane([
        order('confirmed', id: 'b', placedAt: now, scheduledFor: now.add(const Duration(hours: 5))),
        order('confirmed', id: 'a', placedAt: now, scheduledFor: now.add(const Duration(hours: 2))),
      ]);
      expect([for (final o in groups[DeliveryLane.preparing]!) o.id], ['a', 'b']);
    });
  });

  group('what can be done', () {
    test('a rider can be chosen until the order is delivered', () {
      for (final s in ['confirmed', 'preparing', 'ready', 'out_for_delivery']) {
        expect(canChooseRider(order(s)), isTrue, reason: s);
      }
      for (final s in ['new', 'pending_payment', 'served', 'completed', 'cancelled']) {
        expect(canChooseRider(order(s)), isFalse, reason: s);
      }
    });

    test('an order can leave only when it is ready and has a rider', () {
      expect(canSendOut(order('ready', rider: 'Rafiq')), isTrue);
      expect(canSendOut(order('ready')), isFalse);
      expect(canSendOut(order('ready', rider: '  ')), isFalse);
      expect(canSendOut(order('preparing', rider: 'Rafiq')), isFalse);
    });

    test('only an order on the road can be marked delivered', () {
      expect(canMarkDelivered(order('out_for_delivery')), isTrue);
      expect(canMarkDelivered(order('ready')), isFalse);
      expect(canMarkDelivered(order('served')), isFalse);
    });

    test('a waiting order without a rider needs one', () {
      expect(needsRider(order('confirmed')), isTrue);
      expect(needsRider(order('ready')), isTrue);
      expect(needsRider(order('ready', rider: 'Rafiq')), isFalse);
      expect(needsRider(order('out_for_delivery')), isFalse);
      expect(needsRider(order('served')), isFalse);
    });

    test('the board counts ready orders and cooking orders without a rider', () {
      final orders = [
        order('ready', id: '1', rider: 'Rafiq'),
        order('confirmed', id: '2'),
        order('preparing', id: '3', rider: 'Rafiq'),
        order('out_for_delivery', id: '4'),
        order('served', id: '5'),
      ];
      expect(boardAttention(orders), 2);
      expect(boardAttention(const <DeliveryOrder>[]), 0);
    });
  });

  group('delay and progress', () {
    test('an order on the road is late after the road limit', () {
      final out = order('out_for_delivery', dispatchedAt: now.subtract(const Duration(minutes: 50)));
      expect(delayText(out, now), 'Out for 50 min');
      final fresh = order('out_for_delivery', dispatchedAt: now.subtract(const Duration(minutes: 20)));
      expect(delayText(fresh, now), isNull);
      expect(delayText(fresh, now, roadMinutes: 10), 'Out for 20 min');
    });

    test('a ready order is late after the wait limit', () {
      final waiting = order('ready', readyAt: now.subtract(const Duration(minutes: 14)));
      expect(delayText(waiting, now), 'Waiting 14 min');
      final soon = order('ready', readyAt: now.subtract(const Duration(minutes: 4)));
      expect(delayText(soon, now), isNull);
    });

    test('cooking and delivered orders are never reported late', () {
      expect(delayText(order('preparing', confirmedAt: now.subtract(const Duration(hours: 2))), now), isNull);
      expect(delayText(order('served', servedAt: now.subtract(const Duration(hours: 2))), now), isNull);
    });

    test('progress text follows the lane', () {
      expect(progressText(order('confirmed', confirmedAt: now), now), 'Just sent to the kitchen');
      expect(
        progressText(order('preparing', confirmedAt: now.subtract(const Duration(minutes: 9))), now),
        'In the kitchen for 9 min',
      );
      expect(progressText(order('ready', readyAt: now.subtract(const Duration(minutes: 4))), now), 'Ready 4 min ago');
      expect(progressText(order('ready', readyAt: now), now), 'Ready just now');
      expect(
        progressText(order('out_for_delivery', dispatchedAt: now.subtract(const Duration(minutes: 12))), now),
        'Out for 12 min',
      );
      expect(progressText(order('out_for_delivery', dispatchedAt: now), now), 'Just left');
      expect(
        progressText(order('served', servedAt: now.subtract(const Duration(minutes: 70))), now),
        'Delivered 1 h 10 min ago',
      );
    });
  });

  group('cards', () {
    test('the address is one tidy line', () {
      const o = DeliveryOrder(
        id: '1',
        orderNo: '#1',
        status: 'ready',
        address: ' House 4, Road 2 ',
        area: 'Dhanmondi',
        thana: '',
        district: 'Dhaka',
      );
      expect(addressLine(o), 'House 4, Road 2, Dhanmondi, Dhaka');
      expect(addressLine(order('ready')), '');
    });

    test('cash to collect is only shown when something is due', () {
      expect(cashToCollect(order('ready', due: 850)), 850);
      expect(cashToCollect(order('ready', due: 0)), isNull);
      expect(cashToCollect(order('ready', due: 0.001)), isNull);
    });
  });

  group('riders', () {
    test('load text', () {
      expect(riderLoadText(const Rider(id: 'r', name: 'A')), 'Free');
      expect(riderLoadText(const Rider(id: 'r', name: 'A', activeOrders: 2)), '2 active');
      expect(
        riderLoadText(const Rider(id: 'r', name: 'A', activeOrders: 1, deliveredToday: 4)),
        '1 active, 4 delivered today',
      );
      expect(riderLoadText(const Rider(id: 'r', name: 'A', deliveredToday: 3)), '3 delivered today');
    });

    test('only working riders are offered, the least busy first', () {
      final list = chooseableRiders(const [
        Rider(id: '1', name: 'Zubair', activeOrders: 0),
        Rider(id: '2', name: 'Abir', activeOrders: 2),
        Rider(id: '3', name: 'Off', isActive: false),
        Rider(id: '4', name: 'Anis', activeOrders: 0),
      ]);
      expect([for (final r in list) r.name], ['Anis', 'Zubair', 'Abir']);
    });

    test('rider form problems', () {
      expect(riderProblem(name: ' '), 'Enter a name.');
      expect(riderProblem(name: 'Rafiq'), isNull);
      expect(riderProblem(name: 'Rafiq', phone: '01712345678'), isNull);
      expect(riderProblem(name: 'Rafiq', phone: '123'), 'The mobile number should look like 01XXXXXXXXX.');
      expect(
        riderProblem(name: 'Pathao rider', kind: RiderKind.thirdParty),
        'Enter the courier service name.',
      );
      expect(riderProblem(name: 'Pathao rider', kind: RiderKind.thirdParty, provider: 'Pathao'), isNull);
    });
  });

  group('numbers', () {
    test('average text', () {
      expect(averageText(null), '-');
      expect(averageText(41.6), '42 min');
      expect(averageText(75), '1 h 15 min');
    });

    test('range start is midnight of the first day', () {
      final at = DateTime(2026, 12, 10, 16, 30);
      expect(rangeStart(DeliveryRange.today, at), DateTime(2026, 12, 10));
      expect(rangeStart(DeliveryRange.week, at), DateTime(2026, 12, 4));
      expect(rangeStart(DeliveryRange.month, at), DateTime(2026, 11, 11));
    });
  });
}
