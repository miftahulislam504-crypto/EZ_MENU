import '../../core/logic/localized.dart';
import '../../core/utils/json_utils.dart';

/// The kind of meal deal (`combos.kind`).
enum ComboKind {
  combo('combo', 'Combo'),
  setMenu('set_menu', 'Set menu'),
  familyPack('family_pack', 'Family pack'),
  partyPackage('party_package', 'Party package'),
  lunchSpecial('lunch_special', 'Lunch special'),
  dinnerSpecial('dinner_special', 'Dinner special');

  const ComboKind(this.value, this.label);

  final String value;
  final String label;

  static ComboKind parse(String? value) =>
      ComboKind.values.firstWhere((k) => k.value == value, orElse: () => ComboKind.combo);
}

/// One dish a guest may pick inside a combo choice.
class ComboItem {
  const ComboItem({
    required this.itemId,
    this.nameEn,
    this.nameBn,
    this.price = 0,
    this.quantity = 1,
    this.extraPrice = 0,
    this.optionIds = const [],
    this.isDefault = false,
    this.isAvailable = true,
  });

  final String itemId;
  final String? nameEn;
  final String? nameBn;

  /// The price of the dish on its own.
  final double price;
  final int quantity;

  /// What picking this dish adds to the combo price (an upgrade).
  final double extraPrice;
  final List<String> optionIds;
  final bool isDefault;
  final bool isAvailable;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Dish');

  factory ComboItem.fromJson(Map<String, dynamic> j) => ComboItem(
        itemId: j.requireStr('item_id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        price: j.number('price'),
        quantity: j.integer('quantity', fallback: 1),
        extraPrice: j.number('extra_price'),
        optionIds: j.stringList('option_ids'),
        isDefault: j.boolean('is_default'),
        isAvailable: j.boolean('is_available', fallback: true),
      );
}

/// A choice inside a combo, for example "Choose a drink".
class ComboSlot {
  const ComboSlot({
    this.id,
    this.nameEn,
    this.nameBn,
    this.minSelect = 1,
    this.maxSelect = 1,
    this.items = const [],
  });

  final String? id;
  final String? nameEn;
  final String? nameBn;
  final int minSelect;
  final int maxSelect;
  final List<ComboItem> items;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Choice');

  factory ComboSlot.fromJson(Map<String, dynamic> j) => ComboSlot(
        id: j.str('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        minSelect: j.integer('min_select', fallback: 1),
        maxSelect: j.integer('max_select', fallback: 1),
        items: [for (final i in j.mapList('items')) ComboItem.fromJson(i)],
      );
}

/// A combo as `_combo_json` returns it.
class Combo {
  const Combo({
    required this.id,
    this.nameEn,
    this.nameBn,
    this.descriptionEn,
    this.descriptionBn,
    this.imageUrl,
    this.kind = ComboKind.combo,
    this.price = 0,
    this.serves,
    this.isActive = true,
    this.sortOrder = 0,
    this.orderTypes = const ['dine_in', 'takeaway', 'delivery'],
    this.startsAt,
    this.endsAt,
    this.daysOfWeek = const [],
    this.timeFrom,
    this.timeTo,
    this.branchIds = const [],
    this.slots = const [],
    this.listPrice = 0,
  });

  final String id;
  final String? nameEn;
  final String? nameBn;
  final String? descriptionEn;
  final String? descriptionBn;
  final String? imageUrl;
  final ComboKind kind;
  final double price;
  final int? serves;
  final bool isActive;
  final int sortOrder;
  final List<String> orderTypes;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final List<int> daysOfWeek;
  final String? timeFrom;
  final String? timeTo;
  final List<String> branchIds;
  final List<ComboSlot> slots;

  /// What the default picks cost on their own, worked out by the database.
  final double listPrice;

  String get name => dashboardName(nameEn, nameBn, fallback: 'Combo');

  /// How much a guest saves against buying the dishes one by one.
  double get saving => listPrice > price ? listPrice - price : 0;

  int get dishCount => slots.fold(0, (sum, s) => sum + s.items.length);

  factory Combo.fromJson(Map<String, dynamic> j) => Combo(
        id: j.requireStr('id'),
        nameEn: j.str('name_en'),
        nameBn: j.str('name_bn'),
        descriptionEn: j.str('description_en'),
        descriptionBn: j.str('description_bn'),
        imageUrl: j.str('image_url'),
        kind: ComboKind.parse(j.str('kind')),
        price: j.number('price'),
        serves: j.intOrNull('serves'),
        isActive: j.boolean('is_active', fallback: true),
        sortOrder: j.integer('sort_order'),
        orderTypes: j.stringList('order_types'),
        startsAt: j.date('starts_at')?.toLocal(),
        endsAt: j.date('ends_at')?.toLocal(),
        daysOfWeek: [for (final d in (j['days_of_week'] as List? ?? const [])) if (d is num) d.toInt()],
        timeFrom: j.str('time_from'),
        timeTo: j.str('time_to'),
        branchIds: j.stringList('branch_ids'),
        slots: [for (final s in j.mapList('slots')) ComboSlot.fromJson(s)],
        listPrice: j.number('list_price'),
      );

  static List<Combo> listFrom(Object? data) {
    if (data is! List) return const [];
    return [
      for (final row in data)
        if (row is Map) Combo.fromJson(Map<String, dynamic>.from(row)),
    ];
  }
}
