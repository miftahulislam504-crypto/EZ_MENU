import 'package:ez_menu/features/kitchen/kitchen_logic.dart';
import 'package:ez_menu/features/kitchen/kitchen_models.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime at(int minute) => DateTime.utc(2026, 11, 29, 12, minute);

KitchenItem item(String id, {String status = ItemStatus.pending, String? station}) =>
    KitchenItem(id: id, nameEn: 'Dish $id', itemStatus: status, stationId: station);

KitchenTicket ticket(
  String id, {
  String status = 'confirmed',
  bool priority = false,
  DateTime? received,
  DateTime? due,
  int? limit = 15,
  List<KitchenItem>? items,
}) =>
    KitchenTicket(
      id: id,
      orderNo: 'T-$id',
      orderType: 'dine_in',
      status: status,
      priority: priority,
      confirmedAt: received,
      dueAt: due,
      thresholdMin: limit,
      items: items ?? [item('$id-a')],
    );

void main() {
  group('clock and text', () {
    test('skew is the server time minus the device time at reading', () {
      expect(clockSkew(serverTime: at(10), fetchedAt: at(7)), equals(const Duration(minutes: 3)));
      expect(clockSkew(serverTime: null, fetchedAt: at(7)), equals(Duration.zero));
      expect(clockSkew(serverTime: at(10), fetchedAt: null), equals(Duration.zero));
    });

    test('minutes since never go negative', () {
      expect(minutesSince(at(0), at(7)), equals(7));
      expect(minutesSince(at(9), at(7)), equals(0));
      expect(minutesSince(null, at(7)), equals(0));
    });

    test('elapsed text', () {
      expect(elapsedText(0), equals('Just now'));
      expect(elapsedText(7), equals('7 min'));
      expect(elapsedText(60), equals('1 h'));
      expect(elapsedText(65), equals('1 h 05 min'));
      expect(elapsedText(130), equals('2 h 10 min'));
    });

    test('minutes and hours read well', () {
      expect(minutesText(null), equals('-'));
      expect(minutesText(12), equals('12 min'));
      expect(minutesText(12.54), equals('12.5 min'));
      expect(minutesText(130.2), equals('130 min'));
      expect(hourText(0), equals('12 am'));
      expect(hourText(12), equals('12 pm'));
      expect(hourText(19), equals('7 pm'));
    });
  });

  group('urgency', () {
    test('a ticket is on time until the last quarter of its limit', () {
      final t = ticket('1', received: at(0), due: at(20), limit: 20);
      expect(ticketUrgency(t, at(10)), equals(Urgency.onTime));
      expect(ticketUrgency(t, at(14)), equals(Urgency.onTime));
      expect(ticketUrgency(t, at(15)), equals(Urgency.dueSoon));
      expect(ticketUrgency(t, at(19)), equals(Urgency.dueSoon));
      expect(ticketUrgency(t, at(20)), equals(Urgency.late));
      expect(ticketUrgency(t, at(45)), equals(Urgency.late));
    });

    test('the warning window is at least two minutes', () {
      final t = ticket('1', received: at(0), due: at(4), limit: 4);
      expect(ticketUrgency(t, at(1)), equals(Urgency.onTime));
      expect(ticketUrgency(t, at(2)), equals(Urgency.dueSoon));
    });

    test('a ready ticket is never late, and one without a limit is on time', () {
      final ready = ticket('1', status: 'ready', due: at(1));
      expect(ticketUrgency(ready, at(30)), equals(Urgency.ready));
      expect(ticketUrgency(ticket('2', due: null), at(30)), equals(Urgency.onTime));
    });

    test('due text', () {
      final t = ticket('1', received: at(0), due: at(20));
      expect(dueText(t, at(14)), equals('Due in 6 min'));
      expect(dueText(t, at(19)), equals('Due in 1 min'));
      expect(dueText(t, at(20)), equals('Due now'));
      expect(dueText(t, at(27)), equals('Late by 7 min'));
      expect(dueText(ticket('2', status: 'ready', due: at(20)), at(1)), isEmpty);
      expect(dueText(ticket('3', due: null), at(1)), isEmpty);
    });

    test('late count looks at the tickets on the stove only', () {
      final list = [
        ticket('1', due: at(5)),
        ticket('2', due: at(50)),
        ticket('3', status: 'ready', due: at(5)),
      ];
      expect(lateCount(list, at(10)), equals(1));
    });
  });

  group('sorting and columns', () {
    test('priority first, then the longest wait', () {
      final sorted = sortTickets([
        ticket('late', received: at(5)),
        ticket('early', received: at(1)),
        ticket('vip', received: at(9), priority: true),
        ticket('none'),
      ]);
      expect(sorted.map((t) => t.id).toList(), equals(['vip', 'early', 'late', 'none']));
    });

    test('equal times fall back to the order number', () {
      final sorted = sortTickets([
        ticket('b', received: at(1)),
        ticket('a', received: at(1)),
      ]);
      expect(sorted.map((t) => t.id).toList(), equals(['a', 'b']));
    });

    test('columns follow the order status without dish tracking', () {
      final cols = splitColumns([
        ticket('1', status: 'confirmed', received: at(1)),
        ticket('2', status: 'preparing', received: at(2)),
        ticket('3', status: 'ready', received: at(3)),
        ticket('4', status: 'confirmed', received: at(0)),
      ], itemMode: false);
      expect(cols.fresh.map((t) => t.id).toList(), equals(['4', '1']));
      expect(cols.preparing.map((t) => t.id).toList(), equals(['2']));
      expect(cols.ready.map((t) => t.id).toList(), equals(['3']));
      expect(cols.total, equals(4));
    });

    test('with dish tracking the dishes decide', () {
      final started = ticket('s', items: [item('1', status: ItemStatus.preparing), item('2')]);
      final finished = ticket('f', items: [
        item('3', status: ItemStatus.ready),
        item('4', status: ItemStatus.served),
      ]);
      final untouched = ticket('u', items: [item('5'), item('6')]);
      expect(columnOf(started, itemMode: true), equals(KitchenColumn.preparing));
      expect(columnOf(finished, itemMode: true), equals(KitchenColumn.ready));
      expect(columnOf(untouched, itemMode: true), equals(KitchenColumn.fresh));
      expect(columnOf(started, itemMode: false), equals(KitchenColumn.fresh));
    });

    test('an order that is ready stays ready whatever its dishes say', () {
      expect(columnOf(ticket('1', status: 'ready'), itemMode: true), equals(KitchenColumn.ready));
    });

    test('a ticket without dishes falls back to the order status', () {
      expect(columnOf(ticket('1', status: 'preparing', items: const <KitchenItem>[]), itemMode: true),
          equals(KitchenColumn.preparing));
    });
  });

  group('stations', () {
    test('a station sees only its dishes and only tickets that have some', () {
      final list = [
        ticket('1', items: [item('a', station: 'grill'), item('b', station: 'bar')]),
        ticket('2', items: [item('c', station: 'bar')]),
        ticket('3', items: [item('d')]),
      ];
      final grill = forStation(list, 'grill');
      expect(grill.length, equals(1));
      expect(grill.first.items.map((i) => i.id).toList(), equals(['a']));
      expect(forStation(list, 'bar').length, equals(2));
      expect(forStation(list, null).length, equals(3));
      expect(forStation(list, 'none'), isEmpty);
    });
  });

  group('ticket action', () {
    test('without dish tracking the order moves', () {
      final fresh = ticketAction(ticket('1'), itemMode: false)!;
      expect(fresh.orderStatus, equals('preparing'));
      expect(fresh.movesItems, isFalse);
      final cooking = ticketAction(ticket('2', status: 'preparing'), itemMode: false)!;
      expect(cooking.orderStatus, equals('ready'));
      expect(ticketAction(ticket('3', status: 'ready'), itemMode: false), isNull);
    });

    test('with dish tracking only the dishes that need it move', () {
      final fresh = ticketAction(
        ticket('1', items: [item('a'), item('b')]),
        itemMode: true,
      )!;
      expect(fresh.movesItems, isTrue);
      expect(fresh.itemStatus, equals(ItemStatus.preparing));
      expect(fresh.itemIds, equals(['a', 'b']));

      // One dish already started puts the ticket in the preparing column.
      final cooking = ticketAction(
        ticket('2', status: 'preparing', items: [
          item('a', status: ItemStatus.ready),
          item('b', status: ItemStatus.preparing),
          item('c'),
        ]),
        itemMode: true,
      )!;
      expect(cooking.itemStatus, equals(ItemStatus.ready));
      expect(cooking.itemIds, equals(['b', 'c']));

      final partly = ticketAction(
        ticket('3', items: [item('a'), item('b', status: ItemStatus.preparing)]),
        itemMode: true,
      )!;
      expect(partly.itemStatus, equals(ItemStatus.ready));
      expect(partly.itemIds, equals(['a', 'b']));
    });

    test('a preparing order whose dishes are all done moves the order', () {
      final t = ticket('1', status: 'preparing', items: [item('a', status: ItemStatus.ready)]);
      // Every dish is done, so the ticket already sits in the ready column.
      expect(ticketAction(t, itemMode: true), isNull);
    });

    test('a started order with only untouched dishes still starts them', () {
      final t = ticket('1', status: 'confirmed', items: [item('a'), item('b')]);
      final action = ticketAction(t, itemMode: true)!;
      expect(action.itemIds, equals(['a', 'b']));
    });
  });

  group('dish status', () {
    test('forward and back', () {
      expect(nextItemStatus(ItemStatus.pending), equals(ItemStatus.preparing));
      expect(nextItemStatus(ItemStatus.preparing), equals(ItemStatus.ready));
      expect(nextItemStatus(ItemStatus.ready), isNull);
      expect(nextItemStatus(ItemStatus.served), isNull);
      expect(previousItemStatus(ItemStatus.ready), equals(ItemStatus.preparing));
      expect(previousItemStatus(ItemStatus.preparing), equals(ItemStatus.pending));
      expect(previousItemStatus(ItemStatus.pending), isNull);
      expect(previousItemStatus(ItemStatus.served), isNull);
    });

    test('labels', () {
      expect(itemActionLabel(ItemStatus.pending), equals('Start'));
      expect(itemActionLabel(ItemStatus.preparing), equals('Ready'));
      expect(itemActionLabel(ItemStatus.ready), isEmpty);
      expect(itemStatusText(ItemStatus.served), equals('Served'));
    });

    test('progress text', () {
      final t = ticket('1', items: [item('a', status: ItemStatus.ready), item('b'), item('c')]);
      expect(progressText(t), equals('1 of 3 dishes ready'));
      expect(progressText(ticket('2', items: [item('a')])), equals('0 of 1 dish ready'));
    });

    test('changes show before the server confirms them', () {
      final list = [
        ticket('1', items: [item('a'), item('b')]),
        ticket('2', items: [item('c')]),
      ];
      final changed = applyItemStatus(list, {'a', 'c'}, ItemStatus.ready);
      expect(changed[0].items[0].itemStatus, equals(ItemStatus.ready));
      expect(changed[0].items[1].itemStatus, equals(ItemStatus.pending));
      expect(changed[1].items[0].itemStatus, equals(ItemStatus.ready));
      expect(list[0].items[0].itemStatus, equals(ItemStatus.pending));

      final moved = applyOrderStatus(list, '2', 'preparing');
      expect(moved[0].status, equals('confirmed'));
      expect(moved[1].status, equals('preparing'));
    });
  });

  group('queue count', () {
    test('counts accepted orders that are due on the board', () {
      final now = at(0);
      final orders = <({String status, DateTime? scheduledFor})>[
        (status: 'confirmed', scheduledFor: null),
        (status: 'confirmed', scheduledFor: now.add(const Duration(minutes: 30))),
        (status: 'confirmed', scheduledFor: now.add(const Duration(hours: 5))),
        (status: 'preparing', scheduledFor: null),
        (status: 'new', scheduledFor: null),
      ];
      expect(kitchenQueueCount(orders, now), equals(2));
      expect(kitchenQueueCount(orders, now, leadMin: 10), equals(1));
      expect(kitchenQueueCount(orders, now, leadMin: 600), equals(3));
    });
  });

  group('scheduled text', () {
    test('reads as a weekday and a 12 hour time', () {
      final local = DateTime(2026, 11, 29, 19, 5);
      expect(scheduledText(local), equals('Sun 7:05 pm'));
      expect(scheduledText(DateTime(2026, 11, 30, 0, 0)), equals('Mon 12:00 am'));
    });
  });
}
