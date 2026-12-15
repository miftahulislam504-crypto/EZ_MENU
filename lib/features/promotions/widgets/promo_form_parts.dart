import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logic/localized.dart';
import '../../../core/session/models.dart';
import '../../../core/session/session_providers.dart';
import '../../../core/widgets/widgets.dart';
import '../../customers/customer_models.dart';
import '../../customers/customers_repository.dart';
import '../../growth/growth_format.dart';
import '../../menu/menu_models.dart';
import '../../menu/menu_repository.dart';
import '../promotion_logic.dart';
import '../promotion_models.dart';

/// Chips for Monday to Sunday. Nothing chosen means every day.
class DaysPicker extends StatelessWidget {
  const DaysPicker({super.key, required this.days, required this.onChanged});

  final Set<int> days;
  final ValueChanged<Set<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Days', optional: true),
        const SizedBox(height: Sp.sm),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            for (var d = 1; d <= 7; d++)
              FilterChip(
                label: Text(weekdayShort(d)),
                selected: days.contains(d),
                onSelected: (on) => onChanged(on ? {...days, d} : ({...days}..remove(d))),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Text(
            days.isEmpty ? 'Every day' : daysText([...days]),
            style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
          ),
        ),
      ],
    );
  }
}

/// Chips for dine-in, takeaway and delivery.
class OrderTypesPicker extends StatelessWidget {
  const OrderTypesPicker({super.key, required this.selected, required this.onChanged});

  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Order types'),
        const SizedBox(height: Sp.sm),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            for (final t in orderTypeKeys)
              FilterChip(
                label: Text(orderTypeName(t)),
                selected: selected.contains(t),
                onSelected: (on) => onChanged(on ? {...selected, t} : ({...selected}..remove(t))),
              ),
          ],
        ),
      ],
    );
  }
}

/// A start and an end time of day, both or neither.
class TimeWindowFields extends StatelessWidget {
  const TimeWindowFields({super.key, required this.from, required this.to, required this.onChanged});

  final String? from;
  final String? to;
  final void Function(String? from, String? to) onChanged;

  TimeOfDay? _parse(String? hhmm) {
    if (hhmm == null) return null;
    final parts = hhmm.split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    return h == null || m == null ? null : TimeOfDay(hour: h, minute: m);
  }

  String _format(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pick(BuildContext context, bool isFrom) async {
    final initial = _parse(isFrom ? from : to) ?? TimeOfDay(hour: isFrom ? 12 : 15, minute: 0);
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null) return;
    final value = _format(picked);
    onChanged(isFrom ? value : (from ?? '00:00'), isFrom ? (to ?? '23:59') : value);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Time of day', optional: true),
        const SizedBox(height: Sp.sm),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(context, true),
                icon: const Icon(Icons.schedule_rounded),
                label: Text(from == null ? 'From' : timeText(from)),
              ),
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(context, false),
                icon: const Icon(Icons.schedule_rounded),
                label: Text(to == null ? 'Until' : timeText(to)),
              ),
            ),
            if (from != null || to != null)
              IconButton(
                tooltip: 'Clear the time window',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => onChanged(null, null),
              ),
          ],
        ),
      ],
    );
  }
}

/// A date and time button with a clear action.
class DateTimeField extends StatelessWidget {
  const DateTimeField({super.key, required this.label, required this.value, required this.onChanged});

  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: value ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value ?? DateTime(now.year, now.month, now.day, 0, 0)),
    );
    if (time == null) return;
    onChanged(DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label, optional: true),
        const SizedBox(height: Sp.sm),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(context),
                icon: const Icon(Icons.event_outlined),
                label: Text(value == null ? 'Not set' : shortDateTime(value!)),
              ),
            ),
            if (value != null)
              IconButton(
                tooltip: 'Clear $label',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => onChanged(null),
              ),
          ],
        ),
      ],
    );
  }
}

/// Branch chips. Nothing chosen means every branch.
class BranchesPicker extends ConsumerWidget {
  const BranchesPicker({super.key, required this.selected, required this.onChanged});

  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branches = ref.watch(accessibleBranchesProvider).valueOrNull ?? const <Branch>[];
    if (branches.length < 2) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Branches', optional: true),
        const SizedBox(height: Sp.sm),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            for (final b in branches)
              FilterChip(
                label: Text(dashboardName(b.nameEn, b.nameBn)),
                selected: selected.contains(b.id),
                onSelected: (on) => onChanged(on ? {...selected, b.id} : ({...selected}..remove(b.id))),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Text(
            selected.isEmpty ? 'All branches' : '${plural(selected.length, 'branch', 'branches')} chosen',
            style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
          ),
        ),
      ],
    );
  }
}

/// Opens a sheet to choose dishes. Returns the chosen ids, or null if closed.
Future<Set<String>?> pickDishes(
  BuildContext context, {
  required Set<String> selected,
  bool single = false,
  Set<String> hidden = const {},
  String title = 'Choose dishes',
}) {
  return showAppSheet<Set<String>>(
    context,
    title: title,
    builder: (_) => _DishPicker(selected: selected, single: single, hidden: hidden),
  );
}

class _DishPicker extends ConsumerStatefulWidget {
  const _DishPicker({required this.selected, required this.single, required this.hidden});

  final Set<String> selected;
  final bool single;
  final Set<String> hidden;

  @override
  ConsumerState<_DishPicker> createState() => _DishPickerState();
}

class _DishPickerState extends ConsumerState<_DishPicker> {
  late final Set<String> _chosen = {...widget.selected};
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(menuItemsProvider);
    final categories = ref.watch(menuCategoriesProvider).valueOrNull ?? const <MenuCategory>[];
    final names = {for (final c in categories) c.id: dashboardName(c.nameEn, c.nameBn)};
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
            child: AppTextField(
              label: 'Search',
              prefixIcon: Icons.search_rounded,
              onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: AsyncValueView<List<MenuItem>>(
              value: items,
              data: (all) {
                final list = [
                  for (final i in all)
                    if (!i.isDeleted &&
                        !widget.hidden.contains(i.id) &&
                        (_search.isEmpty ||
                            (i.nameEn ?? '').toLowerCase().contains(_search) ||
                            (i.nameBn ?? '').toLowerCase().contains(_search)))
                      i,
                ];
                if (list.isEmpty) {
                  return const EmptyState(icon: Icons.restaurant_menu_rounded, title: 'No dishes found');
                }
                return ListView.builder(
                  padding: const EdgeInsets.all(Sp.lg),
                  itemCount: list.length,
                  itemBuilder: (context, index) {
                    final i = list[index];
                    final on = _chosen.contains(i.id);
                    return CheckboxListTile(
                      value: on,
                      title: Text(dashboardName(i.nameEn, i.nameBn)),
                      subtitle: Text(names[i.categoryId] ?? ''),
                      onChanged: (v) => setState(() {
                        if (widget.single) {
                          _chosen
                            ..clear()
                            ..add(i.id);
                        } else if (v == true) {
                          _chosen.add(i.id);
                        } else {
                          _chosen.remove(i.id);
                        }
                      }),
                    );
                  },
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(Sp.lg),
            child: AppButton(
              label: widget.single ? 'Use this dish' : 'Done, ${_chosen.length} chosen',
              expand: true,
              onPressed: () => Navigator.of(context).pop(_chosen),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens a sheet to choose categories. Returns the chosen ids, or null.
Future<Set<String>?> pickCategories(BuildContext context, {required Set<String> selected}) {
  return showAppSheet<Set<String>>(
    context,
    title: 'Choose categories',
    builder: (_) => _CategoryPicker(selected: selected),
  );
}

class _CategoryPicker extends ConsumerStatefulWidget {
  const _CategoryPicker({required this.selected});

  final Set<String> selected;

  @override
  ConsumerState<_CategoryPicker> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends ConsumerState<_CategoryPicker> {
  late final Set<String> _chosen = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(menuCategoriesProvider);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.6,
      child: Column(
        children: [
          Expanded(
            child: AsyncValueView<List<MenuCategory>>(
              value: categories,
              data: (all) {
                final list = [for (final c in all) if (!c.isDeleted) c];
                if (list.isEmpty) {
                  return const EmptyState(icon: Icons.category_outlined, title: 'No categories yet');
                }
                return ListView(
                  padding: const EdgeInsets.all(Sp.lg),
                  children: [
                    for (final c in list)
                      CheckboxListTile(
                        value: _chosen.contains(c.id),
                        title: Text(dashboardName(c.nameEn, c.nameBn)),
                        onChanged: (v) => setState(() => v == true ? _chosen.add(c.id) : _chosen.remove(c.id)),
                      ),
                  ],
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(Sp.lg),
            child: AppButton(
              label: 'Done, ${_chosen.length} chosen',
              expand: true,
              onPressed: () => Navigator.of(context).pop(_chosen),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens a sheet to search and choose guests. Returns the chosen guests.
Future<List<PromoCustomer>?> pickCustomers(BuildContext context, {required List<PromoCustomer> selected}) {
  return showAppSheet<List<PromoCustomer>>(
    context,
    title: 'Choose guests',
    builder: (_) => _CustomerPicker(selected: selected),
  );
}

class _CustomerPicker extends ConsumerStatefulWidget {
  const _CustomerPicker({required this.selected});

  final List<PromoCustomer> selected;

  @override
  ConsumerState<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends ConsumerState<_CustomerPicker> {
  late final Map<String, PromoCustomer> _chosen = {for (final c in widget.selected) c.id: c};
  List<CustomerRow> _results = const [];
  bool _loading = false;
  String? _error;

  Future<void> _search(String text) async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null || text.trim().length < 2) {
      setState(() => _results = const []);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref.read(customersRepositoryProvider).list(businessId, search: text.trim(), limit: 20);
      if (mounted) {
        setState(() {
          _results = page.customers;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Guests could not be searched. Check your connection and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
            child: AppTextField(
              label: 'Search guests',
              hint: 'Name or phone number, at least 2 letters',
              prefixIcon: Icons.search_rounded,
              onChanged: _search,
            ),
          ),
          if (_chosen.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
              child: Wrap(
                spacing: Sp.sm,
                runSpacing: Sp.sm,
                children: [
                  for (final c in _chosen.values)
                    InputChip(label: Text(c.label), onDeleted: () => setState(() => _chosen.remove(c.id))),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const LoadingView()
                : _error != null
                    ? ErrorState(message: _error!)
                    : ListView(
                        padding: const EdgeInsets.all(Sp.lg),
                        children: [
                          for (final r in _results)
                            CheckboxListTile(
                              value: _chosen.containsKey(r.id),
                              title: Text(r.displayName),
                              subtitle: Text(r.phone ?? ''),
                              onChanged: (v) => setState(() {
                                if (v == true) {
                                  _chosen[r.id] = PromoCustomer(id: r.id, name: r.name, phone: r.phone);
                                } else {
                                  _chosen.remove(r.id);
                                }
                              }),
                            ),
                        ],
                      ),
          ),
          Padding(
            padding: const EdgeInsets.all(Sp.lg),
            child: AppButton(
              label: 'Done, ${_chosen.length} chosen',
              expand: true,
              onPressed: () => Navigator.of(context).pop(_chosen.values.toList()),
            ),
          ),
        ],
      ),
    );
  }
}
