import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/supabase/error_text.dart';
import '../../../core/widgets/widgets.dart';
import '../../tables/table_models.dart';
import '../../tables/tables_providers.dart';
import '../reservation_logic.dart';
import '../reservation_models.dart';
import '../reservations_repository.dart';

PillTone reservationTone(String name) {
  switch (name) {
    case 'success':
      return PillTone.success;
    case 'warning':
      return PillTone.warning;
    case 'danger':
      return PillTone.danger;
    case 'info':
      return PillTone.info;
    default:
      return PillTone.neutral;
  }
}

/// Lets staff pick a table for a booking. Returns the table id, or null.
Future<String?> pickReservationTable(BuildContext context, {String? currentTableId}) {
  return showAppSheet<String>(
    context,
    title: 'Choose a table',
    builder: (_) => _TableChooser(currentTableId: currentTableId),
  );
}

class _TableChooser extends ConsumerWidget {
  const _TableChooser({this.currentTableId});

  final String? currentTableId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(tableBoardProvider);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.6,
      child: AsyncValueView<TableBoard?>(
        value: board,
        data: (b) {
          final tables = b?.tables ?? const <TableInfo>[];
          if (tables.isEmpty) {
            return const EmptyState(icon: Icons.table_restaurant_outlined, title: 'No tables yet');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
            children: [
              for (final t in tables)
                ListRow(
                  title: t.name,
                  subtitle: [
                    if (t.capacity != null) 'Seats ${t.capacity}',
                    TableStatus.label(t.status),
                  ].join(', '),
                  leading: const IconBadge(Icons.table_restaurant_outlined),
                  trailing: t.id == currentTableId ? const Icon(Icons.check_rounded) : null,
                  onTap: () => Navigator.of(context).pop(t.id),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The buttons that answer a booking. They run the action, show the result
/// and call [onChanged] so the lists read again.
class ReservationActionBar extends ConsumerStatefulWidget {
  const ReservationActionBar({super.key, required this.reservation, required this.onChanged});

  final Reservation reservation;
  final VoidCallback onChanged;

  @override
  ConsumerState<ReservationActionBar> createState() => _ReservationActionBarState();
}

class _ReservationActionBarState extends ConsumerState<ReservationActionBar> {
  bool _busy = false;

  Future<void> _run(Future<Reservation> Function(ReservationsRepository repo) action, String done, {bool openSession = false}) async {
    setState(() => _busy = true);
    try {
      final result = await action(ref.read(reservationsRepositoryProvider));
      ref.invalidate(reservationsProvider);
      ref.invalidate(tableBoardProvider);
      widget.onChanged();
      if (!mounted) return;
      showToast(context, done);
      if (openSession && result.sessionId != null) context.push(AppRoutes.tableSession(result.sessionId!));
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    final r = widget.reservation;
    String? table = r.tableId;
    if (table == null) {
      final picked = await pickReservationTable(context, currentTableId: r.tableId);
      if (!mounted) return;
      table = picked;
    }
    await _run((repo) => repo.confirm(r.id, tableId: table), 'Reservation confirmed.');
  }

  Future<void> _reject() async {
    final reason = await showTextPrompt(
      context,
      title: 'Decline this request',
      label: 'Reason for the guest',
      hint: 'We are fully booked at that time.',
      confirmLabel: 'Decline',
      allowEmpty: true,
    );
    if (reason == null || !mounted) return;
    await _run((repo) => repo.reject(widget.reservation.id, reason: reason), 'Request declined.');
  }

  Future<void> _cancel() async {
    final reason = await showTextPrompt(
      context,
      title: 'Cancel this reservation',
      label: 'Reason',
      confirmLabel: 'Cancel reservation',
      allowEmpty: true,
    );
    if (reason == null || !mounted) return;
    await _run((repo) => repo.cancel(widget.reservation.id, reason: reason), 'Reservation cancelled.');
  }

  Future<void> _seat() async {
    final r = widget.reservation;
    String? table = r.tableId;
    if (table == null) {
      final picked = await pickReservationTable(context, currentTableId: r.tableId);
      if (picked == null || !mounted) return;
      table = picked;
    }
    await _run((repo) => repo.seat(r.id, tableId: table), 'Guests seated.', openSession: true);
  }

  Future<void> _noShow() async {
    final ok = await confirmAction(
      context,
      title: 'Mark as no show?',
      message: 'The guests did not arrive. The table is freed.',
      confirmLabel: 'Mark no show',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run((repo) => repo.markNoShow(widget.reservation.id), 'Marked as no show.');
  }

  Future<void> _assign() async {
    final r = widget.reservation;
    final picked = await pickReservationTable(context, currentTableId: r.tableId);
    if (picked == null || !mounted) return;
    await _run((repo) => repo.assignTable(r.id, picked), 'Table assigned.');
  }

  @override
  Widget build(BuildContext context) {
    final a = actionsFor(widget.reservation);
    if (!a.any) return const SizedBox.shrink();
    final r = widget.reservation;
    return Wrap(
      spacing: Sp.sm,
      runSpacing: Sp.sm,
      children: [
        if (a.confirm) AppButton(label: 'Confirm', icon: Icons.check_rounded, loading: _busy, onPressed: _busy ? null : _confirm),
        if (a.seat) AppButton(label: 'Seat guests', icon: Icons.event_seat_outlined, loading: _busy, onPressed: _busy ? null : _seat),
        if (a.assignTable)
          AppButton(
            label: r.tableId == null ? 'Choose table' : 'Change table',
            icon: Icons.table_restaurant_outlined,
            kind: AppButtonKind.tonal,
            onPressed: _busy ? null : _assign,
          ),
        if (a.reject) AppButton(label: 'Decline', kind: AppButtonKind.secondary, onPressed: _busy ? null : _reject),
        if (a.cancel) AppButton(label: 'Cancel', kind: AppButtonKind.secondary, onPressed: _busy ? null : _cancel),
        if (a.noShow) AppButton(label: 'No show', kind: AppButtonKind.danger, onPressed: _busy ? null : _noShow),
      ],
    );
  }
}
