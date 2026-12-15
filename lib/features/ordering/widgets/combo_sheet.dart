import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/images.dart';
import '../../public_menu/widgets/menu_scope.dart';
import '../../public_menu/widgets/menu_sheet.dart';
import '../cart_builders.dart';
import '../cart_logic.dart';
import '../growth_logic.dart';
import '../growth_models.dart';
import '../order_labels.dart';
import '../ordering_session.dart';
import 'quantity_stepper.dart';

/// One combo: a picture, what is inside and, for each step ("choose a main"),
/// the dishes to pick from. The price follows the picks, and the bar at the
/// bottom adds the combo to the cart once every step is complete.
class ComboSheet extends StatefulWidget {
  const ComboSheet({super.key, required this.combo, required this.ordering, required this.onClose});

  final PublicCombo combo;
  final OrderingSession ordering;
  final VoidCallback onClose;

  @override
  State<ComboSheet> createState() => _ComboSheetState();
}

class _ComboSheetState extends State<ComboSheet> {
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

  void _add() {
    final line = cartLineForCombo(widget.combo, _picks, quantity: _quantity, note: _note.text);
    final status = widget.ordering.cart.add(line);
    if (status == CartAddStatus.full) return;
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final combo = widget.combo;
    final check = combo.check(_picks);
    final problem = comboProblemText(combo, check, bangla: bangla);
    final cartFull = widget.ordering.cart.lines.length >= kMaxCartLines;
    final blocker = problem ??
        (cartFull
            ? pick(bangla, 'The cart cannot hold more different items', 'কার্টে আর আইটেম যোগ করা যাবে না')
            : null);
    final unit = combo.priceWith(_picks);
    final total = formatMoney(unit * _quantity, currency: menu.currency, bangla: bangla);
    final description = combo.description(bangla: bangla);
    final saving = comboSavingText(combo, bangla: bangla, currency: menu.currency);
    final serves = comboServesText(combo, bangla: bangla);

    return MenuSheetFrame(
      title: pick(bangla, 'Combo', 'কম্বো'),
      onClose: widget.onClose,
      footer: Container(
        decoration: BoxDecoration(
          color: menu.palette.paper,
          border: Border(top: BorderSide(color: menu.palette.line)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (blocker != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    blocker,
                    style: menu.text(12.5, weight: FontWeight.w700, color: menu.palette.caution),
                  ),
                ),
              Row(
                children: [
                  QuantityStepper(value: _quantity, onChanged: (v) => setState(() => _quantity = v)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: FilledButton(
                        onPressed: blocker == null ? _add : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: menu.brand,
                          foregroundColor: menu.onBrand,
                          disabledBackgroundColor: menu.palette.line,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                pick(bangla, 'Add to cart', 'কার্টে যোগ করুন'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: menu.text(
                                  15,
                                  weight: FontWeight.w800,
                                  color: blocker == null ? menu.onBrand : menu.palette.muted,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              total,
                              style: withTabularFigures(
                                menu.text(
                                  15,
                                  weight: FontWeight.w800,
                                  color: blocker == null ? menu.onBrand : menu.palette.muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if ((combo.imageUrl ?? '').isNotEmpty)
              AspectRatio(
                aspectRatio: 16 / 9,
                child: NetworkImageBox(url: combo.imageUrl, width: double.infinity, height: double.infinity),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(combo.name(bangla: bangla), style: menu.text(22, weight: FontWeight.w800, height: 1.25)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        formatMoney(unit, currency: menu.currency, bangla: bangla),
                        style: withTabularFigures(menu.text(18, weight: FontWeight.w800)),
                      ),
                      if (combo.hasSaving)
                        Text(
                          formatMoney(combo.listPrice, currency: menu.currency, bangla: bangla),
                          style: withTabularFigures(
                            menu.text(14, color: menu.palette.muted).copyWith(decoration: TextDecoration.lineThrough),
                          ),
                        ),
                      if (saving.isNotEmpty) _Tag(saving, color: menu.palette.open),
                      if (serves.isNotEmpty) _Tag(serves, color: menu.palette.muted),
                    ],
                  ),
                  if (description != null) ...[
                    const SizedBox(height: 10),
                    Text(description, style: menu.text(14, color: menu.palette.muted, height: 1.5)),
                  ],
                ],
              ),
            ),
            for (final slot in combo.slots)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
                child: _SlotView(
                  slot: slot,
                  picks: _picks,
                  onToggle: (item) => _toggle(slot, item),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
              child: TextField(
                controller: _note,
                maxLength: 200,
                maxLines: 2,
                minLines: 1,
                textCapitalization: TextCapitalization.sentences,
                style: menu.text(14.5),
                decoration: InputDecoration(
                  labelText: pick(bangla, 'Note for the kitchen (optional)', 'রান্নাঘরের জন্য নোট (ঐচ্ছিক)'),
                  filled: true,
                  fillColor: menu.palette.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: menu.palette.line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: menu.palette.line),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: menu.accent, width: 1.6),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(text, style: menu.text(12, weight: FontWeight.w800, color: color)),
    );
  }
}

class _SlotView extends StatelessWidget {
  const _SlotView({required this.slot, required this.picks, required this.onToggle});

  final ComboSlot slot;
  final List<ComboPick> picks;
  final ValueChanged<ComboSlotItem> onToggle;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final chosen = picksInSlot(slot, picks);
    final title = slot.name(bangla: bangla);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                title.isEmpty ? pick(bangla, 'Choose', 'বেছে নিন') : title,
                style: menu.text(16, weight: FontWeight.w800),
              ),
            ),
            Text(
              pick(
                bangla,
                slot.single ? slotRuleText(slot, bangla: false) : '$chosen of ${slot.maxSelect}',
                slot.single ? slotRuleText(slot, bangla: true) : '${toBanglaDigits('$chosen')}/${toBanglaDigits('${slot.maxSelect}')}',
              ),
              style: menu.text(12.5, weight: FontWeight.w700, color: menu.palette.muted),
            ),
          ],
        ),
        if (!slot.single)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              slotRuleText(slot, bangla: bangla),
              style: menu.text(12.5, color: menu.palette.muted),
            ),
          ),
        const SizedBox(height: 10),
        for (final item in slot.items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SlotItemRow(
              item: item,
              single: slot.single,
              selected: picks.any((p) => p.slotId == slot.id && p.itemId == item.itemId),
              onTap: item.isAvailable ? () => onToggle(item) : null,
            ),
          ),
      ],
    );
  }
}

class _SlotItemRow extends StatelessWidget {
  const _SlotItemRow({required this.item, required this.single, required this.selected, required this.onTap});

  final ComboSlotItem item;
  final bool single;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final menu = context.menu;
    final bangla = menu.bangla;
    final extra = slotItemExtraText(item, bangla: bangla, currency: menu.currency);
    final qty = item.quantity > 1 ? '${bangla ? toBanglaDigits('${item.quantity}') : item.quantity} x ' : '';
    final off = onTap == null;
    final icon = single
        ? (selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded)
        : (selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded);
    return Semantics(
      button: true,
      selected: selected,
      enabled: !off,
      label: item.name(bangla: bangla),
      child: Material(
        color: selected ? menu.accent.withValues(alpha: 0.08) : menu.palette.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? menu.accent : menu.palette.line, width: selected ? 1.5 : 1),
            ),
            child: Row(
              children: [
                Icon(icon, size: 22, color: off ? menu.palette.line : (selected ? menu.accent : menu.palette.muted)),
                const SizedBox(width: 10),
                if ((item.imageUrl ?? '').isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: NetworkImageBox(url: item.imageUrl, width: 44, height: 44),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$qty${item.name(bangla: bangla)}',
                        style: menu.text(14.5, weight: FontWeight.w700, color: off ? menu.palette.muted : null),
                      ),
                      if (off)
                        Text(
                          pick(bangla, 'Not available now', 'এখন পাওয়া যাচ্ছে না'),
                          style: menu.text(12, color: menu.palette.closed),
                        ),
                    ],
                  ),
                ),
                if (extra.isNotEmpty)
                  Text(
                    extra,
                    style: withTabularFigures(menu.text(13, weight: FontWeight.w700, color: menu.palette.muted)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
