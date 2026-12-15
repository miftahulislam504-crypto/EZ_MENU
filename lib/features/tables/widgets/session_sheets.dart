import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../table_logic.dart';
import '../table_models.dart';
import '../tables_repository.dart';
import 'count_stepper.dart';
import 'table_tile.dart';

/// Lets the person choose one of [tables]. Returns null when dismissed.
Future<TableInfo?> showPickTableSheet(
  BuildContext context, {
  required String title,
  required List<TableInfo> tables,
  String emptyMessage = 'No table can be chosen right now.',
  String? hint,
}) {
  return showAppSheet<TableInfo>(
    context,
    title: title,
    builder: (sheetContext) {
      final now = DateTime.now();
      return Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, Sp.md),
                child: Text(hint, style: sheetContext.textStyles.bodySmall?.copyWith(color: sheetContext.palette.muted)),
              ),
            if (tables.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Sp.lg),
                child: Text(emptyMessage, textAlign: TextAlign.center),
              )
            else
              ListGroup(
                children: [
                  for (final t in tables)
                    ListRow(
                      leading: const IconBadge(Icons.table_restaurant_outlined),
                      title: t.name,
                      subtitle: tableSubtitle(t, now).isEmpty ? null : tableSubtitle(t, now),
                      trailing: StatusPill(TableStatus.label(t.status), tone: tableTone(t.status)),
                      onTap: () => Navigator.of(sheetContext).pop(t),
                    ),
                ],
              ),
          ],
        ),
      );
    },
  );
}

/// Changes the number of guests and the note of a sitting. Returns the updated
/// sitting.
Future<SessionView?> showEditSittingSheet(BuildContext context, {required SessionView view}) {
  return showAppSheet<SessionView>(
    context,
    title: 'Guests and note',
    builder: (_) => _EditSitting(view: view),
  );
}

class _EditSitting extends ConsumerStatefulWidget {
  const _EditSitting({required this.view});

  final SessionView view;

  @override
  ConsumerState<_EditSitting> createState() => _EditSittingState();
}

class _EditSittingState extends ConsumerState<_EditSitting> {
  late int _guests = widget.view.session.guests ?? 2;
  late final TextEditingController _note = TextEditingController(text: widget.view.session.note ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final view = await ref.read(tablesRepositoryProvider).updateSession(
            widget.view.session.id,
            guests: _guests,
            note: _note.text.trim(),
          );
      if (mounted) Navigator.of(context).pop(view);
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Guests', style: context.textStyles.titleSmall)),
              CountStepper(value: _guests, max: 200, label: 'Guests', onChanged: (v) => setState(() => _guests = v)),
            ],
          ),
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: 'Note for the table',
            optional: true,
            controller: _note,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: Sp.sm),
              child: Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: context.palette.danger)),
            ),
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Save', expand: true, loading: _busy, onPressed: _save),
        ],
      ),
    );
  }
}
