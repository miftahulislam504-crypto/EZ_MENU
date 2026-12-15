import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../staff/assign_sheet.dart';
import '../../staff/team.dart';
import '../table_logic.dart';
import '../table_models.dart';
import '../tables_repository.dart';
import 'count_stepper.dart';

/// Seats guests at a free table. Returns the new sitting, or null when the
/// sheet is dismissed.
Future<SessionView?> showSeatGuestsSheet(
  BuildContext context, {
  required TableInfo table,
  required String branchId,
  String? suggestedWaiterId,
}) {
  return showAppSheet<SessionView>(
    context,
    title: 'Seat guests at ${table.name}',
    builder: (_) => _SeatGuests(table: table, branchId: branchId, suggestedWaiterId: suggestedWaiterId),
  );
}

class _SeatGuests extends ConsumerStatefulWidget {
  const _SeatGuests({required this.table, required this.branchId, this.suggestedWaiterId});

  final TableInfo table;
  final String branchId;
  final String? suggestedWaiterId;

  @override
  ConsumerState<_SeatGuests> createState() => _SeatGuestsState();
}

class _SeatGuestsState extends ConsumerState<_SeatGuests> {
  late int _guests = widget.table.capacity != null && widget.table.capacity! < 2 ? 1 : 2;
  late String? _waiterId = widget.table.assignedWaiterId ?? widget.suggestedWaiterId;
  bool _busy = false;
  String? _error;

  Future<void> _pickWaiter() async {
    final choice = await showAssignStaffSheet(
      context,
      branchId: widget.branchId,
      title: 'Who looks after this table?',
      currentUserId: _waiterId,
    );
    if (choice != null && mounted) setState(() => _waiterId = choice.userId);
  }

  Future<void> _seat() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final view = await ref
          .read(tablesRepositoryProvider)
          .openSession(widget.table.id, guests: _guests, waiterId: _waiterId);
      if (mounted) Navigator.of(context).pop(view);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final team = ref.watch(teamProvider).valueOrNull ?? const <TeamMember>[];
    final cap = widget.table.capacity;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Guests', style: context.textStyles.titleSmall),
                    if (cap != null)
                      Text(
                        'This table has $cap ${cap == 1 ? 'seat' : 'seats'}',
                        style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                      ),
                  ],
                ),
              ),
              CountStepper(value: _guests, max: 200, label: 'Guests', onChanged: (v) => setState(() => _guests = v)),
            ],
          ),
          const SizedBox(height: Sp.lg),
          ListGroup(
            children: [
              ListRow(
                leading: const IconBadge(Icons.person_outline_rounded),
                title: 'Waiter',
                subtitle: teamName(team, _waiterId) ?? 'Not assigned',
                onTap: _busy ? null : _pickWaiter,
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: context.palette.danger)),
            ),
          AppButton(label: 'Seat guests', expand: true, loading: _busy, onPressed: _seat),
        ],
      ),
    );
  }
}

/// Holds a table for a booking. Returns true when it was saved.
Future<bool?> showReserveSheet(BuildContext context, {required TableInfo table}) {
  return showAppSheet<bool>(
    context,
    title: 'Hold ${table.name}',
    builder: (_) => _Reserve(table: table),
  );
}

class _Reserve extends ConsumerStatefulWidget {
  const _Reserve({required this.table});

  final TableInfo table;

  @override
  ConsumerState<_Reserve> createState() => _ReserveState();
}

class _ReserveState extends ConsumerState<_Reserve> {
  final TextEditingController _note = TextEditingController();
  TimeOfDay? _time;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time ?? TimeOfDay.now());
    if (picked != null && mounted) setState(() => _time = picked);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final time = _time;
    try {
      await ref.read(tablesRepositoryProvider).setTableStatus(
            widget.table.id,
            TableStatus.reserved,
            note: _note.text,
            reservedFor: time == null ? null : nextClockTime(time.hour, time.minute, DateTime.now()),
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final time = _time;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: 'Guest name or note',
            optional: true,
            controller: _note,
            maxLength: 120,
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: Sp.md),
          ListGroup(
            children: [
              ListRow(
                leading: const IconBadge(Icons.schedule_rounded),
                title: 'Arrival time',
                subtitle: time == null ? 'Not set' : time.format(context),
                onTap: _busy ? null : _pickTime,
                trailing: time == null
                    ? null
                    : IconButton(
                        tooltip: 'Clear the time',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() => _time = null),
                      ),
              ),
            ],
          ),
          Text(
            'A held table shows as reserved on the board. Seat the guests when they arrive, or release the hold.',
            style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: Sp.md),
              child: Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: context.palette.danger)),
            ),
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Hold table', expand: true, loading: _busy, onPressed: _save),
        ],
      ),
    );
  }
}
