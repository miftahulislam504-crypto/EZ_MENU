import 'package:ez_menu/features/stock/stock_logic.dart';
import 'package:ez_menu/features/stock/stock_models.dart';
import 'package:flutter_test/flutter_test.dart';

StockRow row(
  String name,
  String state, {
  String cat = 'c1',
  String? sku,
  double? quantity,
  double? low,
  bool closed = false,
  bool soldOut = false,
  String? source,
}) =>
    StockRow(
      id: name.toLowerCase(),
      name: name,
      sku: sku,
      categoryId: cat,
      categoryName: cat == 'c1' ? 'Cups' : 'Cold',
      state: state,
      quantity: quantity,
      lowLevel: low,
      closedByStock: closed,
      soldOut: soldOut,
      source: source,
    );

void main() {
  final rows = [
    row('Latte', 'ok', quantity: 20),
    row('Mocha', 'out', closed: true, quantity: 0, soldOut: true),
    row('Cola', 'low', cat: 'c2', sku: 'COLA', quantity: 3, low: 5),
    row('Tea', 'untracked', cat: 'c2'),
    row('Water', 'out', cat: 'c2', quantity: 0),
  ];

  List<String> names(List<StockRow> list) => [for (final r in list) r.name];

  group('state', () {
    test('labels and tones', () {
      expect(stockStateLabel('ok'), 'In stock');
      expect(stockStateLabel('low'), 'Running low');
      expect(stockStateLabel('out'), 'Out of stock');
      expect(stockStateLabel('untracked'), 'Not counted');
      expect(stockStateTone('ok'), 'success');
      expect(stockStateTone('low'), 'warning');
      expect(stockStateTone('out'), 'danger');
      expect(stockStateTone('untracked'), 'neutral');
    });

    test('the state of a count follows the database', () {
      expect(stockStateFor(null, null), 'untracked');
      expect(stockStateFor(null, 5), 'untracked');
      expect(stockStateFor(0, 5), 'out');
      expect(stockStateFor(-2, null), 'out');
      expect(stockStateFor(5, 5), 'low');
      expect(stockStateFor(4.5, 5), 'low');
      expect(stockStateFor(6, 5), 'ok');
      expect(stockStateFor(3, null), 'ok');
    });

    test('urgency puts out first', () {
      expect(stockUrgency('out') < stockUrgency('low'), isTrue);
      expect(stockUrgency('low') < stockUrgency('ok'), isTrue);
      expect(stockUrgency('ok') < stockUrgency('untracked'), isTrue);
    });
  });

  group('numbers', () {
    test('formatQuantity', () {
      expect(formatQuantity(null), 'Not counted');
      expect(formatQuantity(0), '0');
      expect(formatQuantity(12), '12');
      expect(formatQuantity(12.5), '12.5');
      expect(formatQuantity(12.05), '12.05');
      expect(formatQuantity(0.5), '0.5');
      expect(formatQuantity(1250), '1,250');
      expect(formatQuantity(1234567), '1,234,567');
      expect(formatQuantity(1000.5), '1,000.5');
      expect(formatQuantity(-3), '-3');
      expect(formatQuantity(-0.0001), '0');
    });

    test('parseCount', () {
      expect(parseCount(''), isNull);
      expect(parseCount('   '), isNull);
      expect(parseCount('12'), 12.0);
      expect(parseCount(' 12.5 '), 12.5);
      expect(parseCount('1,250'), 1250.0);
      expect(parseCount('abc'), isNull);
    });

    test('a count', () {
      expect(validateCount(''), isNull);
      expect(validateCount(null), isNull);
      expect(validateCount('0'), isNull);
      expect(validateCount('12.5'), isNull);
      expect(validateCount('1,250'), isNull);
      expect(validateCount('99999999'), isNull);
      expect(validateCount('abc'), 'Enter a number, for example 12.');
      expect(validateCount('1.2.3'), 'Enter a number, for example 12.');
      expect(validateCount('-1'), 'A count cannot be below zero.');
      expect(validateCount('100000000'), 'That number is too large.');
      expect(validateCount('NaN'), 'Enter a number, for example 12.');
      expect(validateCount('Infinity'), 'Enter a number, for example 12.');
    });

    test('a low level', () {
      expect(validateLowLevel(''), isNull);
      expect(validateLowLevel('5'), isNull);
      expect(validateLowLevel('0'), isNull);
      expect(validateLowLevel('x'), 'Enter a number, for example 5.');
      expect(validateLowLevel('-1'), 'The low level cannot be below zero.');
      expect(validateLowLevel('100000000'), 'That number is too large.');
    });
  });

  group('lists', () {
    test('all dishes, most urgent first and the original order inside a state', () {
      expect(names(filterStock(rows)), ['Mocha', 'Water', 'Cola', 'Latte', 'Tea']);
    });

    test('filters', () {
      expect(names(filterStock(rows, filter: 'attention')), ['Mocha', 'Water', 'Cola']);
      expect(names(filterStock(rows, filter: 'out')), ['Mocha', 'Water']);
      expect(names(filterStock(rows, filter: 'untracked')), ['Tea']);
      expect(names(filterStock(rows, filter: 'closed')), ['Mocha']);
      expect(names(filterStock(rows, filter: 'something else')), ['Mocha', 'Water', 'Cola', 'Latte', 'Tea']);
    });

    test('search looks at the name, the SKU and the category', () {
      expect(names(filterStock(rows, query: 'cola')), ['Cola']);
      expect(names(filterStock(rows, query: ' COLA ')), ['Cola']);
      expect(names(filterStock(rows, query: 'cold')), ['Water', 'Cola', 'Tea']);
      expect(filterStock(rows, query: 'nothing'), isEmpty);
    });

    test('category and filter together', () {
      expect(names(filterStock(rows, categoryId: 'c2')), ['Water', 'Cola', 'Tea']);
      expect(names(filterStock(rows, categoryId: 'c1', filter: 'attention')), ['Mocha']);
      expect(filterStock(rows, categoryId: 'c9'), isEmpty);
    });

    test('the filter list starts with all', () {
      expect([for (final f in stockFilters) f.$1], ['all', 'attention', 'out', 'untracked', 'closed']);
    });

    test('summary', () {
      final s = summarizeStock(rows);
      expect([s.ok, s.low, s.out, s.untracked, s.closedByStock, s.counted, s.total], [1, 1, 2, 1, 1, 4, 5]);
      final empty = summarizeStock(const []);
      expect([empty.total, empty.counted], [0, 0]);
    });
  });

  group('wording', () {
    test('who owns the stock', () {
      expect(stockOwnerNote(null), isNull);
      expect(
        stockOwnerNote(const StockOwner(connectionId: 'c', name: 'Cafe POS', provider: 'ez_pos')),
        'Stock is owned by Cafe POS. A count you type here is replaced at its next update, so use the other system to change counts.',
      );
    });

    test('the line under a dish', () {
      expect(stockLine(row('A', 'low', quantity: 12, low: 5)), '12 left, low at 5');
      expect(stockLine(row('A', 'ok', quantity: 12)), '12 left');
      expect(stockLine(row('A', 'untracked')), 'Not counted');
      expect(stockLine(row('A', 'untracked', low: 5)), 'Not counted. Low level 5');
      expect(stockLine(row('A', 'ok', quantity: 1250.5)), '1,250.5 left');
    });

    test('why a dish is closed or open', () {
      expect(stockClosedNote(row('A', 'out', closed: true, soldOut: true)), 'Closed automatically because the count reached zero. It reopens when the count is above zero.');
      expect(stockClosedNote(row('A', 'out')), 'The count is zero but the dish stays on sale, because it is not closed automatically.');
      expect(stockClosedNote(row('A', 'out', soldOut: true)), 'Sold out, closed by your staff. It stays closed until they reopen it.');
      expect(stockClosedNote(row('A', 'ok')), isNull);
      expect(stockClosedNote(row('A', 'low')), isNull);
    });

    test('what a count did', () {
      expect(countToast(const StockCountResult(state: 'ok')), 'Count saved');
      expect(countToast(const StockCountResult(state: 'out', action: 'closed')), 'Count saved. The dish was closed because stock reached zero');
      expect(countToast(const StockCountResult(state: 'ok', action: 'reopened')), 'Count saved. The dish was reopened');
      expect(countToast(const StockCountResult()), 'Dish is no longer counted');
      expect(
        countToast(const StockCountResult(state: 'out', action: 'closed', externalOwner: true)),
        'Count saved. The dish was closed because stock reached zero. The other system replaces this count at its next update',
      );
    });

    test('where a count came from', () {
      expect(stockSourceText(row('A', 'ok', source: 'integration')), 'Counted by the other system');
      expect(stockSourceText(row('A', 'ok', source: 'manual')), 'Counted by hand');
      expect(stockSourceText(row('A', 'untracked')), 'No count yet');
    });
  });
}
