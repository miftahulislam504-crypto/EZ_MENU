import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../shell/branch_switcher.dart';
import 'table_logic.dart';
import 'table_models.dart';
import 'tables_providers.dart';
import 'tables_repository.dart';
import 'widgets/count_stepper.dart';
import 'widgets/floor_plan_view.dart';
import 'widgets/floor_sheet.dart';

/// Where the tables stand: floors, and a grid to place each table on.
///
/// Changes are kept on the screen until "Save layout" is pressed, so a
/// half-finished rearrangement never reaches the staff on the floor.
class FloorSetupScreen extends ConsumerStatefulWidget {
  const FloorSetupScreen({super.key});

  @override
  ConsumerState<FloorSetupScreen> createState() => _FloorSetupScreenState();
}

class _FloorSetupScreenState extends ConsumerState<FloorSetupScreen> {
  String? _floorId;
  String? _selectedId;
  final Map<String, Placement> _edits = <String, Placement>{};
  bool _saving = false;

  Map<String, Placement> _current(TableBoard board) => {...placementsOf(board.tables), ..._edits};

  Set<String> _changed(TableBoard board) => changedPlacements(placementsOf(board.tables), _current(board));

  FloorInfo? _floorOf(TableBoard board) {
    if (board.floors.isEmpty) return null;
    for (final f in board.floors) {
      if (f.id == _floorId) return f;
    }
    return board.floors.first;
  }

  TableInfo? _selectedOf(TableBoard board) {
    for (final t in board.tables) {
      if (t.id == _selectedId) return t;
    }
    return null;
  }

  Future<void> _refresh() async {
    try {
      await ref.refresh(tableBoardProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  void _toast(String message, {bool error = true}) => showToast(context, message, isError: error);

  // ---- editing the plan ---------------------------------------------------------------------

  void _put(TableBoard board, FloorInfo floor, String id, int x, int y) {
    final current = _current(board);
    final base = current[id];
    if (base == null) return;
    final next = base.copyWith(floorId: floor.id, x: x, y: y);
    if (!canPlace(current, floor, id, next)) {
      _toast('That spot is taken, or the table does not fit there.');
      return;
    }
    setState(() {
      _edits[id] = next;
      _selectedId = id;
    });
  }

  void _tapCell(TableBoard board, FloorInfo floor, int x, int y) {
    final id = _selectedId;
    if (id == null) {
      _toast('Select a table first, then tap an empty cell.', error: false);
      return;
    }
    _put(board, floor, id, x, y);
  }

  void _reshape(TableBoard board, FloorInfo floor, String id, Placement next) {
    final current = _current(board);
    if (next.isPlaced && !canPlace(current, floor, id, next)) {
      _toast('There is no room for that size here.');
      return;
    }
    setState(() => _edits[id] = next);
  }

  void _takeOff(TableBoard board, String id) {
    final base = _current(board)[id];
    if (base == null) return;
    setState(() => _edits[id] = base.removed());
  }

  // ---- saving ---------------------------------------------------------------------------------

  Future<void> _save(TableBoard board) async {
    final branch = ref.read(selectedBranchProvider);
    final changed = _changed(board);
    if (branch == null || changed.isEmpty || _saving) return;
    final current = _current(board);
    final payload = layoutPayload({for (final id in changed) id: current[id]!});
    setState(() => _saving = true);
    final ok = await runWithToast(
      context,
      () async {
        await ref.read(tablesRepositoryProvider).saveFloorLayout(branch.id, payload);
      },
      onError: friendlyError,
      successMessage: 'Layout saved',
    );
    if (ok) {
      _edits.clear();
      await _refresh();
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _discard() async {
    final ok = await confirmAction(
      context,
      title: 'Discard layout changes?',
      message: 'The tables go back to where they were when you last saved.',
      confirmLabel: 'Discard',
      destructive: true,
    );
    if (ok && mounted) setState(_edits.clear);
  }

  // ---- floors ----------------------------------------------------------------------------------

  Future<void> _editFloor(TableBoard board, FloorInfo? floor) async {
    final branch = ref.read(selectedBranchProvider);
    if (branch == null) return;
    if (floor != null && _changed(board).isNotEmpty) {
      _toast('Save or discard your layout changes before editing the floor.');
      return;
    }
    final saved = await showFloorSheet(
      context,
      branchId: branch.id,
      floor: floor,
      tables: board.tables,
      nextSortOrder: board.floors.isEmpty ? 0 : board.floors.map((f) => f.sortOrder).reduce((a, b) => a > b ? a : b) + 1,
    );
    if (saved == true && mounted) await _refresh();
  }

  Future<void> _deleteFloor(TableBoard board, FloorInfo floor) async {
    if (_changed(board).isNotEmpty) {
      _toast('Save or discard your layout changes before deleting a floor.');
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Delete ${floor.name}?',
      message: 'The tables stay, but they no longer stand on any floor.',
      confirmLabel: 'Delete floor',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final done = await runWithToast(
      context,
      () => ref.read(tablesRepositoryProvider).deleteFloor(floor.id),
      onError: friendlyError,
      successMessage: 'Floor deleted',
    );
    if (done) {
      setState(() {
        if (_floorId == floor.id) _floorId = null;
        _selectedId = null;
      });
      await _refresh();
    }
  }

  // ---- screen ---------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    final branch = ref.watch(selectedBranchProvider);
    final async = ref.watch(tableBoardProvider);
    final board = async.valueOrNull;
    final hasChanges = board != null && _changed(board).isNotEmpty;

    if (!access.has(Perm.operationsManage)) {
      return const AppPage(
        title: 'Floors and layout',
        scroll: false,
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot change the layout',
          message: 'Ask the owner or a manager to arrange the floors.',
        ),
      );
    }

    return PopScope(
      canPop: !hasChanges,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await confirmAction(
          context,
          title: 'Leave without saving?',
          message: 'Your layout changes will be lost.',
          confirmLabel: 'Leave',
          destructive: true,
        );
        if (leave && context.mounted) {
          setState(_edits.clear);
          context.pop();
        }
      },
      child: AppPage(
        title: 'Floors and layout',
        maxWidth: 1200,
        bottomBar: hasChanges
            ? StickyActionBar(
                maxWidth: 1200,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _changed(board).length == 1 ? '1 table moved' : '${_changed(board).length} tables moved',
                        style: context.textStyles.bodyMedium,
                      ),
                    ),
                    AppButton(label: 'Discard', kind: AppButtonKind.text, onPressed: _saving ? null : _discard),
                    const SizedBox(width: Sp.sm),
                    AppButton(label: 'Save layout', loading: _saving, onPressed: () => _save(board)),
                  ],
                ),
              )
            : null,
        body: branch == null
            ? const EmptyState(
                icon: Icons.storefront_outlined,
                title: 'No branch to show',
                message: 'Floors belong to a branch.',
              )
            : AsyncValueView<TableBoard?>(
                value: async,
                onRetry: _refresh,
                loading: const SkeletonList(),
                data: (b) => b == null ? const LoadingView() : _content(b),
              ),
      ),
    );
  }

  Widget _content(TableBoard board) {
    final floor = _floorOf(board);
    final current = _current(board);
    final changed = _changed(board);
    final selected = _selectedOf(board);
    final floorNames = {for (final f in board.floors) f.id: f.name};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Align(alignment: Alignment.centerLeft, child: BranchSwitcher()),
        const SizedBox(height: Sp.md),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final f in board.floors)
              ChoiceChip(
                label: Text(f.name),
                selected: floor?.id == f.id,
                onSelected: (_) => setState(() {
                  _floorId = f.id;
                  _selectedId = null;
                }),
              ),
            ActionChip(
              avatar: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add floor'),
              onPressed: () => _editFloor(board, null),
            ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        if (floor == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.xl),
            child: EmptyState(
              icon: Icons.layers_outlined,
              title: 'No floors yet',
              message: 'Add a floor, then place your tables on it. Staff see the same plan on the Tables tab.',
              actionLabel: 'Add a floor',
              onAction: () => _editFloor(board, null),
            ),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  '${floor.name}, ${floor.gridCols} by ${floor.gridRows} cells',
                  style: context.textStyles.titleMedium,
                ),
              ),
              TextButton(onPressed: () => _editFloor(board, floor), child: const Text('Edit floor')),
              TextButton(
                onPressed: () => _deleteFloor(board, floor),
                child: Text('Delete', style: TextStyle(color: context.palette.danger)),
              ),
            ],
          ),
          const SizedBox(height: Sp.sm),
          FloorPlanView(
            floor: floor,
            tables: board.tables,
            placements: current,
            editable: true,
            selectedId: _selectedId,
            tileBuilder: (t, compact) => _EditTile(table: t, selected: t.id == _selectedId, changed: changed.contains(t.id)),
            onTapTable: (t) => setState(() => _selectedId = t.id == _selectedId ? null : t.id),
            onTapCell: (x, y) => _tapCell(board, floor, x, y),
            onDropTable: (id, x, y) => _put(board, floor, id, x, y),
            canDrop: (id, x, y) {
              final base = current[id];
              if (base == null) return false;
              return canPlace(current, floor, id, base.copyWith(floorId: floor.id, x: x, y: y));
            },
          ),
          Padding(
            padding: const EdgeInsets.only(top: Sp.sm),
            child: Text(
              'Press and hold a table, then drag it to an empty cell. Or select a table and tap an empty cell.',
              style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
            ),
          ),
          if (selected != null) ...[
            const SizedBox(height: Sp.lg),
            _SelectedPanel(
              table: selected,
              placement: current[selected.id] ?? placementOf(selected),
              floor: floor,
              onShape: (shape) => _reshape(board, floor, selected.id, withShape(current[selected.id]!, shape)),
              onWidth: (w) => _reshape(board, floor, selected.id, current[selected.id]!.copyWith(w: w)),
              onHeight: (h) => _reshape(board, floor, selected.id, current[selected.id]!.copyWith(h: h)),
              onTakeOff: () => _takeOff(board, selected.id),
            ),
          ],
        ],
        const SizedBox(height: Sp.xl),
        _tray(board, floor, current, floorNames),
        const SizedBox(height: Sp.xl),
      ],
    );
  }

  Widget _tray(TableBoard board, FloorInfo? floor, Map<String, Placement> current, Map<String, String> floorNames) {
    final off = [
      for (final t in board.tables)
        if (floor == null || !(current[t.id]?.isPlaced == true && current[t.id]?.floorId == floor.id)) t,
    ];
    if (off.isEmpty) {
      return Text(
        board.tables.isEmpty
            ? 'There are no tables yet. Add tables from the QR codes section first.'
            : 'Every table stands on this floor.',
        style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(floor == null ? 'Tables' : 'Tables not on this floor'),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            for (final t in off)
              ChoiceChip(
                label: Text(
                  current[t.id]?.isPlaced == true ? '${t.name} (${floorNames[current[t.id]?.floorId] ?? 'other floor'})' : t.name,
                ),
                selected: t.id == _selectedId,
                onSelected: floor == null ? null : (_) => setState(() => _selectedId = t.id == _selectedId ? null : t.id),
              ),
          ],
        ),
        if (floor != null)
          Padding(
            padding: const EdgeInsets.only(top: Sp.sm),
            child: Text(
              'Select a table, then tap an empty cell on the plan to place it.',
              style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
            ),
          ),
      ],
    );
  }
}

/// A table as drawn in the editor: its name and seats, with a ring when picked.
class _EditTile extends StatelessWidget {
  const _EditTile({required this.table, required this.selected, required this.changed});

  final TableInfo table;
  final bool selected;
  final bool changed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final seats = table.capacity;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Table ${table.name}${seats == null ? '' : ', $seats seats'}',
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? scheme.primaryContainer : scheme.surface,
          borderRadius: BorderRadius.circular(table.shape == 'round' ? 999 : Rad.control),
          border: Border.all(
            color: selected ? scheme.primary : (changed ? palette.warning : palette.line),
            width: selected || changed ? 2 : 1,
          ),
        ),
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              table.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.textStyles.labelLarge,
            ),
            if (seats != null)
              Text(
                seats == 1 ? '1 seat' : '$seats seats',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectedPanel extends StatelessWidget {
  const _SelectedPanel({
    required this.table,
    required this.placement,
    required this.floor,
    required this.onShape,
    required this.onWidth,
    required this.onHeight,
    required this.onTakeOff,
  });

  final TableInfo table;
  final Placement placement;
  final FloorInfo floor;
  final ValueChanged<String> onShape;
  final ValueChanged<int> onWidth;
  final ValueChanged<int> onHeight;
  final VoidCallback onTakeOff;

  @override
  Widget build(BuildContext context) {
    final onThisFloor = placement.isPlaced && placement.floorId == floor.id;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: context.palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(table.name, style: context.textStyles.titleMedium),
          const SizedBox(height: Sp.md),
          if (!onThisFloor)
            Text(
              'This table is not on ${floor.name}. Tap an empty cell on the plan to place it.',
              style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
            )
          else ...[
            SegmentedChoice<String>(
              label: 'Shape',
              options: const [
                ChoiceOption(value: 'square', label: 'Square', icon: Icons.crop_square_rounded),
                ChoiceOption(value: 'round', label: 'Round', icon: Icons.circle_outlined),
                ChoiceOption(value: 'wide', label: 'Wide', icon: Icons.rectangle_outlined),
              ],
              value: placement.shape,
              onChanged: onShape,
            ),
            const SizedBox(height: Sp.lg),
            Row(
              children: [
                Expanded(child: Text('Cells across', style: context.textStyles.titleSmall)),
                CountStepper(value: placement.w, min: 1, max: 6, label: 'Cells across', onChanged: onWidth),
              ],
            ),
            const SizedBox(height: Sp.md),
            Row(
              children: [
                Expanded(child: Text('Cells down', style: context.textStyles.titleSmall)),
                CountStepper(value: placement.h, min: 1, max: 6, label: 'Cells down', onChanged: onHeight),
              ],
            ),
            const SizedBox(height: Sp.lg),
            AppButton(
              label: 'Take off the floor',
              icon: Icons.remove_circle_outline_rounded,
              kind: AppButtonKind.secondary,
              onPressed: onTakeOff,
            ),
          ],
        ],
      ),
    );
  }
}
