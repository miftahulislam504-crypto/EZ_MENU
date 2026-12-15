import '../public_menu/public_menu_logic.dart';
import '../public_menu/public_menu_models.dart';
import 'cart_logic.dart';
import 'growth_models.dart';

/// Turns a dish and the options picked for it into a cart line. [selections]
/// maps an option group id to the chosen option ids (as the item sheet holds
/// them). Options that do not belong to the dish are ignored.
CartLine cartLineFor(
  PublicItem item,
  Map<String, Set<String>> selections, {
  int quantity = 1,
  String? note,
}) {
  final ids = <String>[];
  final labelsEn = <String>[];
  final labelsBn = <String>[];
  for (final group in item.optionGroups) {
    final chosen = selections[group.id] ?? const <String>{};
    for (final option in group.options) {
      if (!chosen.contains(option.id)) continue;
      ids.add(option.id);
      labelsEn.add(optionDisplayName(option, bangla: false));
      labelsBn.add(optionDisplayName(option, bangla: true));
    }
  }
  final price = priceFor(item, selections);
  return CartLine(
    id: cartLineKey(item.id, ids, note),
    itemId: item.id,
    quantity: quantity,
    optionIds: ids,
    note: note,
    nameEn: item.nameEn,
    nameBn: item.nameBn,
    optionLabelsEn: labelsEn,
    optionLabelsBn: labelsBn,
    unitPrice: price.unitPrice,
  );
}

/// Turns a combo and the dishes picked for it into a cart line. The combo id
/// is also the line's item id, so a combo never clashes with a dish. The picked
/// dishes are listed as the line's choices.
CartLine cartLineForCombo(
  PublicCombo combo,
  List<ComboPick> picks, {
  int quantity = 1,
  String? note,
}) {
  final labelsEn = <String>[];
  final labelsBn = <String>[];
  for (final slot in combo.slots) {
    for (final pick in combo.picksFor(slot.id, picks)) {
      final item = slot.itemById(pick.itemId);
      if (item == null) continue;
      labelsEn.add(item.name(bangla: false));
      labelsBn.add(item.name(bangla: true));
    }
  }
  return CartLine(
    id: cartComboKey(combo.id, picks, note),
    itemId: combo.id,
    quantity: quantity,
    note: note,
    nameEn: combo.name(bangla: false),
    nameBn: combo.name(bangla: true),
    optionLabelsEn: labelsEn,
    optionLabelsBn: labelsBn,
    unitPrice: combo.priceWith(picks),
    comboId: combo.id,
    picks: picks,
  );
}

/// Choices of a cart line for display, in the language of the menu.
String cartLineName(CartLine line, {required bool bangla}) {
  final primary = bangla ? line.nameBn : line.nameEn;
  final other = bangla ? line.nameEn : line.nameBn;
  final text = (primary ?? '').trim().isNotEmpty ? primary! : (other ?? '').trim();
  return text.isNotEmpty ? text : (bangla ? 'খাবার' : 'Dish');
}

String cartLineChoices(CartLine line, {required bool bangla}) {
  final labels = bangla && line.optionLabelsBn.isNotEmpty ? line.optionLabelsBn : line.optionLabelsEn;
  return labels.join(', ');
}
