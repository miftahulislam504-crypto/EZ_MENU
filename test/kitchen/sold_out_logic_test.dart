import 'package:ez_menu/features/kitchen/kitchen_models.dart';
import 'package:ez_menu/features/kitchen/sold_out_logic.dart';
import 'package:flutter_test/flutter_test.dart';

AvailabilityItem dish(
  String id, {
  String? en,
  String? bn,
  String? category = 'c1',
  String? categoryName = 'Mains',
  bool soldOut = false,
  DateTime? until,
  bool branch = false,
}) =>
    AvailabilityItem(
      id: id,
      nameEn: en,
      nameBn: bn,
      categoryId: category,
      categoryName: categoryName,
      soldOut: soldOut,
      soldOutUntil: until,
      branchOverride: branch,
    );

void main() {
  final items = [
    dish('1', en: 'Beef burger', bn: 'বিফ বার্গার', soldOut: true),
    dish('2', en: 'Chicken roll', category: 'c2', categoryName: 'Rolls'),
    dish('3', bn: 'চা', category: 'c3', categoryName: 'Drinks', soldOut: true),
    dish('4', en: 'Fries', categoryName: 'Mains'),
  ];

  test('search looks at both languages and the category', () {
    expect(filterSoldOut(items, query: 'burger').map((i) => i.id), equals(['1']));
    expect(filterSoldOut(items, query: 'BURGER').map((i) => i.id), equals(['1']));
    expect(filterSoldOut(items, query: 'চা').map((i) => i.id), equals(['3']));
    expect(filterSoldOut(items, query: 'rolls').map((i) => i.id), equals(['2']));
    expect(filterSoldOut(items, query: '  ').length, equals(4));
    expect(filterSoldOut(items, query: 'zzz'), isEmpty);
  });

  test('only sold out narrows the list', () {
    expect(filterSoldOut(items, onlySoldOut: true).map((i) => i.id), equals(['1', '3']));
    expect(filterSoldOut(items, onlySoldOut: true, query: 'চা').map((i) => i.id), equals(['3']));
  });

  test('groups keep the order the categories first appear in', () {
    final groups = groupSoldOut(items);
    expect(groups.map((g) => g.name).toList(), equals(['Mains', 'Rolls', 'Drinks']));
    expect(groups[0].items.map((i) => i.id).toList(), equals(['1', '4']));
    expect(groups[0].soldOut, equals(1));
    expect(groups[1].soldOut, equals(0));
  });

  test('a dish without a category goes under Other', () {
    final groups = groupSoldOut([dish('9', en: 'Mystery', category: null, categoryName: null)]);
    expect(groups.single.name, equals('Other'));
  });

  test('counts sold out dishes', () {
    expect(soldOutCount(items), equals(2));
    expect(soldOutCount(const <AvailabilityItem>[]), equals(0));
  });

  test('captions say when a dish returns', () {
    final now = DateTime(2026, 11, 29, 12);
    expect(soldOutCaption(dish('a', en: 'X'), now), isEmpty);
    expect(soldOutCaption(dish('a', en: 'X', soldOut: true), now), equals('Sold out, until turned back on'));
    expect(
      soldOutCaption(dish('a', en: 'X', soldOut: true, branch: true), now),
      equals('Sold out here, until turned back on'),
    );
    expect(
      soldOutCaption(dish('a', en: 'X', soldOut: true, until: DateTime(2026, 11, 29, 15, 30)), now),
      equals('Sold out, back at 3:30 PM'),
    );
  });
}
