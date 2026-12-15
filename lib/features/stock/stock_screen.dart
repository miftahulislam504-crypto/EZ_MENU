import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/widgets.dart';
import '../campaigns/campaign_logic.dart' show formatDateTime;
import '../segments/segment_widgets.dart' show SegmentNote, pillToneFromName;
import 'stock_logic.dart';
import 'stock_models.dart';
import 'stock_providers.dart';
import 'stock_repository.dart';

/// How much of each dish is left at the selected branch. Counts come from the other system when it
/// owns stock, or are typed here. A dish that reaches zero can close by itself and reopen when stock
/// returns, never touching a dish that staff closed by hand.
class StockScreen extends ConsumerStatefulWidget {
  const StockScreen({super.key});

  @override
  ConsumerState<StockScreen> createState() => _StockScreenState();
}

/// What the count sheet returns.
class _CountEdit {
  const _CountEdit({required this.quantity, required this.lowLevel, required this.quantityChanged, required this.lowChanged});

  final double? quantity;
  final double? lowLevel;
  final bool quantityChanged;
  final bool lowChanged;
}

class _StockScreenState extends ConsumerState<StockScreen> {
  final _search = TextEditingController();
  String _filter = 'all';
  String? _categoryId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    ref.invalidate(stockBoardProvider);
    try {
      await ref.read(stockBoardProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _edit(StockRow row, StockBoard board) async {
    final branch = ref.read(selectedBranchProvider);
    if (branch == null) return;
    final edit = await showAppSheet<_CountEdit>(
      context,
      title: row.name,
      builder: (sheetContext) => _CountForm(row: row, owner: board.owner),
    );
    if (edit == null || !mounted) return;
    final repo = ref.read(stockRepositoryProvider);
    StockCountResult? result;
    final ok = await runWithToast(
      context,
      () async {
        if (edit.lowChanged) await repo.setLowLevel(branch.id, row.id, edit.lowLevel);
        if (edit.quantityChanged) result = await repo.setCount(branch.id, row.id, edit.quantity);
      },
      onError: friendlyError,
    );
    if (!mounted) return;
    if (ok) {
      final r = result;
      showToast(context, r == null ? 'Low level saved' : countToast(r));
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    final allowed = access.has(Perm.menuAvailability) || access.has(Perm.kitchenOperate) || access.has(Perm.reportsView);
    if (!allowed) {
      return const AppPage(
        title: 'Stock',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot see stock',
          message: 'Ask the owner to give you the permission to mark dishes sold out, run the kitchen or see reports.',
        ),
      );
    }
    final branch = ref.watch(selectedBranchProvider);
    if (branch == null) {
      return const AppPage(
        title: 'Stock',
        body: EmptyState(
          icon: Icons.storefront_outlined,
          title: 'Choose a branch',
          message: 'Stock is counted for each branch. Pick a branch to see its stock.',
        ),
      );
    }
    final async = ref.watch(stockBoardProvider);
    return AppPage(
      title: 'Stock',
      subtitle: branch.name,
      onRefresh: _reload,
      actions: [
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _reload),
      ],
      body: AsyncValueView<StockBoard?>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonList(rows: 6),
        data: (board) {
          if (board == null) return const SizedBox.shrink();
          return _board(context, board);
        },
      ),
    );
  }

  Widget _board(BuildContext context, StockBoard board) {
    final summary = summarizeStock(board.items);
    final note = stockOwnerNote(board.owner);
    final categories = <String, String>{};
    for (final r in board.items) {
      final id = r.categoryId;
      if (id != null && r.categoryName != null) categories[id] = r.categoryName!;
    }
    final rows = filterStock(board.items, filter: _filter, query: _search.text, categoryId: _categoryId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassPanel(
          child: Row(
            children: [
              _Figure(value: summary.out, label: 'Out', alert: summary.out > 0),
              _Figure(value: summary.low, label: 'Running low', alert: summary.low > 0),
              _Figure(value: summary.ok, label: 'In stock'),
              _Figure(value: summary.untracked, label: 'Not counted'),
            ],
          ),
        ),
        const SizedBox(height: Sp.md),
        if (note != null) ...[
          SegmentNote(note, icon: Icons.sync_alt_rounded, warning: true),
          const SizedBox(height: Sp.md),
        ],
        if (summary.closedByStock > 0) ...[
          SegmentNote(
            '${summary.closedByStock} ${summary.closedByStock == 1 ? 'dish is' : 'dishes are'} closed because the count reached zero. '
            'They reopen by themselves when stock returns.',
            icon: Icons.inventory_2_outlined,
          ),
          const SizedBox(height: Sp.md),
        ],
        if (!board.canEdit) ...[
          const SegmentNote('You can see stock but not change it.', icon: Icons.visibility_outlined),
          const SizedBox(height: Sp.md),
        ],
        AppTextField(
          label: 'Search',
          controller: _search,
          hint: 'Dish name, SKU or category',
          prefixIcon: Icons.search_rounded,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: Sp.md),
        if (categories.length > 1) ...[
          SelectField<String>(
            label: 'Category',
            optional: true,
            hint: 'All categories',
            value: _categoryId,
            options: [for (final e in categories.entries) SelectOption<String>(value: e.key, label: e.value)],
            onChanged: (v) => setState(() => _categoryId = v),
          ),
          const SizedBox(height: Sp.md),
        ],
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final f in stockFilters)
                Padding(
                  padding: const EdgeInsets.only(right: Sp.sm),
                  child: ChoiceChip(
                    label: Text(f.$2),
                    selected: _filter == f.$1,
                    onSelected: (_) => setState(() => _filter = f.$1),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: Sp.lg),
        if (board.items.isEmpty)
          const EmptyState(
            icon: Icons.inventory_2_outlined,
            title: 'No dishes at this branch',
            message: 'Add dishes to the menu and offer them at this branch, then count them here.',
          )
        else if (rows.isEmpty)
          const EmptyState(
            icon: Icons.search_off_rounded,
            title: 'No dishes match',
            message: 'Try another search, or show all dishes.',
          )
        else
          ListGroup(
            children: [
              for (final r in rows)
                ListRow(
                  leading: IconBadge(_stateIcon(r.state)),
                  title: r.name,
                  subtitle: [stockLine(r), ?stockClosedNote(r)].join('\n'),
                  trailing: StatusPill(stockStateLabel(r.state), tone: pillToneFromName(stockStateTone(r.state))),
                  onTap: board.canEdit ? () => _edit(r, board) : null,
                ),
            ],
          ),
      ],
    );
  }

  IconData _stateIcon(String state) {
    switch (state) {
      case 'ok':
        return Icons.inventory_2_outlined;
      case 'low':
        return Icons.warning_amber_rounded;
      case 'out':
        return Icons.remove_shopping_cart_outlined;
    }
    return Icons.help_outline_rounded;
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.value, required this.label, this.alert = false});

  final int value;
  final String label;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$value', style: context.textStyles.headlineSmall?.copyWith(color: alert ? palette.danger : null)),
          const SizedBox(height: 2),
          Text(label, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
        ],
      ),
    );
  }
}

/// The count and the low level of one dish. Pops a [_CountEdit], or nothing when nothing changed.
class _CountForm extends StatefulWidget {
  const _CountForm({required this.row, required this.owner});

  final StockRow row;
  final StockOwner? owner;

  @override
  State<_CountForm> createState() => _CountFormState();
}

class _CountFormState extends State<_CountForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _count;
  late final TextEditingController _low;

  @override
  void initState() {
    super.initState();
    final r = widget.row;
    _count = TextEditingController(text: r.quantity == null ? '' : _plain(r.quantity!));
    _low = TextEditingController(text: r.lowLevel == null ? '' : _plain(r.lowLevel!));
  }

  @override
  void dispose() {
    _count.dispose();
    _low.dispose();
    super.dispose();
  }

  /// A number for a text field: no thousands separators.
  String _plain(double v) => v == v.roundToDouble() ? v.round().toString() : v.toString();

  void _save() {
    if (!(_form.currentState?.validate() ?? false)) return;
    final r = widget.row;
    final quantity = parseCount(_count.text);
    final low = parseCount(_low.text);
    final quantityChanged = quantity != r.quantity;
    final lowChanged = low != r.lowLevel;
    if (!quantityChanged && !lowChanged) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop(_CountEdit(quantity: quantity, lowLevel: low, quantityChanged: quantityChanged, lowChanged: lowChanged));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final palette = context.palette;
    final closedNote = stockClosedNote(r);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StatusPill(stockStateLabel(r.state), tone: pillToneFromName(stockStateTone(r.state))),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Text(
                    r.updatedAt == null ? stockSourceText(r) : '${stockSourceText(r)}, ${formatDateTime(r.updatedAt)}',
                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                  ),
                ),
              ],
            ),
            if (widget.owner != null) ...[
              const SizedBox(height: Sp.md),
              SegmentNote(
                'Stock is owned by ${widget.owner!.name}. This count is replaced at its next update.',
                icon: Icons.sync_alt_rounded,
                warning: true,
              ),
            ],
            if (closedNote != null) ...[
              const SizedBox(height: Sp.md),
              SegmentNote(closedNote, icon: Icons.info_outline_rounded),
            ],
            const SizedBox(height: Sp.lg),
            AppTextField(
              label: 'Count now',
              controller: _count,
              autofocus: true,
              hint: 'Leave empty to stop counting this dish',
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              validator: validateCount,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: Sp.md),
            AppTextField(
              label: 'Running low at',
              controller: _low,
              optional: true,
              hint: 'For example 5',
              helper: 'The dish shows as running low when the count is at or below this number.',
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              validator: validateLowLevel,
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: Sp.xl),
            AppButton(label: 'Save', expand: true, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
