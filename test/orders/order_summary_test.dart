import 'package:ez_menu/features/orders/order_summary.dart';
import 'package:flutter_test/flutter_test.dart';

OrderSummary order(
  String no, {
  String status = 'new',
  String type = 'dine_in',
  String? name,
  String? phone,
  String? table,
  DateTime? placed,
  DateTime? scheduled,
  double total = 500,
  double paid = 0,
  double refunded = 0,
  String id = '',
}) =>
    OrderSummary(
      id: id.isEmpty ? 'id$no' : id,
      orderNo: no,
      orderType: type,
      status: status,
      customerName: name,
      customerPhone: phone,
      tableName: table,
      placedAt: placed,
      scheduledFor: scheduled,
      total: total,
      amountPaid: paid,
      amountRefunded: refunded,
    );

void main() {
  final t0 = DateTime(2026, 11, 26, 12, 0);

  group('OrderSummary.fromRow', () {
    test('reads columns and skips voided lines', () {
      final row = {
        'id': 'a1',
        'order_no': 1042,
        'order_type': 'delivery',
        'status': 'preparing',
        'customer_name': 'Rahim',
        'customer_phone': '01712345678',
        'delivery_area': 'Dhanmondi',
        'placed_at': '2026-11-26T06:00:00Z',
        'total': '760.50',
        'amount_paid': 100,
        'amount_refunded': 0,
        'order_items': [
          {'name_en': 'Beef burger', 'name_bn': 'বিফ বার্গার', 'quantity': 2, 'is_voided': false},
          {'name_en': 'Fries', 'quantity': 1, 'is_voided': true},
          {'name_bn': 'কোলা', 'quantity': 3},
        ],
      };
      final o = OrderSummary.fromRow(row);
      expect(o.orderNo, '1042');
      expect(o.orderNoValue, 1042);
      expect(o.total, 760.5);
      expect(o.lines.length, 2);
      expect(o.itemCount, 5);
      expect(o.lines.first.name, 'Beef burger');
      expect(o.lines.last.name, 'কোলা');
      expect(o.amountDue, closeTo(660.5, 0.001));
      expect(o.hasDue, isTrue);
      expect(o.deliveryArea, 'Dhanmondi');
    });

    test('tolerates missing fields', () {
      final o = OrderSummary.fromRow({'id': 'x', 'order_no': 7});
      expect(o.status, 'new');
      expect(o.orderType, 'takeaway');
      expect(o.lines, isEmpty);
      expect(o.currency, 'BDT');
    });

    test('select columns ask for the embedded order items', () {
      expect(OrderSummary.selectColumns, contains('order_items(name_en, name_bn, quantity, is_voided)'));
    });

    test('fromRecent builds a row from the stats list', () {
      final o = OrderSummary.fromRecent({
        'id': 'r1',
        'order_no': 1001,
        'order_type': 'dine_in',
        'status': 'served',
        'total': 300,
        'table_name': 'T4',
        'payment_status': 'unpaid',
      });
      expect(o.tableName, 'T4');
      expect(o.paymentStatus, 'unpaid');
      expect(o.lines, isEmpty);
    });
  });

  group('money due', () {
    test('never negative', () {
      expect(order('1', total: 500, paid: 600).amountDue, 0);
      expect(order('1', total: 500, paid: 600).hasDue, isFalse);
    });

    test('refunds add to what is due again', () {
      final o = order('1', total: 500, paid: 500, refunded: 200);
      expect(o.amountDue, 200);
    });

    test('rounding noise is not "due"', () {
      expect(order('1', total: 0.3, paid: 0.1 + 0.2).hasDue, isFalse);
    });
  });

  group('lanes', () {
    test('every live status has a lane, finished ones have none', () {
      for (final s in liveStatuses) {
        expect(laneOf(s), isNotNull, reason: s);
      }
      for (final s in finishedStatuses) {
        expect(laneOf(s), isNull, reason: s);
      }
    });

    test('lane mapping', () {
      expect(laneOf('new'), OrderLane.fresh);
      expect(laneOf('confirmed'), OrderLane.accepted);
      expect(laneOf('out_for_delivery'), OrderLane.onTheWay);
      expect(laneOf('served'), OrderLane.served);
      expect(laneOf('pending_payment'), OrderLane.awaitingPayment);
    });

    test('labels and empty texts exist for every lane', () {
      for (final lane in OrderLane.values) {
        expect(laneLabel(lane), isNotEmpty);
        expect(laneEmptyText(lane), isNotEmpty);
      }
    });

    test('groupByLane keeps every lane and sorts oldest first', () {
      final orders = [
        order('3', status: 'new', placed: t0.add(const Duration(minutes: 5))),
        order('1', status: 'new', placed: t0),
        order('2', status: 'preparing', placed: t0),
        order('9', status: 'completed', placed: t0),
      ];
      final grouped = groupByLane(orders);
      expect(grouped.keys.length, OrderLane.values.length);
      expect(grouped[OrderLane.fresh]!.map((o) => o.orderNo).toList(), ['1', '3']);
      expect(grouped[OrderLane.preparing]!.map((o) => o.orderNo).toList(), ['2']);
      expect(grouped[OrderLane.ready], isEmpty);
      expect(grouped.values.expand((e) => e).any((o) => o.orderNo == '9'), isFalse);
    });
  });

  group('sorting', () {
    test('oldest first uses the scheduled time when there is one', () {
      final a = order('1', placed: t0, scheduled: t0.add(const Duration(hours: 3)));
      final b = order('2', placed: t0.add(const Duration(minutes: 30)));
      expect(sortOldestFirst([a, b]).map((o) => o.orderNo).toList(), ['2', '1']);
    });

    test('same time falls back to the order number', () {
      final a = order('12', placed: t0);
      final b = order('11', placed: t0);
      expect(sortOldestFirst([a, b]).map((o) => o.orderNo).toList(), ['11', '12']);
    });

    test('orders without a time go last', () {
      final a = order('1');
      final b = order('2', placed: t0);
      expect(sortOldestFirst([a, b]).map((o) => o.orderNo).toList(), ['2', '1']);
      expect(sortNewestFirst([a, b]).map((o) => o.orderNo).toList(), ['2', '1']);
    });

    test('newest first for history', () {
      final a = order('1', placed: t0);
      final b = order('2', placed: t0.add(const Duration(hours: 1)));
      expect(sortNewestFirst([a, b]).map((o) => o.orderNo).toList(), ['2', '1']);
    });

    test('does not change the list it was given', () {
      final list = [order('2', placed: t0), order('1', placed: t0.subtract(const Duration(hours: 1)))];
      sortOldestFirst(list);
      expect(list.first.orderNo, '2');
    });
  });

  group('search and filters', () {
    final rahim = order('1042', name: 'Rahim Uddin', phone: '01712345678', table: 'T4');
    final karim = order('1043', name: 'Karim', phone: '01898765432', type: 'delivery');

    test('empty search matches everything', () {
      expect(matchesQuery(rahim, ''), isTrue);
      expect(matchesQuery(rahim, '   '), isTrue);
    });

    test('order number with or without hash', () {
      expect(matchesQuery(rahim, '1042'), isTrue);
      expect(matchesQuery(rahim, '#1042'), isTrue);
      expect(matchesQuery(rahim, '#1043'), isFalse);
    });

    test('part of the phone number, also in Bangla digits', () {
      expect(matchesQuery(rahim, '2345'), isTrue);
      expect(matchesQuery(rahim, '০১৭১২'), isTrue);
      expect(matchesQuery(karim, '01712'), isFalse);
    });

    test('name and table, any case', () {
      expect(matchesQuery(rahim, 'rahim'), isTrue);
      expect(matchesQuery(rahim, 'UDDIN'), isTrue);
      expect(matchesQuery(rahim, 't4'), isTrue);
      expect(matchesQuery(rahim, 'sultana'), isFalse);
    });

    test('applyFilter by type', () {
      final result = applyFilter([rahim, karim], const OrderFilter(type: 'delivery'));
      expect(result.map((o) => o.orderNo).toList(), ['1043']);
    });

    test('unpaid only hides paid and online-pending orders', () {
      final paid = order('1', total: 100, paid: 100);
      final due = order('2', total: 100);
      final waiting = order('3', total: 100, status: 'pending_payment');
      final result = applyFilter([paid, due, waiting], const OrderFilter(unpaidOnly: true));
      expect(result.map((o) => o.orderNo).toList(), ['2']);
    });

    test('filters combine', () {
      final result = applyFilter(
        [rahim, karim],
        const OrderFilter(type: 'dine_in', query: 'rahim'),
      );
      expect(result.length, 1);
      expect(applyFilter([rahim, karim], const OrderFilter(type: 'delivery', query: 'rahim')), isEmpty);
    });

    test('OrderFilter.copyWith can clear the type', () {
      const f = OrderFilter(type: 'delivery', unpaidOnly: true);
      expect(f.copyWith(type: null).type, isNull);
      expect(f.copyWith(unpaidOnly: false).type, 'delivery');
      expect(f.isActive, isTrue);
      expect(const OrderFilter().isActive, isFalse);
      expect(const OrderFilter(query: ' ').isActive, isFalse);
    });
  });

  group('alerts', () {
    test('attention counts only new orders', () {
      final orders = [
        order('1', status: 'new'),
        order('2', status: 'confirmed'),
        order('3', status: 'new'),
        order('4', status: 'pending_payment'),
      ];
      expect(attentionCount(orders), 2);
    });

    test('overdue after the alert time', () {
      final o = order('1', placed: t0);
      expect(isOverdue(o, t0.add(const Duration(minutes: 4)), 5), isFalse);
      expect(isOverdue(o, t0.add(const Duration(minutes: 5)), 5), isTrue);
      expect(isOverdue(order('2', status: 'confirmed', placed: t0), t0.add(const Duration(hours: 1)), 5), isFalse);
      expect(isOverdue(order('3'), t0, 5), isFalse);
    });

    test('overdueCount', () {
      final orders = [
        order('1', placed: t0),
        order('2', placed: t0.add(const Duration(minutes: 8))),
      ];
      expect(overdueCount(orders, t0.add(const Duration(minutes: 9)), 5), 1);
    });

    test('arrivals are new and auto-accepted orders not yet announced', () {
      final orders = [
        order('1', status: 'new'),
        order('2', status: 'confirmed'),
        order('3', status: 'preparing'),
        order('4', status: 'new'),
      ];
      final arrivals = detectArrivals(announced: {'id1'}, current: orders);
      expect(arrivals.map((o) => o.orderNo).toList(), ['2', '4']);
    });

    test('nothing to announce once all ids are known', () {
      final orders = [order('1'), order('2')];
      expect(detectArrivals(announced: {'id1', 'id2'}, current: orders), isEmpty);
    });

    test('isArrivalStatus', () {
      expect(isArrivalStatus('new'), isTrue);
      expect(isArrivalStatus('confirmed'), isTrue);
      expect(isArrivalStatus('served'), isFalse);
      expect(isArrivalStatus('pending_payment'), isFalse);
    });
  });

  group('history', () {
    final now = DateTime(2026, 11, 26, 15, 30);

    test('today', () {
      final b = historyBounds(HistoryRange.today, now);
      expect(b.from, DateTime(2026, 11, 26));
      expect(b.to, DateTime(2026, 11, 27));
    });

    test('yesterday ends where today starts', () {
      final b = historyBounds(HistoryRange.yesterday, now);
      expect(b.from, DateTime(2026, 11, 25));
      expect(b.to, DateTime(2026, 11, 26));
    });

    test('week covers seven calendar days including today', () {
      final b = historyBounds(HistoryRange.week, now);
      expect(b.from, DateTime(2026, 11, 20));
      expect(b.to, DateTime(2026, 11, 27));
    });

    test('month crosses month ends', () {
      final b = historyBounds(HistoryRange.month, DateTime(2026, 12, 5));
      expect(b.from, DateTime(2026, 11, 6));
      expect(b.to, DateTime(2026, 12, 6));
    });

    test('labels', () {
      for (final r in HistoryRange.values) {
        expect(historyRangeLabel(r), isNotEmpty);
      }
    });

    test('search filter for an order number or phone', () {
      expect(historySearchFilter('1042'), 'order_no.eq.1042,customer_phone.ilike.*1042*');
      expect(historySearchFilter('#1042'), 'order_no.eq.1042,customer_phone.ilike.*1042*');
      expect(historySearchFilter('০১৭১২'), 'order_no.eq.01712,customer_phone.ilike.*01712*');
    });

    test('long digit strings are phone searches only', () {
      expect(historySearchFilter('01712345678'), 'customer_phone.ilike.*01712345678*');
    });

    test('search filter for a name', () {
      expect(historySearchFilter('Rahim'), 'customer_name.ilike.*Rahim*,table_name.ilike.*Rahim*');
    });

    test('characters that would break the expression are removed', () {
      final f = historySearchFilter('a,b)(*%"\\c')!;
      expect(f.contains('('), isFalse);
      expect(f.contains(')'), isFalse);
      expect(f.contains('%'), isFalse);
      expect(f.contains('"'), isFalse);
      expect(f, 'customer_name.ilike.*a b c*,table_name.ilike.*a b c*');
    });

    test('empty search gives nothing', () {
      expect(historySearchFilter(''), isNull);
      expect(historySearchFilter('  #  '), isNull);
      expect(historySearchFilter('(),'), isNull);
    });
  });
}
