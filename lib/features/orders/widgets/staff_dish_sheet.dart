import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/cart_builders.dart';
import '../../ordering/cart_logic.dart';
import '../../public_menu/public_menu_logic.dart';
import '../../public_menu/public_menu_models.dart';
import '../../tables/widgets/count_stepper.dart';

/// Opens the choices of one dish (size, extras, a note, how many) and returns
/// the line to put on the order, or null when dismissed.
Future<CartLine?> showStaffDishSheet(
  BuildContext context, {
  required PublicItem item,
  required String currency,
}) {
  return showAppSheet<CartLine>(
    context,
    title: itemDisplayName(item, bangla: false),
    builder: (sheetContext) => _DishSheetBody(item: item, currency: currency),
  );
}

class _DishSheetBody extends StatefulWidget {
  const _DishSheetBody({required this.item, required this.currency});

  final PublicItem item;
  final String currency;

  @override
  State<_DishSheetBody> createState() => _DishSheetBodyState();
}

class _DishSheetBodyState extends State<_DishSheetBody> {
  late Map<String, Set<String>> _selections = initialSelections(widget.item);
  final TextEditingController _note = TextEditingController();
  int _quantity = 1;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _toggle(PublicOptionGroup group, String optionId) {
    setState(() => _selections = toggleOption(_selections, group, optionId));
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final palette = context.palette;
    final groups = [for (final g in item.optionGroups) if (g.options.isNotEmpty) g];
    final breakdown = priceFor(item, _selections);
    final byId = {for (final g in groups) g.id: g};

    String? problem;
    for (final issue in breakdown.issues) {
      final group = byId[issue.groupId];
      if (group != null) {
        problem = selectionProblemText(issue, group, bangla: false);
        break;
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (itemSummary(item, bangla: false) != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(
                itemSummary(item, bangla: false)!,
                style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
              ),
            ),
          for (final group in groups) ...[
            _GroupView(
              group: group,
              selected: _selections[group.id] ?? const <String>{},
              currency: widget.currency,
              onToggle: (id) => _toggle(group, id),
            ),
            const SizedBox(height: Sp.lg),
          ],
          AppTextField(
            label: 'Note for the kitchen',
            optional: true,
            controller: _note,
            maxLength: 300,
            textCapitalization: TextCapitalization.sentences,
            hint: 'For example: no onion',
          ),
          const SizedBox(height: Sp.lg),
          Row(
            children: [
              Expanded(
                child: Text('Quantity', style: context.textStyles.titleSmall),
              ),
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
            label: 'Add to order - ${formatMoney(breakdown.lineTotal(_quantity), currency: widget.currency)}',
            icon: Icons.add_rounded,
            expand: true,
            onPressed: breakdown.isValid
                ? () => Navigator.of(context).pop(
                      cartLineFor(item, _selections, quantity: _quantity, note: _note.text),
                    )
                : null,
          ),
        ],
      ),
    );
  }
}

class _GroupView extends StatelessWidget {
  const _GroupView({
    required this.group,
    required this.selected,
    required this.currency,
    required this.onToggle,
  });

  final PublicOptionGroup group;
  final Set<String> selected;
  final String currency;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(child: Text(groupDisplayName(group, bangla: false), style: context.textStyles.titleSmall)),
            Text(
              groupRuleText(group, bangla: false),
              style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
            ),
          ],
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
              for (var i = 0; i < group.options.length; i++) ...[
                if (i > 0) Divider(height: 1, color: palette.line),
                _OptionRow(
                  option: group.options[i],
                  group: group,
                  chosen: selected.contains(group.options[i].id),
                  currency: currency,
                  onTap: () => onToggle(group.options[i].id),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.option,
    required this.group,
    required this.chosen,
    required this.currency,
    required this.onTap,
  });

  final PublicOption option;
  final PublicOptionGroup group;
  final bool chosen;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final price = optionPriceText(option, group, currency: currency, bangla: false);
    final enabled = option.isAvailable;
    final icon = group.multiple
        ? (chosen ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded)
        : (chosen ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded);
    return InkWell(
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
        child: Row(
          children: [
            Icon(icon, color: chosen ? scheme.primary : palette.muted),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Text(
                optionDisplayName(option, bangla: false),
                style: context.textStyles.bodyLarge?.copyWith(color: enabled ? null : palette.muted),
              ),
            ),
            if (!enabled)
              Text('Not available', style: context.textStyles.bodySmall?.copyWith(color: palette.danger))
            else if (price.isNotEmpty)
              Text(price, style: context.textStyles.bodyMedium?.copyWith(color: palette.muted)),
          ],
        ),
      ),
    );
  }
}
