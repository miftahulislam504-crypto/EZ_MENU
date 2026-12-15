import '../../core/logic/sold_out.dart';
import 'kitchen_models.dart';

/// Search and grouping for the quick sold out list. Pure Dart.

/// Dishes that match [query] (in English or Bangla, in the dish or category
/// name), optionally only the ones that are sold out now.
List<AvailabilityItem> filterSoldOut(
  Iterable<AvailabilityItem> items, {
  String query = '',
  bool onlySoldOut = false,
}) {
  final needle = query.trim().toLowerCase();
  return [
    for (final i in items)
      if ((!onlySoldOut || i.soldOut) &&
          (needle.isEmpty ||
              (i.nameEn ?? '').toLowerCase().contains(needle) ||
              (i.nameBn ?? '').toLowerCase().contains(needle) ||
              (i.categoryName ?? '').toLowerCase().contains(needle)))
        i,
  ];
}

class SoldOutGroup {
  const SoldOutGroup({required this.key, required this.name, required this.items});

  final String key;
  final String name;
  final List<AvailabilityItem> items;

  int get soldOut => items.where((i) => i.soldOut).length;
}

/// Dishes grouped by category, in the order the categories first appear
/// (the database sends them in menu order).
List<SoldOutGroup> groupSoldOut(Iterable<AvailabilityItem> items) {
  final order = <String>[];
  final names = <String, String>{};
  final byKey = <String, List<AvailabilityItem>>{};
  for (final i in items) {
    final key = i.categoryId ?? '';
    if (!byKey.containsKey(key)) {
      order.add(key);
      names[key] = i.categoryName ?? 'Other';
    }
    (byKey[key] ??= <AvailabilityItem>[]).add(i);
  }
  return [
    for (final key in order) SoldOutGroup(key: key, name: names[key]!, items: byKey[key]!),
  ];
}

int soldOutCount(Iterable<AvailabilityItem> items) => items.where((i) => i.soldOut).length;

/// "Sold out, back at 3:30 PM" or "Sold out until turned back on".
String soldOutCaption(AvailabilityItem item, DateTime now) {
  if (!item.soldOut) return '';
  final until = item.soldOutUntil;
  final tail = until == null ? 'until turned back on' : backAtText(until, now);
  return item.branchOverride ? 'Sold out here, $tail' : 'Sold out, $tail';
}
