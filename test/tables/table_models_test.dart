import 'package:ez_menu/features/tables/table_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the table board reads floors, tables, sittings and requests', () {
    final board = TableBoard.tryParse({
      'floors': [
        {'id': 'f1', 'name_en': 'Ground', 'grid_cols': 10, 'grid_rows': 6, 'sort_order': 1},
        {'id': 'f2', 'name_bn': 'ছাদ'},
      ],
      'tables': [
        {
          'id': 't1',
          'name': 'T1',
          'capacity': 4,
          'floor_id': 'f1',
          'pos_x': 2,
          'pos_y': 1,
          'span_w': 2,
          'shape': 'wide',
          'status': 'bill_requested',
          'since': '2026-11-29T12:00:00Z',
          'session': {
            'id': 's1',
            'guests': 3,
            'waiter_name': 'Wasim',
            'order_count': 2,
            'ready_count': 1,
            'total': 850.5,
            'due': '400',
            'tables': ['T1', 'T2'],
          },
          'requests': [
            {'id': 'r1', 'kind': 'request_bill', 'status': 'open', 'created_at': '2026-11-29T12:30:00Z'},
          ],
        },
        {'id': 't2', 'name': 'T2'},
      ],
      'requests': [
        {'id': 'r1', 'kind': 'call_waiter', 'status': 'acknowledged', 'table_name': 'T9'},
      ],
    })!;
    expect(board.floors.map((f) => f.name).toList(), equals(['Ground', 'ছাদ']));
    expect(board.floors[0].gridCols, equals(10));
    expect(board.floors[1].gridCols, equals(12));
    final t = board.tables.first;
    expect([t.capacity, t.isPlaced, t.spanW, t.spanH, t.shape], equals([4, true, 2, 1, 'wide']));
    expect(t.status, equals(TableStatus.billRequested));
    expect(t.isOccupied, isTrue);
    expect(t.session!.guests, equals(3));
    expect(t.session!.due, equals(400));
    expect(t.session!.total, equals(850.5));
    expect(t.session!.isMerged, isTrue);
    expect(t.requests.single.isBill, isTrue);
    expect(board.tables[1].status, equals(TableStatus.available));
    expect(board.tables[1].session, isNull);
    expect(board.tables[1].isPlaced, isFalse);
    expect(board.requests.single.acknowledged, isTrue);
    expect(board.requests.single.tableName, equals('T9'));
  });

  test('an error reply is not a board', () {
    expect(TableBoard.tryParse({'error': 'not_allowed'}), isNull);
    expect(TableBoard.tryParse(null), isNull);
    expect(WaiterBoard.tryParse({'error': 'not_allowed'}), isNull);
    expect(SessionView.tryParse({'error': 'not_found'}), isNull);
    expect(SessionView.tryParse(<String, dynamic>{}), isNull);
    expect(WaiterRow.tryParseList({'error': 'not_allowed'}), isNull);
  });

  test('a sitting reads orders, dishes, money, payments and tables', () {
    final v = SessionView.tryParse({
      'session': {
        'id': 's1',
        'branch_id': 'b1',
        'status': 'open',
        'guests': 4,
        'table_name': 'T1',
        'waiter_name': 'Wasim',
        'bill_requested_at': '2026-11-29T12:40:00Z',
        'bill_requested_by': 'customer',
      },
      'tables': [
        {'id': 't1', 'name': 'T1', 'is_open': true},
        {'id': 't2', 'name': 'T2', 'is_open': false},
      ],
      'orders': [
        {
          'id': 'o1',
          'order_no': 'A-1',
          'status': 'preparing',
          'total': 850,
          'amount_paid': 100,
          'due': 750,
          'created_by_name': 'Wasim',
          'items': [
            {
              'id': 'i1',
              'name_en': 'Biryani',
              'quantity': 2,
              'unit_price': 350,
              'line_total': 700,
              'options': [
                {'group_name_en': 'Size', 'name_en': 'Large'},
                {'name_bn': 'বেশি'},
              ],
              'is_addition': true,
              'settled': true,
            },
          ],
        },
      ],
      'cancelled_count': 1,
      'money': {'total': 850, 'paid': 100, 'due': 750, 'currency': 'USD'},
      'payments': [
        {'id': 'p1', 'order_no': 'A-1', 'kind': 'payment', 'method': 'cash', 'amount': 100, 'received_by': 'Wasim'},
        {'id': 'p2', 'kind': 'refund', 'method': 'cash', 'amount': 20},
      ],
      'requests': [
        {'id': 'r1', 'kind': 'call_waiter'},
      ],
    })!;
    expect(v.session.isOpen, isTrue);
    expect(v.session.billRequestedBy, equals('customer'));
    expect(v.openTables.map((t) => t.name).toList(), equals(['T1']));
    final o = v.orders.single;
    expect([o.canAddItems, o.isReady, o.due, o.createdByName], equals([true, false, 750, 'Wasim']));
    final i = o.items.single;
    expect([i.name, i.quantity, i.lineTotal, i.isAddition, i.settled], equals(['Biryani', 2, 700, true, true]));
    expect(i.optionsText, equals(['Size: Large', 'বেশি']));
    expect(v.cancelledCount, equals(1));
    expect(v.money.currency, equals('USD'));
    expect(v.payments[1].isRefund, isTrue);
    expect(v.requests.single.kind, equals(RequestKind.callWaiter));
  });

  test('items can be added only while the kitchen has not finished', () {
    bool can(String status) => SessionOrder(id: 'o', orderNo: '1', status: status).canAddItems;
    expect([can('new'), can('confirmed'), can('preparing')], equals([true, true, true]));
    expect([can('ready'), can('served'), can('completed'), can('cancelled')], equals([false, false, false, false]));
  });

  test('the item quote reads the amount and how many orders it touches', () {
    final q = ItemsQuote.parse({
      'amount': 312.5,
      'parts': [
        {'order_id': 'a'},
        {'order_id': 'b'},
      ],
    });
    expect([q.amount, q.orderCount], equals([312.5, 2]));
    expect(ItemsQuote.parse(null).amount, equals(0));
  });

  test('the waiter board and performance rows', () {
    final b = WaiterBoard.tryParse({
      'me': 'u1',
      'my_table_ids': ['t1', 't2'],
      'ready': [
        {'order_id': 'o1', 'order_no': 'A-1', 'table_name': 'T1', 'item_count': 3, 'ready_at': '2026-11-29T12:00:00Z'},
      ],
      'requests': [
        {'id': 'r', 'kind': 'call_waiter', 'table_name': 'T2'},
      ],
      'bills': [
        {'session_id': 's1', 'table_name': 'T1', 'requested_by': 'customer'},
      ],
    })!;
    expect(b.myTableIds, equals(['t1', 't2']));
    expect(b.ready.single.itemCount, equals(3));
    expect(b.bills.single.requestedBy, equals('customer'));
    expect(b.requests.single.tableName, equals('T2'));

    final rows = WaiterRow.tryParseList({
      'rows': [
        {'user_id': 'u1', 'name': 'Wasim', 'role': 'waiter', 'orders_taken': 12, 'sales_taken': 9800.5, 'orders_served': 10, 'avg_serve_minutes': 3.5, 'tables': 7},
        {'user_id': 'u2'},
      ],
    })!;
    expect(rows[0].salesTaken, equals(9800.5));
    expect(rows[0].avgServeMinutes, equals(3.5));
    expect(rows[1].name, equals('Staff member'));
    expect(rows[1].avgServeMinutes, isNull);
  });

  test('status labels', () {
    expect(TableStatus.label(TableStatus.billRequested), equals('Bill requested'));
    expect(RequestKind.label(RequestKind.requestBill), equals('Bill requested'));
    expect(RequestKind.label(RequestKind.callWaiter), equals('Waiter called'));
    expect(TableStatus.all.length, equals(5));
  });
}
