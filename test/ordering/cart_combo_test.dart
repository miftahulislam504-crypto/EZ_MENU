import 'package:ez_menu/features/ordering/cart_logic.dart';
import 'package:ez_menu/features/ordering/growth_models.dart';
import 'package:flutter_test/flutter_test.dart';

CartLine combo(String comboId, List<ComboPick> picks, {int quantity = 1, String? note, double price = 300}) => CartLine(
      id: '',
      itemId: comboId,
      quantity: quantity,
      note: note,
      nameEn: 'Burger set',
      nameBn: 'বার্গার সেট',
      unitPrice: price,
      comboId: comboId,
      picks: picks,
    );

CartLine dish(String itemId, {int quantity = 1}) => CartLine(id: '', itemId: itemId, quantity: quantity, unitPrice: 100);

const mainI1 = ComboPick(slotId: 's1', itemId: 'i1');
const mainI2 = ComboPick(slotId: 's1', itemId: 'i2');
const sideI3 = ComboPick(slotId: 's2', itemId: 'i3');

void main() {
  group('combo lines in the cart', () {
    test('the server shape has the combo id, picks and no dish id', () {
      final line = combo('c1', [mainI1, sideI3], quantity: 2, note: ' no onion ');
      expect(line.toRpc(), {
        'combo_id': 'c1',
        'quantity': 2,
        'picks': [
          {'slot_id': 's1', 'item_id': 'i1'},
          {'slot_id': 's2', 'item_id': 'i3'},
        ],
        'note': 'no onion',
      });
      expect(line.isCombo, isTrue);
    });

    test('a dish line keeps the old shape', () {
      expect(dish('i1', quantity: 3).toRpc(), {'item_id': 'i1', 'quantity': 3, 'option_ids': <String>[]});
      expect(dish('i1').isCombo, isFalse);
    });

    test('the same combo with the same picks merges, in any pick order', () {
      var r = cartAdd(const <CartLine>[], combo('c1', [mainI1, sideI3]));
      expect(r.status, CartAddStatus.added);
      r = cartAdd(r.lines, combo('c1', [sideI3, mainI1]));
      expect(r.status, CartAddStatus.merged);
      expect(r.lines, hasLength(1));
      expect(r.lines.single.quantity, 2);
      expect(r.lines.single.comboId, 'c1');
      expect(r.lines.single.picks, hasLength(2));
    });

    test('different picks make a different line', () {
      var r = cartAdd(const <CartLine>[], combo('c1', [mainI1]));
      r = cartAdd(r.lines, combo('c1', [mainI2]));
      expect(r.lines, hasLength(2));
    });

    test('a combo and a dish with the same id do not merge', () {
      var r = cartAdd(const <CartLine>[], dish('c1'));
      r = cartAdd(r.lines, combo('c1', [mainI1]));
      expect(r.lines, hasLength(2));
    });

    test('changing the quantity keeps the combo fields', () {
      final r = cartAdd(const <CartLine>[], combo('c1', [mainI1]));
      final next = cartSetQuantity(r.lines, r.lines.single.id, 4);
      expect(next.single.quantity, 4);
      expect(next.single.comboId, 'c1');
      expect(next.single.picks, [mainI1]);
    });

    test('a note change keeps the combo fields and merges twins', () {
      var r = cartAdd(const <CartLine>[], combo('c1', [mainI1]));
      r = cartAdd(r.lines, combo('c1', [mainI1], note: 'spicy'));
      expect(r.lines, hasLength(2));
      final plain = r.lines.firstWhere((l) => l.note == null);
      final merged = cartSetNote(r.lines, plain.id, 'spicy');
      expect(merged, hasLength(1));
      expect(merged.single.quantity, 2);
      expect(merged.single.isCombo, isTrue);
    });

    test('a saved cart with combos is read back', () {
      var r = cartAdd(const <CartLine>[], dish('i9', quantity: 2));
      r = cartAdd(r.lines, combo('c1', [mainI1, sideI3], quantity: 2));
      final back = decodeCart(encodeCart(r.lines));
      expect(back, hasLength(2));
      final c = back.firstWhere((l) => l.isCombo);
      expect(c.comboId, 'c1');
      expect(c.picks, [mainI1, sideI3]);
      expect(c.quantity, 2);
      expect(c.toRpc()['combo_id'], 'c1');
      expect(back.firstWhere((l) => !l.isCombo).itemId, 'i9');
    });

    test('a saved cart from Phase 3 still loads', () {
      const old = '{"v":1,"lines":[{"id":"x","item_id":"i1","quantity":2,"option_ids":["o1"],"note":null,"unit_price":120}]}';
      final lines = decodeCart(old);
      expect(lines, hasLength(1));
      expect(lines.single.isCombo, isFalse);
      expect(lines.single.optionIds, ['o1']);
    });

    test('a saved combo line with damaged picks is kept without the bad picks', () {
      const text = '{"v":1,"lines":[{"item_id":"c1","combo_id":"c1","quantity":1,"picks":[{"slot_id":"s1"},"x",{"slot_id":"s1","item_id":"i1"}]}]}';
      final lines = decodeCart(text);
      expect(lines.single.picks, [mainI1]);
    });

    test('count and estimate include combo lines', () {
      var r = cartAdd(const <CartLine>[], combo('c1', [mainI1], quantity: 2, price: 300));
      r = cartAdd(r.lines, dish('i1', quantity: 1));
      expect(cartCount(r.lines), 3);
      expect(cartEstimate(r.lines), 700);
    });
  });
}
