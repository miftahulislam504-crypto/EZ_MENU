import '../growth/growth_format.dart';
import 'combo_models.dart';
import 'promotion_logic.dart';

/// A dish inside a choice of the combo editor.
class ComboItemDraft {
  ComboItemDraft({
    required this.itemId,
    this.quantity = 1,
    this.extraPrice = '',
    List<String>? optionIds,
    this.isDefault = false,
  }) : optionIds = optionIds ?? [];

  String itemId;
  int quantity;
  String extraPrice;

  /// Kept from the saved combo. The editor does not change them.
  List<String> optionIds;
  bool isDefault;
}

/// A choice of the combo editor.
class ComboSlotDraft {
  ComboSlotDraft({this.id, this.nameEn = '', this.nameBn = '', this.minSelect = 1, this.maxSelect = 1, List<ComboItemDraft>? items})
      : items = items ?? [];

  String? id;
  String nameEn;
  String nameBn;
  int minSelect;
  int maxSelect;
  List<ComboItemDraft> items;
}

/// The form state of the combo editor.
class ComboDraft {
  ComboDraft();

  factory ComboDraft.from(Combo c) {
    String numText(num? n) => n == null ? '' : (n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toString());
    return ComboDraft()
      ..id = c.id
      ..nameEn = c.nameEn ?? ''
      ..nameBn = c.nameBn ?? ''
      ..descriptionEn = c.descriptionEn ?? ''
      ..descriptionBn = c.descriptionBn ?? ''
      ..imageUrl = c.imageUrl
      ..kind = c.kind
      ..price = numText(c.price)
      ..serves = numText(c.serves)
      ..isActive = c.isActive
      ..sortOrder = c.sortOrder
      ..orderTypes = {...c.orderTypes}
      ..startsAt = c.startsAt
      ..endsAt = c.endsAt
      ..days = {...c.daysOfWeek}
      ..timeFrom = hhmmOf(c.timeFrom)
      ..timeTo = hhmmOf(c.timeTo)
      ..branchIds = {...c.branchIds}
      ..slots = [
        for (final s in c.slots)
          ComboSlotDraft(
            id: s.id,
            nameEn: s.nameEn ?? '',
            nameBn: s.nameBn ?? '',
            minSelect: s.minSelect,
            maxSelect: s.maxSelect,
            items: [
              for (final i in s.items)
                ComboItemDraft(
                  itemId: i.itemId,
                  quantity: i.quantity,
                  extraPrice: i.extraPrice == 0 ? '' : numText(i.extraPrice),
                  optionIds: [...i.optionIds],
                  isDefault: i.isDefault,
                ),
            ],
          ),
      ];
  }

  String? id;
  String nameEn = '';
  String nameBn = '';
  String descriptionEn = '';
  String descriptionBn = '';
  String? imageUrl;
  ComboKind kind = ComboKind.combo;
  String price = '';
  String serves = '';
  bool isActive = true;
  int sortOrder = 0;
  Set<String> orderTypes = {...orderTypeKeys};
  DateTime? startsAt;
  DateTime? endsAt;
  Set<int> days = {};
  String? timeFrom;
  String? timeTo;
  Set<String> branchIds = {};
  List<ComboSlotDraft> slots = [];

  bool get isNew => id == null;

  /// The payload for `save_combo`.
  Map<String, dynamic> toRpc() => {
        'name_en': nameEn.trim(),
        'name_bn': nameBn.trim(),
        'description_en': descriptionEn.trim(),
        'description_bn': descriptionBn.trim(),
        'image_url': imageUrl,
        'kind': kind.value,
        'price': double.tryParse(price.trim()) ?? 0,
        'serves': int.tryParse(serves.trim()),
        'is_active': isActive,
        'sort_order': sortOrder,
        'order_types': [for (final t in orderTypeKeys) if (orderTypes.contains(t)) t],
        'starts_at': startsAt?.toUtc().toIso8601String(),
        'ends_at': endsAt?.toUtc().toIso8601String(),
        'days_of_week': ([...days]..sort()),
        'time_from': timeFrom,
        'time_to': timeTo,
        'branch_ids': [...branchIds],
        'slots': [
          for (final s in slots)
            {
              if (s.id != null) 'id': s.id,
              'name_en': s.nameEn.trim(),
              'name_bn': s.nameBn.trim(),
              'min_select': s.minSelect,
              'max_select': s.maxSelect,
              'items': [
                for (final i in s.items)
                  {
                    'item_id': i.itemId,
                    'quantity': i.quantity,
                    'extra_price': double.tryParse(i.extraPrice.trim()) ?? 0,
                    'option_ids': i.optionIds,
                    'is_default': i.isDefault,
                  },
              ],
            },
        ],
      };
}

/// What is wrong with the combo form, or null when it can be saved.
String? validateCombo(ComboDraft d) {
  if (d.nameEn.trim().isEmpty && d.nameBn.trim().isEmpty) return 'Give the combo a name.';
  final price = double.tryParse(d.price.trim());
  if (price == null || price < 0) return 'Enter the price of the combo.';
  if (d.serves.trim().isNotEmpty) {
    final s = int.tryParse(d.serves.trim());
    if (s == null || s < 1 || s > 200) return 'Serves must be a number from 1 to 200.';
  }
  if (d.slots.isEmpty) return 'Add at least one choice to the combo.';
  for (final s in d.slots) {
    if (s.nameEn.trim().isEmpty && s.nameBn.trim().isEmpty) return 'Give each choice a name, for example "Choose a drink".';
    if (s.items.isEmpty) return 'Add at least one dish to each choice.';
    if (s.maxSelect < 1) return 'A guest must be able to pick at least one dish in each choice.';
    if (s.minSelect < 0 || s.minSelect > s.maxSelect) return 'The fewest a guest picks must not be more than the most.';
    if (s.maxSelect > s.items.length) return 'A choice cannot allow more picks than it has dishes.';
    final seen = <String>{};
    for (final i in s.items) {
      if (!seen.add(i.itemId)) return 'A dish appears twice in the same choice.';
      if (i.quantity < 1) return 'The quantity of a dish must be 1 or more.';
      final extra = i.extraPrice.trim();
      if (extra.isNotEmpty && (double.tryParse(extra) ?? -1) < 0) return 'An extra price must be 0 or more.';
    }
  }
  if (d.orderTypes.isEmpty) return 'Choose at least one order type.';
  if (d.startsAt != null && d.endsAt != null && !d.endsAt!.isAfter(d.startsAt!)) {
    return 'The end of the combo must be after its start.';
  }
  if ((d.timeFrom == null) != (d.timeTo == null)) return 'Set both the start and the end of the time window.';
  return null;
}

/// What the default picks of the form cost bought one by one: for each choice a
/// guest must make, the first dishes (marked default first) times their
/// quantity. Mirrors the database so the number matches after saving.
double comboListPrice(ComboDraft d, double Function(String itemId) priceOf) {
  var total = 0.0;
  for (final s in d.slots) {
    if (s.minSelect < 1) continue;
    final ordered = [...s.items]..sort((a, b) {
        if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
        return s.items.indexOf(a).compareTo(s.items.indexOf(b));
      });
    for (final i in ordered.take(s.minSelect)) {
      total += priceOf(i.itemId) * i.quantity;
    }
  }
  return total;
}

/// "Saves 80" or an empty string when the combo costs as much as the dishes.
String savingText(double listPrice, double price, String Function(num) money) {
  if (listPrice <= price || price < 0) return '';
  return 'Saves ${money(listPrice - price)}';
}

/// Short line about a combo for lists: kind, choices, dishes.
String comboOverview(Combo c) =>
    '${c.kind.label}, ${plural(c.slots.length, 'choice')}, ${plural(c.dishCount, 'dish', 'dishes')}';
