import 'package:ez_menu/features/scheduled/scheduled_logic.dart';
import 'package:ez_menu/features/scheduled/scheduled_models.dart';
import 'package:flutter_test/flutter_test.dart';

ScheduledOrder booked(String id, DateTime at, {String status = 'confirmed'}) =>
    ScheduledOrder(id: id, orderNo: '#$id', scheduledFor: at, status: status);

void main() {
  final now = DateTime(2026, 12, 2, 10, 7, 30);

  group('statuses', () {
    test('staff can move the time until the kitchen starts', () {
      expect(canRescheduleStatus('pending_payment'), isTrue);
      expect(canRescheduleStatus('new'), isTrue);
      expect(canRescheduleStatus('confirmed'), isTrue);
      expect(canRescheduleStatus('preparing'), isFalse);
      expect(canRescheduleStatus('ready'), isFalse);
      expect(canRescheduleStatus('served'), isFalse);
      expect(canRescheduleStatus('cancelled'), isFalse);
    });
  });

  group('quarter hours', () {
    test('round up to the next quarter', () {
      expect(roundUpQuarter(DateTime(2026, 12, 2, 10, 7, 30)), DateTime(2026, 12, 2, 10, 15));
      expect(roundUpQuarter(DateTime(2026, 12, 2, 10, 15)), DateTime(2026, 12, 2, 10, 15));
      expect(roundUpQuarter(DateTime(2026, 12, 2, 10, 15, 1)), DateTime(2026, 12, 2, 10, 30));
      expect(roundUpQuarter(DateTime(2026, 12, 2, 10, 46)), DateTime(2026, 12, 2, 11, 0));
      expect(roundUpQuarter(DateTime(2026, 12, 2, 23, 50)), DateTime(2026, 12, 3, 0, 0));
    });

    test('the quarter that holds a time starts at or before it', () {
      expect(quarterStart(DateTime(2026, 12, 2, 10, 29, 59)), DateTime(2026, 12, 2, 10, 15));
      expect(quarterStart(DateTime(2026, 12, 2, 10, 30)), DateTime(2026, 12, 2, 10, 30));
      expect(quarterStart(DateTime(2026, 12, 2, 10, 0)), DateTime(2026, 12, 2, 10, 0));
    });
  });

  group('slot load', () {
    final board = ScheduledBoard(
      capacity: 4,
      orders: [
        booked('a', DateTime(2026, 12, 2, 12, 20)),
        booked('b', DateTime(2026, 12, 2, 12, 25)),
        booked('c', DateTime(2026, 12, 2, 13, 0)),
      ],
      slots: [
        SlotLoad(slot: DateTime(2026, 12, 2, 12, 15), count: 3),
        SlotLoad(slot: DateTime(2026, 12, 2, 13, 0), count: 1),
        SlotLoad(slot: DateTime(2026, 12, 3, 9, 0), count: 2),
      ],
    );

    test('counts the orders of one quarter', () {
      expect(slotCount(board, DateTime(2026, 12, 2, 12, 29)), 3);
      expect(slotCount(board, DateTime(2026, 12, 2, 12, 30)), 0);
    });

    test('an order that moves within its own quarter does not fill it twice', () {
      expect(slotCount(board, DateTime(2026, 12, 2, 12, 20), excludeOrderId: 'a'), 2);
      expect(slotCount(board, DateTime(2026, 12, 2, 12, 20), excludeOrderId: 'c'), 3);
    });

    test('state grows from free to busy to full', () {
      expect(slotState(0, 4), SlotState.free);
      expect(slotState(2, 4), SlotState.free);
      expect(slotState(3, 4), SlotState.busy);
      expect(slotState(4, 4), SlotState.full);
      expect(slotState(9, 4), SlotState.full);
      expect(slotState(50, 0), SlotState.free);
    });

    test('state text', () {
      expect(slotStateText(3, 4), '3 of 4 booked');
      expect(slotStateText(1, 0), '1 order');
      expect(slotStateText(5, 0), '5 orders');
    });

    test('the slots of a day are in time order and stay on that day', () {
      final slots = slotsOfDay(board, DateTime(2026, 12, 2, 18, 0));
      expect([for (final s in slots) s.slot.hour], [12, 13]);
      expect(slotsOfDay(board, DateTime(2026, 12, 4)), isEmpty);
    });
  });

  group('days', () {
    test('labels', () {
      expect(dayLabel(DateTime(2026, 12, 2, 23), now), 'Today');
      expect(dayLabel(DateTime(2026, 12, 3, 1), now), 'Tomorrow');
      expect(dayLabel(DateTime(2026, 12, 5, 9), now), 'Sat 5 Dec');
    });

    test('orders are grouped by day, earliest first', () {
      final days = groupByDay([
        booked('c', DateTime(2026, 12, 3, 9, 0)),
        booked('b', DateTime(2026, 12, 2, 18, 30)),
        booked('a', DateTime(2026, 12, 2, 12, 0)),
      ], now);
      expect([for (final d in days) d.label], ['Today', 'Tomorrow']);
      expect([for (final o in days.first.orders) o.id], ['a', 'b']);
      expect(days.last.orders.single.id, 'c');
      expect(groupByDay(const <ScheduledOrder>[], now), isEmpty);
    });

    test('orders per hour', () {
      final perHour = ordersPerHour([
        booked('a', DateTime(2026, 12, 2, 12, 0)),
        booked('b', DateTime(2026, 12, 2, 12, 45)),
        booked('c', DateTime(2026, 12, 2, 19, 15)),
      ]);
      expect(perHour[12], 2);
      expect(perHour[19], 1);
      expect(perHour[8], isNull);
    });

    test('a booking starts soon when it is within the window or late', () {
      expect(startsSoon(booked('a', now.add(const Duration(minutes: 30))), now), isTrue);
      expect(startsSoon(booked('a', now.subtract(const Duration(minutes: 20))), now), isTrue);
      expect(startsSoon(booked('a', now.add(const Duration(hours: 3))), now), isFalse);
      expect(startsSoon(booked('a', now.add(const Duration(hours: 3))), now, minutes: 240), isTrue);
    });
  });

  group('reschedule problems', () {
    test('a time is needed and must be in the future', () {
      expect(rescheduleProblem(null, now), 'Choose a new time.');
      expect(rescheduleProblem(now.subtract(const Duration(minutes: 1)), now), 'Choose a time in the future.');
      expect(rescheduleProblem(now, now), 'Choose a time in the future.');
    });

    test('the same time is refused', () {
      final current = now.add(const Duration(hours: 2));
      expect(rescheduleProblem(current, now, current: current), 'That is the time the order already has.');
      expect(rescheduleProblem(current.add(const Duration(minutes: 15)), now, current: current), isNull);
      expect(rescheduleProblem(current, now), isNull);
    });
  });

  group('ScheduledBoard.tryParse', () {
    test('reads orders and slots', () {
      final board = ScheduledBoard.tryParse({
        'capacity': 6,
        'orders': [
          {
            'id': 'o1',
            'order_no': 'A-7',
            'scheduled_for': '2026-12-02T10:00:00Z',
            'order_type': 'delivery',
            'rescheduled_count': 2,
            'customer_name': 'Nadia',
            'total': 540,
            'item_count': 2,
          },
        ],
        'slots': [
          {'slot': '2026-12-02T10:00:00Z', 'count': 2},
          {'count': 1},
        ],
      })!;
      expect(board.hasLimit, isTrue);
      expect(board.capacity, 6);
      expect(board.orders.single.orderType, 'delivery');
      expect(board.orders.single.rescheduledCount, 2);
      expect(board.orders.single.total, 540);
      expect(board.slots, hasLength(1));
      expect(board.slots.single.count, 2);
    });

    test('no limit and wrong shapes', () {
      expect(ScheduledBoard.tryParse(<String, dynamic>{})!.hasLimit, isFalse);
      expect(ScheduledBoard.tryParse({'error': 'forbidden'}), isNull);
      expect(ScheduledBoard.tryParse(42), isNull);
    });
  });
}
