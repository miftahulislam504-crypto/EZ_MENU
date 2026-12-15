import 'package:ez_menu/features/ordering/cart_logic.dart';
import 'package:flutter_test/flutter_test.dart';

CartLine line(String item, {int qty = 1, List<String> options = const [], String? note, double price = 100}) =>
    CartLine(
      id: '',
      itemId: item,
      quantity: qty,
      optionIds: options,
      note: note,
      nameEn: 'Dish $item',
      unitPrice: price,
    );

void main() {
  group('cartAdd', () {
    test('adds a new line and computes its id', () {
      final r = cartAdd(const [], line('a', qty: 2));
      expect(r.status, CartAddStatus.added);
      expect(r.lines.length, 1);
      expect(r.lines.single.quantity, 2);
      expect(r.lines.single.id, cartLineKey('a', const [], null));
    });

    test('merges the same dish, options and note whatever the option order', () {
      var lines = cartAdd(const [], line('a', options: ['x', 'y'])).lines;
      final r = cartAdd(lines, line('a', qty: 2, options: ['y', 'x']));
      expect(r.status, CartAddStatus.merged);
      expect(r.lines.length, 1);
      expect(r.lines.single.quantity, 3);
    });

    test('different notes make different lines', () {
      var lines = cartAdd(const [], line('a', note: 'no onion')).lines;
      lines = cartAdd(lines, line('a')).lines;
      expect(lines.length, 2);
    });

    test('caps one line at 99 and reports it', () {
      var lines = cartAdd(const [], line('a', qty: 98)).lines;
      final r = cartAdd(lines, line('a', qty: 5));
      expect(r.status, CartAddStatus.capped);
      expect(r.lines.single.quantity, kMaxLineQuantity);
    });

    test('refuses a 41st line', () {
      var lines = <CartLine>[];
      for (var i = 0; i < kMaxCartLines; i++) {
        lines = cartAdd(lines, line('item$i')).lines;
      }
      final r = cartAdd(lines, line('one-more'));
      expect(r.status, CartAddStatus.full);
      expect(r.lines.length, kMaxCartLines);
    });

    test('clamps a bad quantity to 1..99', () {
      expect(cartAdd(const [], line('a', qty: 0)).lines.single.quantity, 1);
      expect(cartAdd(const [], line('a', qty: 500)).lines.single.quantity, kMaxLineQuantity);
    });

    test('trims notes and cuts them at 300 characters', () {
      final r = cartAdd(const [], line('a', note: '  ${'x' * 400}  '));
      expect(r.lines.single.note!.length, 300);
      expect(cartAdd(const [], line('a', note: '   ')).lines.single.note, isNull);
    });
  });

  group('quantity, remove and note', () {
    test('setQuantity changes, caps and removes at zero', () {
      var lines = cartAdd(const [], line('a')).lines;
      final id = lines.single.id;
      expect(cartSetQuantity(lines, id, 5).single.quantity, 5);
      expect(cartSetQuantity(lines, id, 1000).single.quantity, kMaxLineQuantity);
      expect(cartSetQuantity(lines, id, 0), isEmpty);
    });

    test('remove drops only that line', () {
      var lines = cartAdd(const [], line('a')).lines;
      lines = cartAdd(lines, line('b')).lines;
      expect(cartRemove(lines, lines.first.id).single.itemId, 'b');
    });

    test('setNote re-keys the line', () {
      var lines = cartAdd(const [], line('a')).lines;
      final next = cartSetNote(lines, lines.single.id, 'extra spicy');
      expect(next.single.note, 'extra spicy');
      expect(next.single.id, cartLineKey('a', const [], 'extra spicy'));
    });

    test('setNote merges into an identical twin', () {
      var lines = cartAdd(const [], line('a', qty: 2)).lines;
      lines = cartAdd(lines, line('a', qty: 3, note: 'spicy')).lines;
      final plain = lines.firstWhere((l) => l.note == null);
      final merged = cartSetNote(lines, plain.id, 'spicy');
      expect(merged.length, 1);
      expect(merged.single.quantity, 5);
    });

    test('setNote on an unknown id changes nothing', () {
      var lines = cartAdd(const [], line('a')).lines;
      expect(cartSetNote(lines, 'nope', 'x'), same(lines));
    });
  });

  group('totals and rpc', () {
    test('count and estimate', () {
      var lines = cartAdd(const [], line('a', qty: 2, price: 150)).lines;
      lines = cartAdd(lines, line('b', qty: 1, price: 80)).lines;
      expect(cartCount(lines), 3);
      expect(cartEstimate(lines), 380);
    });

    test('toRpc sends ids, quantity and a trimmed note only when present', () {
      final withNote = cartAdd(const [], line('a', qty: 2, options: ['o1'], note: ' hot ')).lines.single;
      expect(withNote.toRpc(), {'item_id': 'a', 'quantity': 2, 'option_ids': ['o1'], 'note': 'hot'});
      final plain = cartAdd(const [], line('b')).lines.single;
      expect(plain.toRpc().containsKey('note'), isFalse);
      expect(cartToRpc([withNote, plain]).length, 2);
    });
  });

  group('saving and loading', () {
    test('round trips', () {
      var lines = cartAdd(const [], line('a', qty: 2, options: ['x'], note: 'hot', price: 120)).lines;
      lines = cartAdd(lines, line('b')).lines;
      final back = decodeCart(encodeCart(lines));
      expect(back.length, 2);
      expect(back.first.quantity, 2);
      expect(back.first.optionIds, ['x']);
      expect(back.first.note, 'hot');
      expect(back.first.unitPrice, 120);
    });

    test('damaged or old data gives an empty cart', () {
      expect(decodeCart(null), isEmpty);
      expect(decodeCart(''), isEmpty);
      expect(decodeCart('not json'), isEmpty);
      expect(decodeCart('{"v":2,"lines":[]}'), isEmpty);
      expect(decodeCart('[1,2]'), isEmpty);
    });

    test('unusable lines are skipped, good ones kept', () {
      const text = '{"v":1,"lines":[{"item_id":"a","quantity":2},{"item_id":"","quantity":1},'
          '{"item_id":"b","quantity":0},{"item_id":"c","quantity":500},"junk"]}';
      final lines = decodeCart(text);
      expect(lines.length, 1);
      expect(lines.single.itemId, 'a');
    });

    test('duplicate saved lines are merged', () {
      const text = '{"v":1,"lines":[{"item_id":"a","quantity":2},{"item_id":"a","quantity":3}]}';
      expect(decodeCart(text).single.quantity, 5);
    });
  });

  group('checkout profile', () {
    test('round trips and tolerates junk', () {
      const profile = CheckoutProfile(name: 'Rafi', phone: '01712345678', address: 'House 4');
      final back = CheckoutProfile.fromJson(profile.toJson());
      expect(back.name, 'Rafi');
      expect(back.phone, '01712345678');
      expect(back.address, 'House 4');
      expect(CheckoutProfile.fromJson('junk').name, '');
      expect(decodeProfile(null).name, '');
      expect(decodeProfile(encodeProfile(profile)).phone, '01712345678');
    });
  });

  group('recent orders', () {
    final now = DateTime(2026, 11, 25, 12);
    RecentOrder order(String token, {Duration age = Duration.zero}) =>
        RecentOrder(token: token, orderNo: token.toUpperCase(), placedAt: now.subtract(age), total: 250);

    test('newest first, no duplicates', () {
      final list = rememberOrder([order('a'), order('b')], order('a'), now: now);
      expect(list.map((o) => o.token).toList(), ['a', 'b']);
    });

    test('drops orders older than three days and caps at eight', () {
      final old = order('old', age: const Duration(days: 4));
      expect(rememberOrder([old], order('new'), now: now).map((o) => o.token).toList(), ['new']);
      var list = <RecentOrder>[];
      for (var i = 0; i < 12; i++) {
        list = rememberOrder(list, order('t$i'), now: now);
      }
      expect(list.length, kRecentOrderLimit);
      expect(list.first.token, 't11');
    });

    test('encode and decode keep the fresh ones only', () {
      final text = encodeRecentOrders([order('a'), order('b', age: const Duration(days: 5))]);
      final back = decodeRecentOrders(text, now: now);
      expect(back.map((o) => o.token).toList(), ['a']);
      expect(decodeRecentOrders('garbage', now: now), isEmpty);
      expect(decodeRecentOrders(null, now: now), isEmpty);
    });
  });
}
