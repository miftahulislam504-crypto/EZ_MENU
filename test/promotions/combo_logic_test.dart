import 'package:ez_menu/features/promotions/combo_logic.dart';
import 'package:ez_menu/features/promotions/combo_models.dart';
import 'package:flutter_test/flutter_test.dart';

ComboDraft good() => ComboDraft()
  ..nameEn = 'Burger combo'
  ..price = '450'
  ..slots = [
    ComboSlotDraft(nameEn: 'Choose a burger', items: [ComboItemDraft(itemId: 'b1'), ComboItemDraft(itemId: 'b2')]),
    ComboSlotDraft(nameEn: 'Choose a drink', items: [ComboItemDraft(itemId: 'd1')]),
  ];

void main() {
  group('validateCombo', () {
    test('a complete combo passes', () => expect(validateCombo(good()), isNull));

    test('needs a name and a price', () {
      expect(validateCombo(good()..nameEn = ''), isNotNull);
      expect(validateCombo(good()..price = ''), isNotNull);
      expect(validateCombo(good()..price = '-5'), isNotNull);
    });

    test('needs a choice with dishes', () {
      expect(validateCombo(good()..slots = []), isNotNull);
      expect(validateCombo(good()..slots = [ComboSlotDraft(nameEn: 'Empty')]), isNotNull);
    });

    test('a choice needs a name', () {
      final d = good();
      d.slots.first.nameEn = '';
      expect(validateCombo(d), isNotNull);
    });

    test('min and max picks must make sense', () {
      final d = good();
      d.slots.first.minSelect = 3;
      expect(validateCombo(d), isNotNull);
      d.slots.first
        ..minSelect = 1
        ..maxSelect = 5;
      expect(validateCombo(d), isNotNull);
      d.slots.first.maxSelect = 2;
      expect(validateCombo(d), isNull);
    });

    test('the same dish twice in a choice is refused', () {
      final d = good();
      d.slots.first.items.add(ComboItemDraft(itemId: 'b1'));
      d.slots.first.maxSelect = 1;
      expect(validateCombo(d), isNotNull);
    });

    test('serves must be 1 to 200 when set', () {
      expect(validateCombo(good()..serves = '0'), isNotNull);
      expect(validateCombo(good()..serves = '4'), isNull);
    });

    test('extra price must not be negative', () {
      final d = good();
      d.slots.first.items.first.extraPrice = '-1';
      expect(validateCombo(d), isNotNull);
    });
  });

  test('toRpc sends choices with their dishes', () {
    final m = good().toRpc();
    expect(m['name_en'], 'Burger combo');
    expect(m['price'], 450);
    final slots = m['slots'] as List;
    expect(slots.length, 2);
    final firstItems = (slots.first as Map)['items'] as List;
    expect((firstItems.first as Map)['item_id'], 'b1');
    expect((slots.first as Map).containsKey('id'), isFalse);
  });

  test('comboListPrice adds the default picks of each required choice', () {
    final prices = {'b1': 300.0, 'b2': 350.0, 'd1': 80.0};
    final d = good();
    expect(comboListPrice(d, (id) => prices[id] ?? 0), 380);
    d.slots.first.items[1].isDefault = true;
    expect(comboListPrice(d, (id) => prices[id] ?? 0), 430);
    d.slots.last.minSelect = 0;
    expect(comboListPrice(d, (id) => prices[id] ?? 0), 350);
  });

  test('savingText shows the saving only when there is one', () {
    String money(num v) => 'Tk ${v.toStringAsFixed(0)}';
    expect(savingText(500, 450, money), 'Saves Tk 50');
    expect(savingText(450, 450, money), '');
    expect(savingText(400, 450, money), '');
  });

  test('Combo parses the database json and counts dishes', () {
    final c = Combo.fromJson({
      'id': 'c1',
      'name_en': 'Family pack',
      'kind': 'family_pack',
      'price': 1200,
      'list_price': 1500,
      'serves': 4,
      'slots': [
        {
          'id': 's1',
          'name_en': 'Mains',
          'min_select': 1,
          'max_select': 2,
          'items': [
            {'item_id': 'i1', 'name_en': 'Biryani', 'price': 400, 'quantity': 2},
            {'item_id': 'i2', 'name_en': 'Kebab', 'price': 300},
          ],
        },
      ],
    });
    expect(c.kind, ComboKind.familyPack);
    expect(c.saving, 300);
    expect(c.dishCount, 2);
    expect(c.slots.first.items.first.quantity, 2);
    expect(comboOverview(c), contains('1 choice'));
    final back = ComboDraft.from(c);
    expect(back.slots.first.maxSelect, 2);
    expect(back.price, '1200');
  });
}
