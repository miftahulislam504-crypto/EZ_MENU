import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../table_logic.dart';
import '../table_models.dart';
import '../tables_repository.dart';
import 'count_stepper.dart';

/// Adds a floor, or changes the name and grid size of one. Returns true when
/// it was saved.
Future<bool?> showFloorSheet(
  BuildContext context, {
  required String branchId,
  FloorInfo? floor,
  required List<TableInfo> tables,
  required int nextSortOrder,
}) {
  return showAppSheet<bool>(
    context,
    title: floor == null ? 'Add a floor' : 'Edit ${floor.name}',
    builder: (_) => _FloorForm(branchId: branchId, floor: floor, tables: tables, nextSortOrder: nextSortOrder),
  );
}

class _FloorForm extends ConsumerStatefulWidget {
  const _FloorForm({
    required this.branchId,
    required this.floor,
    required this.tables,
    required this.nextSortOrder,
  });

  final String branchId;
  final FloorInfo? floor;
  final List<TableInfo> tables;
  final int nextSortOrder;

  @override
  ConsumerState<_FloorForm> createState() => _FloorFormState();
}

class _FloorFormState extends ConsumerState<_FloorForm> {
  late final TextEditingController _en = TextEditingController(text: widget.floor?.nameEn ?? '');
  late final TextEditingController _bn = TextEditingController(text: widget.floor?.nameBn ?? '');
  late int _cols = widget.floor?.gridCols ?? 12;
  late int _rows = widget.floor?.gridRows ?? 8;
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _en.dispose();
    _bn.dispose();
    super.dispose();
  }

  ({int cols, int rows}) get _minimum {
    final floor = widget.floor;
    if (floor == null) return (cols: 4, rows: 3);
    return floorMinSize(widget.tables, floor.id);
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final min = _minimum;
    if (_cols < min.cols || _rows < min.rows) {
      setState(() => _error = 'Tables already stand on this floor. It cannot be smaller than ${min.cols} by ${min.rows} cells.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(tablesRepositoryProvider).saveFloor(
            id: widget.floor?.id,
            branchId: widget.branchId,
            nameEn: _en.text,
            nameBn: _bn.text,
            gridCols: _cols,
            gridRows: _rows,
            sortOrder: widget.floor?.sortOrder ?? widget.nextSortOrder,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final min = _minimum;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BilingualFields(
              label: 'Floor name',
              englishController: _en,
              banglaController: _bn,
              requireOne: true,
              maxLength: 60,
              hintEnglish: 'Ground floor',
            ),
            const SizedBox(height: Sp.lg),
            Row(
              children: [
                Expanded(child: Text('Columns', style: context.textStyles.titleSmall)),
                CountStepper(
                  value: _cols,
                  min: min.cols,
                  max: 40,
                  label: 'Columns',
                  onChanged: (v) => setState(() => _cols = v),
                ),
              ],
            ),
            const SizedBox(height: Sp.md),
            Row(
              children: [
                Expanded(child: Text('Rows', style: context.textStyles.titleSmall)),
                CountStepper(
                  value: _rows,
                  min: min.rows,
                  max: 40,
                  label: 'Rows',
                  onChanged: (v) => setState(() => _rows = v),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: Sp.sm),
              child: Text(
                'The floor is a grid. Each table covers one or more cells.',
                style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: Sp.md),
                child: Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: context.palette.danger)),
              ),
            const SizedBox(height: Sp.lg),
            AppButton(label: 'Save floor', expand: true, loading: _busy, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
