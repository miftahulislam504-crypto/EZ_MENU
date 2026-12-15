import 'package:ez_menu/features/tables/table_logic.dart';
import 'package:ez_menu/features/tables/table_models.dart';
import 'package:flutter_test/flutter_test.dart';

TableInfo table(
  String id,
  String name, {
  String status = TableStatus.available,
  String? floor,
  int? x,
  int? y,
  int w = 1,
  int h = 1,
  int? capacity,
  SessionBrief? session,
  List<ServiceRequestInfo> requests = const [],
  DateTime? since,
  String? note,
  DateTime? reservedFor,
}) =>
    TableInfo(
      id: id,
      name: name,
      status: status,
      floorId: floor,
      posX: x,
      posY: y,
      spanW: w,
      spanH: h,
      capacity: capacity,
      session: session,
      requests: requests,
      since: since,
      manualNote: note,
      reservedFor: reservedFor,
    );

SessionOrder order(String id, {String status = 'confirmed', double due = 0, List<SessionItem> items = const []}) =>
    SessionOrder(id: id, orderNo: id, status: status, due: due, items: items);

SessionView view(List<SessionOrder> orders, {double due = 0, String status = 'open'}) => SessionView(
      session: SessionHeader(id: 's', status: status),
      orders: orders,
      money: SessionMoney(due: due),
    );

void main() {
  group('names', () {
    test('natural order puts T2 before T10', () {
      final names = ['T10', 'T2', 'T1', 'A3', 'T2a'];
      names.sort(naturalCompare);
      expect(names, equals(['A3', 'T1', 'T2', 'T2a', 'T10']));
      expect(naturalCompare('table 9', 'Table 10'), lessThan(0));
      expect(naturalCompare('x', 'x'), equals(0));
    });

    test('titles for one table or several', () {
      expect(tablesTitle(const <String>[]), equals('Table'));
      expect(tablesTitle(['4']), equals('Table 4'));
      expect(tablesTitle(['4', '5']), equals('Tables 4 and 5'));
      expect(tablesTitle(['4', '5', '6']), equals('Tables 4, 5 and 6'));
    });

    test('how long guests have been seated', () {
      final now = DateTime(2026, 11, 30, 13, 0);
      expect(seatedText(null, now), equals(''));
      expect(seatedText(now, now), equals('Seated just now'));
      expect(seatedText(now.subtract(const Duration(minutes: 45)), now), equals('Seated 45 min ago'));
      expect(seatedText(now.subtract(const Duration(minutes: 65)), now), equals('Seated 1 h 05 min ago'));
      expect(seatedText(now.add(const Duration(minutes: 5)), now), equals('Seated just now'));
    });
  });

  group('counts and filters', () {
    final tables = [
      table('1', 'T1', floor: 'f1'),
      table('2', 'T2', status: TableStatus.occupied, floor: 'f1', session: const SessionBrief(id: 's2', waiterName: 'Wasim')),
      table('3', 'T10', status: TableStatus.billRequested, floor: 'f2'),
      table('4', 'T4', status: TableStatus.cleaning),
      table('5', 'Patio 1', status: TableStatus.reserved, note: 'Rahman family'),
    ];

    test('counts every status', () {
      final c = countTables(tables);
      expect([c.available, c.occupied, c.billRequested, c.cleaning, c.reserved], equals([1, 1, 1, 1, 1]));
      expect(c.total, equals(5));
      expect(c.seated, equals(2));
      expect(c.of(TableStatus.cleaning), equals(1));
      expect(c.of('nope'), equals(0));
    });

    test('filters by floor, status, owner and search', () {
      List<String> ids(TableFilter f, {Set<String> mine = const {}}) =>
          filterTables(tables, f, myTableIds: mine).map((t) => t.id).toList();
      expect(ids(const TableFilter()), equals(['5', '1', '2', '4', '3']));
      expect(ids(const TableFilter(floorId: 'f1')), equals(['1', '2']));
      expect(ids(const TableFilter(floorId: TableFilter.noFloor)), equals(['5', '4']));
      expect(ids(const TableFilter(status: TableStatus.occupied)), equals(['2']));
      expect(ids(const TableFilter(mineOnly: true), mine: {'3', '1'}), equals(['1', '3']));
      expect(ids(const TableFilter(query: 'wasim')), equals(['2']));
      expect(ids(const TableFilter(query: 'RAHMAN')), equals(['5']));
      expect(ids(const TableFilter(query: 't1')), equals(['1', '3']));
    });

    test('a filter knows whether it narrows anything', () {
      expect(const TableFilter().isActive, isFalse);
      expect(const TableFilter(query: '  ').isActive, isFalse);
      expect(const TableFilter(floorId: 'f').isActive, isTrue);
      final f = const TableFilter(floorId: 'f', status: 'x').copyWith(floorId: null);
      expect(f.floorId, isNull);
      expect(f.status, equals('x'));
    });
  });

  group('my tables', () {
    test('assigned by default or seated with me', () {
      final tables = [
        TableInfo(id: '1', name: 'T1', assignedWaiterId: 'me'),
        TableInfo(id: '2', name: 'T2', session: const SessionBrief(id: 's', waiterId: 'me')),
        TableInfo(id: '3', name: 'T3', assignedWaiterId: 'other', session: const SessionBrief(id: 's3', waiterId: 'other')),
        const TableInfo(id: '4', name: 'T4'),
      ];
      expect(myTableIds(tables, 'me'), equals({'1', '2'}));
      expect(myTableIds(tables, null), isEmpty);
    });
  });

  group('attention', () {
    final now = DateTime.utc(2026, 11, 29, 12);
    final req = ServiceRequestInfo(id: 'r', kind: RequestKind.callWaiter, createdAt: now.subtract(const Duration(minutes: 5)));
    final older = ServiceRequestInfo(id: 'r2', kind: RequestKind.callWaiter, createdAt: now.subtract(const Duration(minutes: 9)));

    test('a request, a bill or a ready dish needs someone', () {
      expect(needsAttention(table('1', 'T1')), isFalse);
      expect(needsAttention(table('1', 'T1', requests: [req])), isTrue);
      expect(needsAttention(table('1', 'T1', status: TableStatus.billRequested)), isTrue);
      expect(needsAttention(table('1', 'T1', status: TableStatus.occupied, session: const SessionBrief(id: 's', readyCount: 1))), isTrue);
      expect(needsAttention(table('1', 'T1', status: TableStatus.occupied, session: const SessionBrief(id: 's'))), isFalse);
    });

    test('the oldest call comes first', () {
      final board = TableBoard(tables: [
        table('1', 'T1', requests: [req]),
        table('2', 'T2', requests: [older]),
        table('3', 'T3'),
      ]);
      expect(tablesAttention(board), equals(2));
      expect(attentionList(board.tables).map((t) => t.id).toList(), equals(['2', '1']));
    });
  });

  group('attention rows', () {
    final now = DateTime.utc(2026, 11, 29, 12);
    test('one row per call, bill and ready order, oldest first', () {
      final rows = attentionRows([
        table('1', 'T1', requests: [
          ServiceRequestInfo(id: 'r1', kind: RequestKind.callWaiter, createdAt: now.subtract(const Duration(minutes: 3))),
        ]),
        table('2', 'T2',
            status: TableStatus.billRequested,
            session: SessionBrief(id: 's2', billRequestedAt: now.subtract(const Duration(minutes: 8)))),
        table('3', 'T3',
            status: TableStatus.occupied, session: const SessionBrief(id: 's3', readyCount: 2)),
        table('4', 'T4'),
        table('5', 'T5',
            status: TableStatus.billRequested,
            session: SessionBrief(id: 's5'),
            requests: [
              ServiceRequestInfo(id: 'r5', kind: RequestKind.requestBill, createdAt: now.subtract(const Duration(minutes: 1))),
            ]),
      ]);
      expect(rows.map((r) => r.tableName).toList(), equals(['T2', 'T1', 'T5', 'T3']));
      expect(rows[0].kind, equals(AttentionKind.bill));
      expect(rows[0].isRequest, isFalse);
      expect(rows[1].kind, equals(AttentionKind.call));
      expect(rows[1].requestId, equals('r1'));
      expect(rows[2].label, equals('Bill requested'));
      expect(rows[3].label, equals('2 orders ready to serve'));
      expect(rows[3].kind, equals(AttentionKind.ready));
    });

    test('a bill request is not listed twice', () {
      final rows = attentionRows([
        table('1', 'T1',
            status: TableStatus.billRequested,
            session: const SessionBrief(id: 's'),
            requests: [const ServiceRequestInfo(id: 'r', kind: RequestKind.requestBill)]),
      ]);
      expect(rows.length, equals(1));
      expect(rows.single.isRequest, isTrue);
    });
  });

  group('subtitle', () {
    final now = DateTime.utc(2026, 11, 29, 12);
    test('seated tables show guests and time', () {
      final t = table('1', 'T1',
          status: TableStatus.occupied,
          since: now.subtract(const Duration(minutes: 42)),
          session: const SessionBrief(id: 's', guests: 3));
      expect(tableSubtitle(t, now), equals('3 guests - 42 min'));
      expect(tableSubtitle(table('1', 'T1', status: TableStatus.occupied, session: const SessionBrief(id: 's', guests: 1), since: now), now),
          equals('1 guest - Just now'));
    });

    test('other states', () {
      expect(tableSubtitle(table('1', 'T1', capacity: 4), now), equals('4 seats'));
      expect(tableSubtitle(table('1', 'T1', capacity: 1), now), equals('1 seat'));
      expect(tableSubtitle(table('1', 'T1'), now), isEmpty);
      expect(tableSubtitle(table('1', 'T1', status: TableStatus.cleaning), now), equals('Being cleaned'));
      expect(tableSubtitle(table('1', 'T1', status: TableStatus.reserved), now), equals('Held'));
      expect(tableSubtitle(table('1', 'T1', status: TableStatus.reserved, note: 'Rahman'), now), equals('Rahman'));
      expect(
        tableSubtitle(table('1', 'T1', status: TableStatus.reserved, note: 'Rahman', reservedFor: DateTime(2026, 11, 29, 19, 30)), now),
        equals('Sun 7:30 pm - Rahman'),
      );
    });
  });

  group('moving and merging', () {
    final tables = [
      table('1', 'T1'),
      table('2', 'T2', status: TableStatus.occupied),
      table('3', 'T3', status: TableStatus.cleaning),
      table('4', 'T4', status: TableStatus.reserved),
      table('5', 'T5', status: TableStatus.billRequested),
      table('6', 'T6'),
    ];

    test('guests move only to free tables', () {
      expect(transferTargets(tables).map((t) => t.id).toList(), equals(['1', '6']));
      expect(transferTargets(tables, exclude: ['1']).map((t) => t.id).toList(), equals(['6']));
    });

    test('merging allows free tables and tables with their own bill', () {
      expect(mergeTargets(tables, exclude: ['2']).map((t) => t.id).toList(), equals(['1', '5', '6']));
    });
  });

  group('the bill', () {
    SessionItem item(String id, {bool settled = false}) => SessionItem(id: id, settled: settled);

    test('only orders with something due can be paid', () {
      final v = view([
        order('a', due: 100, items: [item('1'), item('2', settled: true)]),
        order('b', due: 0, items: [item('3')]),
        order('c', status: 'completed', due: 50, items: [item('4')]),
        order('d', status: 'pending_payment', due: 50, items: [item('5')]),
      ], due: 100);
      expect(ordersWithDue(v).map((o) => o.id).toList(), equals(['a']));
      expect(payableItems(v).map((i) => i.id).toList(), equals(['1']));
    });

    test('the table can be cleared when every order is finished', () {
      expect(closeBlocker(view([order('a', status: 'completed'), order('b', status: 'cancelled')])), isNull);
      expect(closeBlocker(view(const [])), isNull);
      expect(closeBlocker(view([order('a', status: 'preparing')])), equals('1 order is still open. Finish or cancel it first.'));
      expect(closeBlocker(view([order('a'), order('b', status: 'ready')])), equals('2 orders are still open. Finish or cancel them first.'));
    });

    test('payment needs an open sitting and something due', () {
      expect(canTakePayment(view(const [], due: 10)), isTrue);
      expect(canTakePayment(view(const [], due: 0)), isFalse);
      expect(canTakePayment(view(const [], due: 10, status: 'closed')), isFalse);
    });

    test('equal shares add up to the total to the paisa', () {
      expect(equalShares(850, 2), equals([425, 425]));
      expect(equalShares(850, 3), equals([283.34, 283.33, 283.33]));
      expect(equalShares(100, 3), equals([33.34, 33.33, 33.33]));
      expect(equalShares(0.05, 3), equals([0.02, 0.02, 0.01]));
      expect(equalShares(100, 1), equals([100]));
      expect(equalShares(100, 0), isEmpty);
      for (final total in [1.0, 99.99, 1234.56, 850.0, 7.01]) {
        for (var n = 1; n <= 9; n++) {
          final sum = equalShares(total, n).fold<double>(0, (a, b) => a + b);
          expect((sum - total).abs() < 0.0049, isTrue, reason: '$total / $n');
        }
      }
    });
  });

  group('holding a table', () {
    test('a time later today stays today, an earlier one means tomorrow', () {
      final now = DateTime(2026, 11, 29, 18, 0);
      expect(nextClockTime(19, 30, now), equals(DateTime(2026, 11, 29, 19, 30)));
      expect(nextClockTime(12, 0, now), equals(DateTime(2026, 11, 30, 12, 0)));
      expect(nextClockTime(18, 0, now), equals(DateTime(2026, 11, 30, 18, 0)));
    });
  });

  group('floor plan', () {
    const floor = FloorInfo(id: 'f1', gridCols: 6, gridRows: 4);

    test('a floor cannot shrink below its tables', () {
      final tables = [
        table('a', 'T1', floor: 'f1', x: 0, y: 0),
        table('b', 'T2', floor: 'f1', x: 7, y: 2, w: 2),
        table('c', 'T3', floor: 'other', x: 20, y: 20),
        table('d', 'T4'),
      ];
      final size = floorMinSize(tables, 'f1');
      expect(size.cols, equals(9));
      expect(size.rows, equals(3));
      final empty = floorMinSize(const <TableInfo>[], 'f1');
      expect(empty.cols, equals(4));
      expect(empty.rows, equals(3));
    });

    test('a placement must lie inside the grid', () {
      expect(fitsOnFloor(floor, const Placement(floorId: 'f1', x: 0, y: 0)), isTrue);
      expect(fitsOnFloor(floor, const Placement(floorId: 'f1', x: 5, y: 3)), isTrue);
      expect(fitsOnFloor(floor, const Placement(floorId: 'f1', x: 6, y: 0)), isFalse);
      expect(fitsOnFloor(floor, const Placement(floorId: 'f1', x: 5, y: 0, w: 2)), isFalse);
      expect(fitsOnFloor(floor, const Placement(floorId: 'f1', x: 0, y: 3, h: 2)), isFalse);
      expect(fitsOnFloor(floor, const Placement(floorId: 'f1', x: -1, y: 0)), isFalse);
      expect(fitsOnFloor(floor, const Placement()), isFalse);
    });

    test('tables on the same floor may not overlap', () {
      final all = {
        'a': const Placement(floorId: 'f1', x: 0, y: 0, w: 2, h: 2),
        'b': const Placement(floorId: 'f1', x: 3, y: 0),
        'c': const Placement(floorId: 'f2', x: 0, y: 0),
        'd': const Placement(w: 1, h: 1),
      };
      expect(overlapWith(all, 'z', const Placement(floorId: 'f1', x: 1, y: 1)), equals('a'));
      expect(overlapWith(all, 'z', const Placement(floorId: 'f1', x: 2, y: 0)), isNull);
      expect(overlapWith(all, 'a', const Placement(floorId: 'f1', x: 1, y: 1)), isNull);
      expect(overlapWith(all, 'z', const Placement(floorId: 'f2', x: 1, y: 1)), isNull);
      expect(overlapWith(all, 'z', const Placement(floorId: 'f2', x: 0, y: 0)), equals('c'));
      expect(canPlace(all, floor, 'z', const Placement(floorId: 'f1', x: 4, y: 3)), isTrue);
      expect(canPlace(all, floor, 'z', const Placement(floorId: 'f1', x: 3, y: 0)), isFalse);
      expect(canPlace(all, floor, 'z', const Placement(floorId: 'f1', x: 6, y: 3)), isFalse);
    });

    test('the first free cell skips what is taken', () {
      final all = {
        'a': const Placement(floorId: 'f1', x: 0, y: 0, w: 2, h: 1),
        'b': const Placement(floorId: 'f1', x: 2, y: 0),
      };
      expect(firstFreeCell(all, floor), equals((x: 3, y: 0)));
      expect(firstFreeCell(all, floor, w: 2), equals((x: 3, y: 0)));
      expect(firstFreeCell(all, floor, h: 4), equals((x: 3, y: 0)));
      expect(firstFreeCell(all, floor, ignore: 'a'), equals((x: 0, y: 0)));
      final full = {
        for (var i = 0; i < 24; i++) 't$i': Placement(floorId: 'f1', x: i % 6, y: i ~/ 6),
      };
      expect(firstFreeCell(full, floor), isNull);
    });

    test('the saved payload has one entry per table', () {
      final payload = layoutPayload({
        'a': const Placement(floorId: 'f1', x: 1, y: 2, w: 2, h: 1, shape: 'wide'),
        'b': const Placement(),
      });
      expect(payload.length, equals(2));
      expect(payload[0], equals({'table_id': 'a', 'floor_id': 'f1', 'pos_x': 1, 'pos_y': 2, 'span_w': 2, 'span_h': 1, 'shape': 'wide'}));
      expect(payload[1]['pos_x'], isNull);
      expect(payload[1]['floor_id'], isNull);
    });

    test('changes are found against what is saved', () {
      final saved = {
        'a': const Placement(floorId: 'f1', x: 0, y: 0),
        'b': const Placement(),
      };
      final edited = {
        'a': const Placement(floorId: 'f1', x: 0, y: 0),
        'b': const Placement(floorId: 'f1', x: 1, y: 1),
      };
      expect(changedPlacements(saved, edited), equals({'b'}));
      expect(changedPlacements(saved, saved), isEmpty);
    });

    test('a table read from the board becomes a placement', () {
      final p = placementOf(table('1', 'T1', floor: 'f1', x: 2, y: 1, w: 2, h: 2));
      expect([p.floorId, p.x, p.y, p.w, p.h, p.isPlaced], equals(['f1', 2, 1, 2, 2, true]));
      expect(placementOf(table('1', 'T1', floor: 'f1')).isPlaced, isFalse);
      expect(placementOf(table('1', 'T1', x: 1, y: 1)).isPlaced, isFalse);
      expect(placementsOf([table('1', 'T1'), table('2', 'T2')]).length, equals(2));
    });

    test('shapes set a sensible size', () {
      expect(withShape(const Placement(), 'wide').w, equals(2));
      expect(withShape(const Placement(w: 3, h: 2), 'wide').h, equals(1));
      expect(withShape(const Placement(w: 3, h: 2), 'round').w, equals(3));
      expect(withShape(const Placement(w: 3, h: 2), 'round').h, equals(3));
      expect(withShape(const Placement(), 'round').w, equals(1));
      expect(const Placement(floorId: 'f', x: 1, y: 1).removed().isPlaced, isFalse);
    });
  });
}
