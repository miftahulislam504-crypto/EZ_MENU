import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import 'kitchen_models.dart';
import 'kitchen_providers.dart';
import 'kitchen_repository.dart';

/// Kitchen stations (Grill, Drinks, Bakery) and the menu categories each one
/// prepares. With stations set up, a dish goes to the right screen by itself.
class KitchenSetupScreen extends ConsumerWidget {
  const KitchenSetupScreen({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    try {
      await ref.refresh(kitchenSetupProvider.future);
      ref.invalidate(kitchenBoardProvider);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branch = ref.watch(selectedBranchProvider);
    final async = ref.watch(kitchenSetupProvider);
    return AppPage(
      title: 'Kitchen stations',
      subtitle: branch == null ? null : (branch.nameEn ?? branch.nameBn),
      scroll: false,
      floatingActionButton: branch == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _edit(context, ref, branch.id, null, async.valueOrNull),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add station'),
            ),
      body: AsyncValueView<KitchenSetup>(
        value: async,
        onRetry: () => _refresh(ref),
        loading: const SkeletonList(rows: 4),
        data: (setup) {
          if (branch == null) {
            return const EmptyState(
              icon: Icons.storefront_outlined,
              title: 'No branch to show',
              message: 'Stations belong to a branch.',
            );
          }
          if (setup.stations.isEmpty) {
            return EmptyState(
              icon: Icons.soup_kitchen_outlined,
              title: 'No stations yet',
              message:
                  'Without stations every dish shows on one kitchen screen. Add one for each place that cooks, such as Grill or Drinks.',
              actionLabel: 'Add station',
              onAction: () => _edit(context, ref, branch.id, null, setup),
            );
          }
          final names = {for (final c in setup.categories) c.id: c.name};
          return RefreshIndicator(
            onRefresh: () => _refresh(ref),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 96),
              children: [
                ListGroup(
                  children: [
                    for (final s in setup.stations)
                      ListRow(
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: Color(parseHexColor(s.color)),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.soup_kitchen_outlined, color: Colors.white, size: 20),
                        ),
                        title: s.name,
                        subtitle: s.categoryIds.isEmpty
                            ? 'No categories yet'
                            : s.categoryIds.map((id) => names[id] ?? 'Category').join(', '),
                        trailing: s.isActive ? null : const StatusPill('Off'),
                        onTap: () => _edit(context, ref, branch.id, s, setup),
                      ),
                  ],
                ),
                Text(
                  'A category goes to one station per branch. Dishes in a category without a station show on every screen.',
                  style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    String branchId,
    KitchenStation? station,
    KitchenSetup? setup,
  ) async {
    final changed = await showAppSheet<bool>(
      context,
      title: station == null ? 'Add station' : 'Edit station',
      builder: (_) => _StationForm(
        branchId: branchId,
        station: station,
        setup: setup ?? const KitchenSetup(),
        nextOrder: (setup?.stations.length ?? 0),
      ),
    );
    if (changed == true) await _refresh(ref);
  }
}

class _StationForm extends ConsumerStatefulWidget {
  const _StationForm({
    required this.branchId,
    required this.station,
    required this.setup,
    required this.nextOrder,
  });

  final String branchId;
  final KitchenStation? station;
  final KitchenSetup setup;
  final int nextOrder;

  @override
  ConsumerState<_StationForm> createState() => _StationFormState();
}

class _StationFormState extends ConsumerState<_StationForm> {
  late final TextEditingController _en = TextEditingController(text: widget.station?.nameEn ?? '');
  late final TextEditingController _bn = TextEditingController(text: widget.station?.nameBn ?? '');
  late String _color = widget.station?.color ?? stationColors.first;
  late bool _active = widget.station?.isActive ?? true;
  late final Set<String> _categories = {...?widget.station?.categoryIds};
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _en.dispose();
    _bn.dispose();
    super.dispose();
  }

  /// The station that already has [categoryId], when it is not this one.
  String? _takenBy(String categoryId) {
    for (final s in widget.setup.stations) {
      if (s.id != widget.station?.id && s.categoryIds.contains(categoryId)) return s.name;
    }
    return null;
  }

  Future<void> _save() async {
    if (_en.text.trim().isEmpty && _bn.text.trim().isEmpty) {
      setState(() => _error = 'Enter a name in English or Bangla.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(kitchenRepositoryProvider);
    try {
      final id = await repo.saveStation(
        id: widget.station?.id,
        branchId: widget.branchId,
        nameEn: _en.text,
        nameBn: _bn.text,
        color: _color,
        isActive: _active,
        sortOrder: widget.station?.sortOrder ?? widget.nextOrder,
      );
      if (_categories.isNotEmpty || widget.station != null) {
        await repo.setStationCategories(id, _categories.toList());
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _delete() async {
    final station = widget.station;
    if (station == null) return;
    final ok = await confirmAction(
      context,
      title: 'Delete ${station.name}?',
      message: 'Its categories show on every kitchen screen again. Past orders are not changed.',
      confirmLabel: 'Delete station',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(kitchenRepositoryProvider).deleteStation(station.id);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final exists = widget.station != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BilingualFields(
            label: 'Station name',
            englishController: _en,
            banglaController: _bn,
            requireOne: true,
          ),
          const SizedBox(height: Sp.lg),
          const FieldLabel('Colour on the ticket'),
          const SizedBox(height: Sp.sm),
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              for (final c in stationColors)
                Semantics(
                  button: true,
                  selected: c == _color,
                  label: 'Colour $c',
                  child: GestureDetector(
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Color(parseHexColor(c)),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: c == _color ? context.colors.onSurface : Colors.transparent,
                          width: 3,
                        ),
                      ),
                      child: c == _color ? const Icon(Icons.check_rounded, color: Colors.white, size: 18) : null,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          SwitchRow(
            title: 'Station is on',
            subtitle: 'A station that is off is hidden from the kitchen screen.',
            value: _active,
            onChanged: (v) => setState(() => _active = v),
          ),
          const SizedBox(height: Sp.md),
          const FieldLabel('Categories this station prepares'),
          const SizedBox(height: Sp.sm),
          if (widget.setup.categories.isEmpty)
            Text(
              'Add menu categories first.',
              style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
            )
          else
            Wrap(
              spacing: Sp.sm,
              runSpacing: Sp.sm,
              children: [
                for (final c in widget.setup.categories)
                  FilterChip(
                    label: Text(
                      _takenBy(c.id) == null || _categories.contains(c.id)
                          ? c.name
                          : '${c.name} (${_takenBy(c.id)})',
                    ),
                    selected: _categories.contains(c.id),
                    onSelected: (on) => setState(() {
                      if (on) {
                        _categories.add(c.id);
                      } else {
                        _categories.remove(c.id);
                      }
                    }),
                  ),
              ],
            ),
          if (_error != null) ...[
            const SizedBox(height: Sp.md),
            Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
          ],
          const SizedBox(height: Sp.xl),
          AppButton(
            label: exists ? 'Save station' : 'Add station',
            expand: true,
            loading: _saving,
            onPressed: _save,
          ),
          if (exists) ...[
            const SizedBox(height: Sp.sm),
            AppButton(
              label: 'Delete station',
              kind: AppButtonKind.text,
              expand: true,
              onPressed: _saving ? null : _delete,
            ),
          ],
        ],
      ),
    );
  }
}
