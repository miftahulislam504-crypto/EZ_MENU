import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logic/access.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/supabase/storage_service.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_providers.dart';
import '../menu/menu_models.dart';
import '../menu/menu_repository.dart';
import 'combo_logic.dart';
import 'combo_models.dart';
import 'promotions_repository.dart';
import 'widgets/promo_form_parts.dart';

/// Creates a combo or edits one.
class ComboEditScreen extends ConsumerWidget {
  const ComboEditScreen({super.key, this.comboId});

  final String? comboId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEdit = ref.watch(accessProfileProvider).has(Perm.operationsManage);
    final title = comboId == null ? 'New combo' : 'Edit combo';
    if (!canEdit) {
      return const AppPage(
        title: 'Combo',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot change combos',
          message: 'Ask the owner to give you the operations permission.',
        ),
      );
    }
    if (comboId == null) return _ComboForm(title: title, draft: ComboDraft());
    final async = ref.watch(combosProvider);
    return async.when(
      data: (list) {
        final found = list.where((c) => c.id == comboId).toList();
        if (found.isEmpty) {
          return AppPage(
            title: title,
            body: const EmptyState(icon: Icons.search_off_rounded, title: 'This combo could not be found'),
          );
        }
        return _ComboForm(title: title, draft: ComboDraft.from(found.first));
      },
      loading: () => AppPage(title: title, body: const SkeletonList(rows: 6)),
      error: (error, _) => AppPage(
        title: title,
        body: ErrorState(message: friendlyError(error), onRetry: () => ref.invalidate(combosProvider)),
      ),
    );
  }
}

class _ComboForm extends ConsumerStatefulWidget {
  const _ComboForm({required this.title, required this.draft});

  final String title;
  final ComboDraft draft;

  @override
  ConsumerState<_ComboForm> createState() => _ComboFormState();
}

class _ComboFormState extends ConsumerState<_ComboForm> {
  late final ComboDraft _d = widget.draft;
  late final TextEditingController _nameEn = TextEditingController(text: _d.nameEn);
  late final TextEditingController _nameBn = TextEditingController(text: _d.nameBn);
  late final TextEditingController _descEn = TextEditingController(text: _d.descriptionEn);
  late final TextEditingController _descBn = TextEditingController(text: _d.descriptionBn);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_nameEn, _nameBn, _descEn, _descBn]) {
      c.dispose();
    }
    super.dispose();
  }

  void _touch(VoidCallback change) => setState(() {
        change();
        _error = null;
      });

  Future<void> _save() async {
    _d
      ..nameEn = _nameEn.text
      ..nameBn = _nameBn.text
      ..descriptionEn = _descEn.text
      ..descriptionBn = _descBn.text;
    final problem = validateCombo(_d);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(promotionsRepositoryProvider).saveCombo(businessId, _d.id, _d.toRpc());
      ref.invalidate(combosProvider);
      if (!mounted) return;
      showToast(context, _d.isNew ? 'Combo created.' : 'Combo saved.');
      context.pop();
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addDishes(ComboSlotDraft slot) async {
    final picked = await pickDishes(
      context,
      selected: {for (final i in slot.items) i.itemId},
      title: 'Dishes for this choice',
    );
    if (picked == null) return;
    _touch(() {
      slot.items = [
        for (final i in slot.items)
          if (picked.contains(i.itemId)) i,
        for (final id in picked)
          if (!slot.items.any((i) => i.itemId == id)) ComboItemDraft(itemId: id),
      ];
      if (slot.maxSelect > slot.items.length) slot.maxSelect = slot.items.isEmpty ? 1 : slot.items.length;
      if (slot.minSelect > slot.maxSelect) slot.minSelect = slot.maxSelect;
    });
  }

  @override
  Widget build(BuildContext context) {
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final menu = ref.watch(menuItemsProvider).valueOrNull ?? const <MenuItem>[];
    final byId = {for (final i in menu) i.id: i};
    double priceOf(String id) => byId[id]?.price ?? 0;
    final listPrice = comboListPrice(_d, priceOf);
    final price = double.tryParse(_d.price.trim());
    final saving = price == null ? '' : savingText(listPrice, price, money);
    final text = context.textStyles;
    final palette = context.palette;
    final businessId = ref.watch(currentBusinessIdProvider);

    return AppPage(
      title: widget.title,
      subtitle: _d.isNew ? 'Bundle dishes into one deal' : null,
      bottomBar: StickyActionBar(
        child: AppButton(
          label: _d.isNew ? 'Create combo' : 'Save changes',
          icon: Icons.check_rounded,
          expand: true,
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'Basics',
            children: [
              if (businessId != null)
                ImagePickerField(
                  label: 'Photo',
                  imageUrl: _d.imageUrl,
                  businessId: businessId,
                  bucket: AppBucket.menu,
                  folder: 'combos',
                  onChanged: (url) => _touch(() => _d.imageUrl = url),
                ),
              BilingualFields(
                label: 'Combo name',
                englishController: _nameEn,
                banglaController: _nameBn,
                requireOne: true,
              ),
              BilingualFields(
                label: 'Description',
                englishController: _descEn,
                banglaController: _descBn,
                optional: true,
                maxLines: 2,
              ),
              SelectField<ComboKind>(
                label: 'Kind',
                value: _d.kind,
                options: [for (final k in ComboKind.values) SelectOption(value: k, label: k.label)],
                onChanged: (v) {
                  if (v != null) _touch(() => _d.kind = v);
                },
              ),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Price',
                      initialValue: _d.price,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                      suffix: Text(currency),
                      onChanged: (v) => _touch(() => _d.price = v),
                    ),
                  ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: AppTextField(
                      label: 'Serves',
                      initialValue: _d.serves,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      optional: true,
                      helper: 'People',
                      onChanged: (v) => _touch(() => _d.serves = v),
                    ),
                  ),
                ],
              ),
              if (_d.slots.isNotEmpty)
                Text(
                  saving.isEmpty
                      ? 'The default picks cost ${money(listPrice)} on their own.'
                      : 'The default picks cost ${money(listPrice)} on their own. $saving.',
                  style: text.bodySmall?.copyWith(color: palette.muted),
                ),
              SwitchRow(
                title: 'On the menu',
                subtitle: 'Turn off to hide it without deleting it.',
                value: _d.isActive,
                onChanged: (v) => _touch(() => _d.isActive = v),
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          SectionTitle(
            'Choices',
            trailing: TextButton.icon(
              onPressed: () => _touch(() => _d.slots.add(ComboSlotDraft())),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add a choice'),
            ),
          ),
          if (_d.slots.isEmpty)
            const EmptyState(
              icon: Icons.checklist_rounded,
              title: 'No choices yet',
              message: 'A choice is a step guests decide, such as "Choose a burger" or "Choose a drink".',
            ),
          for (var i = 0; i < _d.slots.length; i++)
            Padding(
              key: ObjectKey(_d.slots[i]),
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: _SlotCard(
                index: i,
                slot: _d.slots[i],
                byId: byId,
                money: money,
                currency: currency,
                onChanged: () => _touch(() {}),
                onAddDishes: () => _addDishes(_d.slots[i]),
                onRemove: () => _touch(() => _d.slots.removeAt(i)),
              ),
            ),
          const SizedBox(height: Sp.sm),
          FormSection(
            title: 'When',
            subtitle: 'Leave empty to offer it all the time.',
            children: [
              OrderTypesPicker(selected: _d.orderTypes, onChanged: (v) => _touch(() => _d.orderTypes = v)),
              DateTimeField(label: 'Starts', value: _d.startsAt, onChanged: (v) => _touch(() => _d.startsAt = v)),
              DateTimeField(label: 'Ends', value: _d.endsAt, onChanged: (v) => _touch(() => _d.endsAt = v)),
              DaysPicker(days: _d.days, onChanged: (v) => _touch(() => _d.days = v)),
              TimeWindowFields(
                from: _d.timeFrom,
                to: _d.timeTo,
                onChanged: (f, t) => _touch(() {
                  _d.timeFrom = f;
                  _d.timeTo = t;
                }),
              ),
              BranchesPicker(selected: _d.branchIds, onChanged: (v) => _touch(() => _d.branchIds = v)),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: Sp.md),
            Text(_error!, style: text.bodyMedium?.copyWith(color: palette.danger)),
          ],
          const SizedBox(height: Sp.lg),
        ],
      ),
    );
  }
}

class _SlotCard extends StatelessWidget {
  const _SlotCard({
    required this.index,
    required this.slot,
    required this.byId,
    required this.money,
    required this.currency,
    required this.onChanged,
    required this.onAddDishes,
    required this.onRemove,
  });

  final int index;
  final ComboSlotDraft slot;
  final Map<String, MenuItem> byId;
  final String Function(num) money;
  final String currency;
  final VoidCallback onChanged;
  final VoidCallback onAddDishes;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final text = context.textStyles;
    final palette = context.palette;
    final count = slot.items.length;

    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Choice ${index + 1}', style: text.titleSmall)),
              IconButton(tooltip: 'Remove choice', icon: const Icon(Icons.close_rounded), onPressed: onRemove),
            ],
          ),
          AppTextField(
            label: 'Name in English',
            initialValue: slot.nameEn,
            hint: 'Choose a drink',
            onChanged: (v) => slot.nameEn = v,
          ),
          const SizedBox(height: Sp.md),
          AppTextField(
            label: 'Name in Bangla',
            initialValue: slot.nameBn,
            optional: true,
            onChanged: (v) => slot.nameBn = v,
          ),
          const SizedBox(height: Sp.md),
          Row(
            children: [
              Expanded(
                child: _Stepper(
                  label: 'Fewest to pick',
                  value: slot.minSelect,
                  min: 0,
                  max: slot.maxSelect,
                  onChanged: (v) {
                    slot.minSelect = v;
                    onChanged();
                  },
                ),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: _Stepper(
                  label: 'Most to pick',
                  value: slot.maxSelect,
                  min: slot.minSelect < 1 ? 1 : slot.minSelect,
                  max: count < 1 ? 1 : count,
                  onChanged: (v) {
                    slot.maxSelect = v;
                    onChanged();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          if (slot.items.isEmpty)
            Text('No dishes in this choice yet.', style: text.bodySmall?.copyWith(color: palette.muted)),
          for (final item in slot.items)
            _ItemRow(
              key: ObjectKey(item),
              item: item,
              dish: byId[item.itemId],
              money: money,
              currency: currency,
              onChanged: onChanged,
              onRemove: () {
                slot.items.remove(item);
                if (slot.maxSelect > slot.items.length) slot.maxSelect = slot.items.isEmpty ? 1 : slot.items.length;
                if (slot.minSelect > slot.maxSelect) slot.minSelect = slot.maxSelect;
                onChanged();
              },
              onMakeDefault: () {
                for (final other in slot.items) {
                  other.isDefault = identical(other, item) ? !other.isDefault : false;
                }
                onChanged();
              },
            ),
          const SizedBox(height: Sp.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(
              label: slot.items.isEmpty ? 'Add dishes' : 'Change dishes',
              icon: Icons.add_rounded,
              kind: AppButtonKind.tonal,
              onPressed: onAddDishes,
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({
    super.key,
    required this.item,
    required this.dish,
    required this.money,
    required this.currency,
    required this.onChanged,
    required this.onRemove,
    required this.onMakeDefault,
  });

  final ComboItemDraft item;
  final MenuItem? dish;
  final String Function(num) money;
  final String currency;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  final VoidCallback onMakeDefault;

  @override
  Widget build(BuildContext context) {
    final text = context.textStyles;
    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: Sp.sm),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: palette.paper,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dish?.displayName ?? 'Removed dish', style: text.titleSmall),
                    if (dish != null) Text(money(dish!.price), style: text.bodySmall?.copyWith(color: palette.muted)),
                  ],
                ),
              ),
              IconButton(
                tooltip: item.isDefault ? 'Default pick' : 'Make this the default pick',
                icon: Icon(item.isDefault ? Icons.star_rounded : Icons.star_outline_rounded),
                onPressed: onMakeDefault,
              ),
              IconButton(tooltip: 'Remove dish', icon: const Icon(Icons.close_rounded), onPressed: onRemove),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: _Stepper(
                  label: 'Quantity',
                  value: item.quantity,
                  min: 1,
                  max: 20,
                  onChanged: (v) {
                    item.quantity = v;
                    onChanged();
                  },
                ),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: AppTextField(
                  label: 'Extra price',
                  initialValue: item.extraPrice,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  suffix: Text(currency),
                  optional: true,
                  onChanged: (v) {
                    item.extraPrice = v;
                    onChanged();
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A label with minus and plus buttons around a number.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.min, required this.max, required this.onChanged});

  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = context.textStyles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        const SizedBox(height: Sp.xs),
        Row(
          children: [
            IconButton.outlined(
              tooltip: 'Less',
              icon: const Icon(Icons.remove_rounded),
              onPressed: value > min ? () => onChanged(value - 1) : null,
            ),
            SizedBox(width: 36, child: Center(child: Text('$value', style: text.titleMedium))),
            IconButton.outlined(
              tooltip: 'More',
              icon: const Icon(Icons.add_rounded),
              onPressed: value < max ? () => onChanged(value + 1) : null,
            ),
          ],
        ),
      ],
    );
  }
}
