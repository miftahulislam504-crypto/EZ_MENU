import '../ordering/order_models.dart';
import 'payment_logic.dart';

/// One line while the quantities are being corrected.
class EditLine {
  const EditLine({
    required this.id,
    required this.name,
    required this.originalQuantity,
    required this.quantity,
    required this.unitPrice,
    this.detail,
  });

  final String id;
  final String name;
  final int originalQuantity;
  final int quantity;
  final double unitPrice;

  /// Chosen options and the like, shown under the name.
  final String? detail;

  bool get changed => quantity != originalQuantity;
  bool get removed => quantity == 0;

  EditLine withQuantity(int value) => EditLine(
        id: id,
        name: name,
        originalQuantity: originalQuantity,
        quantity: value.clamp(0, maxLineQuantity),
        unitPrice: unitPrice,
        detail: detail,
      );
}

/// Same limit as the database (`edit_order_items`).
const int maxLineQuantity = 99;

/// The correction a person is making to a running order: change a quantity, or
/// set it to 0 to remove the line. Prices and totals are worked out again by
/// the database; the figure shown here is only a guide.
class ItemEditDraft {
  const ItemEditDraft(this.lines);

  final List<EditLine> lines;

  factory ItemEditDraft.fromItems(List<OrderItemView> items, {bool bangla = false}) {
    return ItemEditDraft([
      for (final item in items)
        EditLine(
          id: item.id,
          name: _name(item, bangla),
          originalQuantity: item.quantity,
          quantity: item.quantity,
          unitPrice: item.unitPrice,
          detail: _detail(item, bangla),
        ),
    ]);
  }

  static String _name(OrderItemView item, bool bangla) {
    final en = item.nameEn?.trim() ?? '';
    final bn = item.nameBn?.trim() ?? '';
    if (bangla) return bn.isNotEmpty ? bn : en;
    return en.isNotEmpty ? en : bn;
  }

  static String? _detail(OrderItemView item, bool bangla) {
    final names = <String>[
      for (final option in item.options)
        if (_optionName(option, bangla).isNotEmpty) _optionName(option, bangla),
    ];
    return names.isEmpty ? null : names.join(', ');
  }

  static String _optionName(OrderOptionLine option, bool bangla) {
    final en = option.nameEn?.trim() ?? '';
    final bn = option.nameBn?.trim() ?? '';
    if (bangla) return bn.isNotEmpty ? bn : en;
    return en.isNotEmpty ? en : bn;
  }

  ItemEditDraft setQuantity(String lineId, int quantity) => ItemEditDraft([
        for (final line in lines) line.id == lineId ? line.withQuantity(quantity) : line,
      ]);

  ItemEditDraft step(String lineId, int delta) {
    for (final line in lines) {
      if (line.id == lineId) return setQuantity(lineId, line.quantity + delta);
    }
    return this;
  }

  bool get hasChanges => lines.any((l) => l.changed);

  int get remainingLines => lines.where((l) => !l.removed).length;

  int get removedLines => lines.where((l) => l.removed).length;

  /// The `p_changes` argument of `edit_order_items`: only lines that changed.
  List<Map<String, dynamic>> get changes => [
        for (final line in lines)
          if (line.changed) {'line_id': line.id, 'quantity': line.quantity},
      ];

  /// New items subtotal before tax, service charge and delivery (a guide).
  double get itemsSubtotal =>
      roundMoney(lines.fold<double>(0, (sum, l) => sum + l.unitPrice * l.quantity));

  double get originalSubtotal =>
      roundMoney(lines.fold<double>(0, (sum, l) => sum + l.unitPrice * l.originalQuantity));

  /// Null when the correction can be sent.
  String? validate({required String reason}) {
    if (!hasChanges) return 'Change at least one quantity';
    if (remainingLines == 0) return 'An order needs at least one item. Cancel the order instead.';
    if (reason.trim().isEmpty) return 'Give a reason for the change';
    return null;
  }
}

/// Reasons offered as chips on the edit sheet.
const List<String> editReasons = [
  'Customer changed the order',
  'Item sold out',
  'Entered by mistake',
  'Wrong quantity',
];
