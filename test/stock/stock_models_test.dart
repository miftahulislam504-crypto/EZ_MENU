import 'package:ez_menu/features/stock/stock_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('errors', () {
    test('codes and sentences', () {
      expect(stockErrorCode({'error': 'not_allowed'}), 'not_allowed');
      expect(stockErrorCode({'items': []}), isNull);
      expect(stockErrorCode(null), isNull);
      expect(stockErrorText('not_allowed'), contains('permission'));
      expect(stockErrorText('x'), 'Something went wrong. Try again.');
    });
  });

  group('StockBoard', () {
    test('dishes, the owner and the right to edit are read', () {
      final board = StockBoard.tryParse({
        'stock_owner': {'connection_id': 'c1', 'name': 'Cafe POS', 'provider': 'ez_pos'},
        'can_edit': true,
        'items': [
          {
            'id': 'i1',
            'name_en': 'Latte',
            'sku': 'LAT',
            'category_id': 'k1',
            'category_name_en': 'Cups',
            'quantity': 12,
            'low_level': '5',
            'status': 'ok',
            'closed_by_stock': false,
            'source': 'integration',
            'updated_at': '2026-12-10T10:00:00Z',
            'sold_out': false,
          },
          {'id': 'i2', 'name_bn': 'চা', 'quantity': 0, 'status': 'out', 'closed_by_stock': true, 'sold_out': true},
          {'id': 'i3', 'name_en': 'Tea', 'quantity': null, 'status': 'untracked'},
          {'name_en': 'No id'},
        ],
      })!;
      expect(board.canEdit, isTrue);
      expect([board.owner!.connectionId, board.owner!.name, board.owner!.provider], ['c1', 'Cafe POS', 'ez_pos']);
      expect(board.items.length, 3);
      final a = board.items[0];
      expect([a.name, a.sku, a.categoryName, a.quantity, a.lowLevel, a.state, a.closedByStock, a.source, a.soldOut, a.counted], ['Latte', 'LAT', 'Cups', 12.0, 5.0, 'ok', false, 'integration', false, true]);
      expect(a.updatedAt, DateTime.utc(2026, 12, 10, 10));
      final b = board.items[1];
      expect([b.name, b.quantity, b.state, b.closedByStock, b.soldOut], ['চা', 0.0, 'out', true, true]);
      final c = board.items[2];
      expect([c.quantity, c.counted, c.state, c.closedByStock, c.soldOut], [null, false, 'untracked', false, false]);
    });

    test('without an owner or edit right', () {
      final board = StockBoard.tryParse({'stock_owner': null, 'items': []})!;
      expect(board.owner, isNull);
      expect(board.canEdit, isFalse);
      expect(board.items, isEmpty);
    });

    test('an error answer is not a board', () {
      expect(StockBoard.tryParse({'error': 'not_allowed'}), isNull);
      expect(StockBoard.tryParse(null), isNull);
      expect(StockBoard.tryParse('x'), isNull);
    });

    test('an owner without an id is ignored', () {
      expect(StockOwner.tryParse({'name': 'x'}), isNull);
      expect(StockOwner.tryParse(null), isNull);
      expect(StockOwner.tryParse({'connection_id': 'c'})!.name, 'the other system');
    });
  });

  group('StockCountResult', () {
    test('what set_stock_level answers', () {
      final r = StockCountResult.tryParse({'ok': true, 'status': 'out', 'action': 'closed', 'external_owner': true});
      expect([r.state, r.action, r.externalOwner], ['out', 'closed', true]);
      final empty = StockCountResult.tryParse(null);
      expect([empty.state, empty.action, empty.externalOwner], ['untracked', 'none', false]);
    });
  });
}
