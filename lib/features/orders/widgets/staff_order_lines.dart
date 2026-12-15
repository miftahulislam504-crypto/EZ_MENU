import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/cart_logic.dart';
import '../../ordering/order_models.dart';
import '../staff_order_logic.dart';
import 'staff_dish_picker.dart';

/// The dishes taken so far, with a stepper, a note and a remove button on
/// each. Prices come from the server's quote once it has answered.
class StaffOrderLines extends StatelessWidget {
  const StaffOrderLines({
    super.key,
    required this.lines,
    required this.currency,
    required this.quote,
    required this.onQuantity,
    required this.onNote,
  });

  final List<CartLine> lines;
  final String currency;
  final OrderQuote? quote;

  /// Quantity zero removes the line.
  final void Function(String id, int quantity) onQuantity;
  final void Function(CartLine line) onNote;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListGroup(
      children: [
        for (var i = 0; i < lines.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(staffLineName(lines[i]), style: context.textStyles.titleSmall),
                              ),
                              if (lines[i].isCombo) ...[
                                const SizedBox(width: Sp.sm),
                                const StatusPill('Combo', tone: PillTone.info),
                              ],
                            ],
                          ),
                          if (staffLineChoices(lines[i]).isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                staffLineChoices(lines[i]),
                                style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                              ),
                            ),
                          if ((lines[i].note ?? '').isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                'Note: ${lines[i].note}',
                                style: context.textStyles.bodySmall?.copyWith(
                                  color: palette.muted,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: Sp.md),
                    Text(
                      formatMoney(staffLineTotal(quote, lines, i), currency: currency),
                      style: withTabularFigures(context.textStyles.titleSmall!),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.sm),
                Row(
                  children: [
                    StaffMiniStepper(
                      count: lines[i].quantity,
                      onLess: () => onQuantity(lines[i].id, lines[i].quantity - 1),
                      onMore: () => onQuantity(lines[i].id, lines[i].quantity + 1),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () => onNote(lines[i]),
                      icon: const Icon(Icons.edit_note_rounded, size: 20),
                      label: Text((lines[i].note ?? '').isEmpty ? 'Add note' : 'Edit note'),
                    ),
                    IconButton(
                      tooltip: 'Remove',
                      icon: Icon(Icons.delete_outline_rounded, color: palette.danger),
                      onPressed: () => onQuantity(lines[i].id, 0),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}
