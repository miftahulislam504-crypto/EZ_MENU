import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/cart_logic.dart';
import '../../ordering/growth_logic.dart';
import '../../ordering/growth_models.dart';
import '../../public_menu/public_menu_logic.dart';
import '../../public_menu/public_menu_models.dart';
import '../staff_order_flow.dart';

/// The menu as staff use it to take an order: search, category chips and one
/// row per dish with a quick add button. A dish with sizes or extras opens its
/// choices first. Combos and set menus, when the branch sells any, sit in a
/// section of their own above the dishes.
class StaffDishPicker extends StatefulWidget {
  const StaffDishPicker({
    super.key,
    required this.menu,
    required this.lines,
    required this.currency,
    required this.onAdd,
    required this.onLess,
    this.combos = const <PublicCombo>[],
    this.onAddCombo,
    this.onLessCombo,
    this.padding = const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xxl),
  });

  final PublicMenuData menu;
  final List<CartLine> lines;
  final String currency;

  /// A dish was tapped: add it (or open its choices).
  final ValueChanged<PublicItem> onAdd;

  /// Minus on a dish that is already on the order.
  final ValueChanged<PublicItem> onLess;

  /// Combos that can be ordered now, and what to do when one is tapped (add it,
  /// or open its choices) or lowered.
  final List<PublicCombo> combos;
  final ValueChanged<PublicCombo>? onAddCombo;
  final ValueChanged<PublicCombo>? onLessCombo;
  final EdgeInsetsGeometry padding;

  @override
  State<StaffDishPicker> createState() => _StaffDishPickerState();
}

class _StaffDishPickerState extends State<StaffDishPicker> {
  /// The chip that shows only the combos.
  static const String _combosChip = '__combos';

  final TextEditingController _search = TextEditingController();
  String _query = '';
  String? _rootId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = buildSections(widget.menu, bangla: false, query: _query);
    final roots = buildRoots(widget.menu, all, bangla: false);
    final onlyCombos = _rootId == _combosChip;
    final sections = _rootId == null
        ? all
        : (onlyCombos ? const <MenuSection>[] : [for (final s in all) if (s.rootId == _rootId) s]);
    final combos = _rootId == null || onlyCombos
        ? [for (final c in widget.combos) if (_comboMatches(c, _query)) c]
        : const <PublicCombo>[];
    final rows = <Object>[];
    if (combos.isNotEmpty) {
      rows.add(_comboHeading);
      rows.addAll(combos);
    }
    for (final section in sections) {
      rows.add(section);
      rows.addAll(section.items);
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.sm),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: 'Search dishes',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    ),
            ),
          ),
        ),
        if (roots.length > 1 || widget.combos.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
              children: [
                _RootChip(label: 'All', selected: _rootId == null, onTap: () => setState(() => _rootId = null)),
                if (widget.combos.isNotEmpty)
                  _RootChip(
                    label: 'Combos',
                    selected: onlyCombos,
                    onTap: () => setState(() => _rootId = _combosChip),
                  ),
                for (final root in roots)
                  _RootChip(
                    label: root.title,
                    selected: _rootId == root.id,
                    onTap: () => setState(() => _rootId = root.id),
                  ),
              ],
            ),
          ),
        Expanded(
          child: rows.isEmpty
              ? EmptyState(
                  icon: Icons.search_off_rounded,
                  title: _query.isEmpty ? 'No dishes on the menu yet' : 'No dish matches "$_query"',
                  message: _query.isEmpty ? 'Add dishes in the Menu tab, then come back.' : 'Try another word.',
                )
              : ListView.builder(
                  padding: widget.padding,
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    if (row == _comboHeading) return const _SectionHeader(_comboHeading, null);
                    if (row is MenuSection) return _SectionHeader(row.title, row.parentTitle);
                    if (row is PublicCombo) {
                      return _ComboRow(
                        combo: row,
                        count: staffCountOf(widget.lines, row.id),
                        currency: widget.currency,
                        onAdd: () => widget.onAddCombo?.call(row),
                        onLess: () => widget.onLessCombo?.call(row),
                      );
                    }
                    final item = row as PublicItem;
                    return _DishRow(
                      item: item,
                      count: staffCountOf(widget.lines, item.id),
                      currency: widget.currency,
                      onAdd: () => widget.onAdd(item),
                      onLess: () => widget.onLess(item),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

const String _comboHeading = 'Combos and set menus';

/// A combo is found by its name in either language.
bool _comboMatches(PublicCombo combo, String query) {
  final text = query.trim().toLowerCase();
  if (text.isEmpty) return true;
  return combo.name(bangla: false).toLowerCase().contains(text) ||
      combo.name(bangla: true).toLowerCase().contains(text);
}

class _RootChip extends StatelessWidget {
  const _RootChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: Sp.sm),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title, this.parent);

  final String title;
  final String? parent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, Sp.lg, 2, Sp.sm),
      child: Text(
        parent == null ? title : '$parent  /  $title',
        style: context.textStyles.titleSmall?.copyWith(color: context.palette.muted),
      ),
    );
  }
}

class _DishRow extends StatelessWidget {
  const _DishRow({
    required this.item,
    required this.count,
    required this.currency,
    required this.onAdd,
    required this.onLess,
  });

  final PublicItem item;
  final int count;
  final String currency;
  final VoidCallback onAdd;
  final VoidCallback onLess;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final blocked = availabilityLabel(item, bangla: false);
    final hasChoices = item.optionGroups.any((g) => g.options.isNotEmpty);
    final price = formatPriceDisplay(priceDisplay(item), currency: currency, bangla: false);
    final summary = itemSummary(item, bangla: false);
    final subtitle = [
      price,
      if (hasChoices) 'Choices',
      ?summary,
    ].join('  -  ');

    return Container(
      margin: const EdgeInsets.only(bottom: Sp.sm),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.control),
        border: Border.all(color: count > 0 ? context.colors.primary : palette.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.control),
        onTap: blocked == null ? onAdd : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      itemDisplayName(item, bangla: false),
                      style: context.textStyles.titleSmall?.copyWith(color: blocked == null ? null : palette.muted),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              if (blocked != null)
                StatusPill(blocked, tone: PillTone.danger)
              else if (count == 0)
                IconButton.filledTonal(
                  tooltip: 'Add ${itemDisplayName(item, bangla: false)}',
                  icon: const Icon(Icons.add_rounded),
                  onPressed: onAdd,
                )
              else
                StaffMiniStepper(count: count, onLess: onLess, onMore: onAdd),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComboRow extends StatelessWidget {
  const _ComboRow({
    required this.combo,
    required this.count,
    required this.currency,
    required this.onAdd,
    required this.onLess,
  });

  final PublicCombo combo;
  final int count;
  final String currency;
  final VoidCallback onAdd;
  final VoidCallback onLess;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = combo.name(bangla: false);
    final saving = comboSavingText(combo, bangla: false, currency: currency);
    final subtitle = [
      formatMoney(combo.price, currency: currency),
      if (!combo.needsNoChoice) 'Choices',
      if (saving.isNotEmpty) saving,
    ].join('  -  ');

    return Container(
      margin: const EdgeInsets.only(bottom: Sp.sm),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.control),
        border: Border.all(color: count > 0 ? context.colors.primary : palette.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.control),
        onTap: onAdd,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: context.textStyles.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              if (count == 0)
                IconButton.filledTonal(
                  tooltip: 'Add $name',
                  icon: const Icon(Icons.add_rounded),
                  onPressed: onAdd,
                )
              else
                StaffMiniStepper(count: count, onLess: onLess, onMore: onAdd),
            ],
          ),
        ),
      ),
    );
  }
}

/// Minus, the number and plus, for a dish or a line already on the order.
class StaffMiniStepper extends StatelessWidget {
  const StaffMiniStepper({super.key, required this.count, required this.onLess, required this.onMore});

  final int count;
  final VoidCallback onLess;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.outlined(
          tooltip: 'One less',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove_rounded),
          onPressed: onLess,
        ),
        SizedBox(
          width: 34,
          child: Text(
            '$count',
            textAlign: TextAlign.center,
            style: withTabularFigures(context.textStyles.titleMedium!),
          ),
        ),
        IconButton.filled(
          tooltip: 'One more',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_rounded),
          onPressed: onMore,
        ),
      ],
    );
  }
}
