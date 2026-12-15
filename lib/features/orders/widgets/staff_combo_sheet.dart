import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/cart_builders.dart';
import '../../ordering/cart_logic.dart';
import '../../ordering/growth_logic.dart';
import '../../ordering/growth_models.dart';
import '../../tables/widgets/count_stepper.dart';

/// Opens one combo for staff: the dishes to choose in each step, a note and how
/// many. Returns the line to put on the order, or null when dismissed. The price
/// follows the picks; the server works out the real figure when the order is priced.
Future<CartLine?> showStaffComboSheet(
  BuildContext context, {
  required PublicCombo combo,
  required String currency,
}) {
  return showAppSheet<CartLine>(
    context,
    title: combo.name(bangla: false),
    builder: (sheetContext) => _ComboSheetBody(combo: combo, currency: currency),
  );
}

class _ComboSheetBody extends StatefulWidget {
  const _ComboSheetBody({required this.combo, required this.currency});

  final PublicCombo combo;
  final String currency;

  @override
  State<_ComboSheetBody> createState() => _ComboSheetBodyState();
}

class _ComboSheetBodyState extends State<_ComboSheetBody> {
  late List<ComboPick> _picks = widget.combo.defaultPicks;
  final TextEditingController _note = TextEditingController();
  int _quantity = 1;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _toggle(ComboSlot slot, ComboSlotItem item) {
    setState(() => _picks = widget.combo.togglePick(_picks, slot.id, item.itemId));
  }

  @override
  Widget build(BuildContext context) {
    final combo = widget.combo;
    final palette = context.palette;
    final currency = widget.currency;
    final problem = comboProblemText(combo, combo.check(_picks), bangla: false);
    final unit = combo.priceWith(_picks);
    final saving = comboSavingText(combo, bangla: false, currency: currency);
    final serves = comboServesText(combo, bangla: false);
    final description = combo.description(bangla: false);
    final tags = [
      if (saving.isNotEmpty) saving,
      if (serves.isNotEmpty) serves,
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                formatMoney(unit, currency: currency),
                style: withTabularFigures(context.textStyles.titleLarge!),
              ),
              if (combo.hasSaving) ...[
                const SizedBox(width: Sp.sm),
                Text(
                  formatMoney(combo.listPrice, currency: currency),
                  style: withTabularFigures(
                    context.textStyles.bodyMedium!.copyWith(
                      color: palette.muted,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Sp.sm),
              child: Wrap(
                spacing: Sp.sm,
                runSpacing: Sp.xs,
                children: [
                  for (final tag in tags)
                    StatusPill(tag, tone: tag == saving ? PillTone.success : PillTone.neutral),
                ],
              ),
            ),
          if (description != null)
            Padding(
              padding: const EdgeInsets.only(top: Sp.md),
              child: Text(description, style: context.textStyles.bodyMedium?.copyWith(color: palette.muted)),
            ),
          for (final slot in combo.slots) ...[
            const SizedBox(height: Sp.lg),
            _SlotView(
              slot: slot,
              picks: _picks,
              currency: currency,
              onToggle: (item) => _toggle(slot, item),
            ),
          ],
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: 'Note for the kitchen',
            optional: true,
            controller: _note,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
            hint: 'For example: no onion',
          ),
          const SizedBox(height: Sp.lg),
          Row(
            children: [
              Expanded(child: Text('Quantity', style: context.textStyles.titleSmall)),
              CountStepper(
                value: _quantity,
                max: kMaxLineQuantity,
                label: 'Quantity',
                onChanged: (value) => setState(() => _quantity = value),
              ),
            ],
          ),
          if (problem != null) ...[
            const SizedBox(height: Sp.md),
            Text(problem, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(
            label: 'Add to order - ${formatMoney(unit * _quantity, currency: currency)}',
            icon: Icons.add_rounded,
            expand: true,
            onPressed: problem == null
                ? () => Navigator.of(context).pop(
                      cartLineForCombo(combo, _picks, quantity: _quantity, note: _note.text),
                    )
                : null,
          ),
        ],
      ),
    );
  }
}

class _SlotView extends StatelessWidget {
  const _SlotView({
    required this.slot,
    required this.picks,
    required this.currency,
    required this.onToggle,
  });

  final ComboSlot slot;
  final List<ComboPick> picks;
  final String currency;
  final ValueChanged<ComboSlotItem> onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final chosen = picksInSlot(slot, picks);
    final title = slot.name(bangla: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Text(title.isEmpty ? 'Choose' : title, style: context.textStyles.titleSmall),
            ),
            Text(
              slot.single ? slotRuleText(slot, bangla: false) : '$chosen of ${slot.maxSelect}',
              style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
            ),
          ],
        ),
        if (!slot.single)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              slotRuleText(slot, bangla: false),
              style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
            ),
          ),
        const SizedBox(height: Sp.sm),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: context.colors.surface,
            borderRadius: BorderRadius.circular(Rad.control),
            border: Border.all(color: palette.line),
          ),
          child: Column(
            children: [
              for (var i = 0; i < slot.items.length; i++) ...[
                if (i > 0) Divider(height: 1, color: palette.line),
                _ItemRow(
                  item: slot.items[i],
                  single: slot.single,
                  selected: picks.any((p) => p.slotId == slot.id && p.itemId == slot.items[i].itemId),
                  currency: currency,
                  onTap: slot.items[i].isAvailable ? () => onToggle(slot.items[i]) : null,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.item,
    required this.single,
    required this.selected,
    required this.currency,
    required this.onTap,
  });

  final ComboSlotItem item;
  final bool single;
  final bool selected;
  final String currency;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final off = onTap == null;
    final extra = slotItemExtraText(item, bangla: false, currency: currency);
    final qty = item.quantity > 1 ? '${item.quantity} x ' : '';
    final icon = single
        ? (selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded)
        : (selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
        child: Row(
          children: [
            Icon(icon, color: selected ? scheme.primary : palette.muted),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Text(
                '$qty${item.name(bangla: false)}',
                style: context.textStyles.bodyLarge?.copyWith(color: off ? palette.muted : null),
              ),
            ),
            if (off)
              Text('Not available', style: context.textStyles.bodySmall?.copyWith(color: palette.danger))
            else if (extra.isNotEmpty)
              Text(extra, style: context.textStyles.bodyMedium?.copyWith(color: palette.muted)),
          ],
        ),
      ),
    );
  }
}
