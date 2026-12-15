import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import 'reservation_logic.dart';
import 'reservation_models.dart';
import 'reservations_repository.dart';
import 'widgets/reservation_actions.dart';

/// Table bookings of the branch: requests waiting for an answer, confirmed
/// bookings by day, and past ones.
class ReservationsScreen extends ConsumerStatefulWidget {
  const ReservationsScreen({super.key});

  @override
  ConsumerState<ReservationsScreen> createState() => _ReservationsScreenState();
}

class _ReservationsScreenState extends ConsumerState<ReservationsScreen> {
  ReservationTab _tab = ReservationTab.upcoming;
  bool _tabChosen = false;

  /// The day shown on the Past tab. Empty means today.
  DateTime? _pastDay;

  Future<void> _pickPastDay() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _pastDay ?? now,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
    );
    if (picked != null && mounted) setState(() => _pastDay = DateTime(picked.year, picked.month, picked.day));
  }

  Future<void> _reload() async {
    ref.invalidate(reservationsProvider);
    if (_pastDay != null) ref.invalidate(reservationsOnDayProvider(_pastDay!));
    try {
      await ref.read(reservationsProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final mainAsync = ref.watch(reservationsProvider);
    final async = _tab == ReservationTab.past && _pastDay != null ? ref.watch(reservationsOnDayProvider(_pastDay!)) : mainAsync;
    final access = ref.watch(accessProfileProvider);
    final canOperate = access.has(Perm.tablesOperate);
    final canManage = access.has(Perm.operationsManage);
    final branch = ref.watch(selectedBranchProvider);

    // Open on the waiting tab when there are requests to answer.
    final pending = mainAsync.valueOrNull?.pending ?? 0;
    if (!_tabChosen && pending > 0 && _tab != ReservationTab.waiting) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_tabChosen) setState(() => _tab = ReservationTab.waiting);
      });
    }

    return AppPage(
      title: 'Reservations',
      subtitle: branch?.name,
      onRefresh: _reload,
      actions: [
        if (canManage)
          IconButton(
            tooltip: 'Reservation rules',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => context.push(AppRoutes.reservationSettings),
          ),
        if (canOperate)
          IconButton(
            tooltip: 'New reservation',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => context.push(AppRoutes.reservationNew),
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice<ReservationTab>(
            value: _tab,
            onChanged: (v) => setState(() {
              _tab = v;
              _tabChosen = true;
            }),
            options: [
              const ChoiceOption(value: ReservationTab.upcoming, label: 'Upcoming'),
              ChoiceOption(value: ReservationTab.waiting, label: pending > 0 ? 'Waiting ($pending)' : 'Waiting'),
              const ChoiceOption(value: ReservationTab.past, label: 'Past'),
            ],
          ),
          if (_tab == ReservationTab.past) ...[
            const SizedBox(height: Sp.md),
            ListGroup(
              children: [
                ListRow(
                  title: 'Day',
                  subtitle: _pastDay == null ? 'Today' : shortDate(_pastDay!),
                  leading: const IconBadge(Icons.calendar_today_outlined),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _pickPastDay,
                ),
              ],
            ),
          ],
          const SizedBox(height: Sp.lg),
          AsyncValueView<ReservationList>(
            value: async,
            onRetry: _reload,
            loading: const SkeletonList(rows: 4),
            data: (data) {
              final list = filterReservations(data.reservations, _tab);
              if (list.isEmpty) {
                return EmptyState(
                  icon: Icons.event_seat_outlined,
                  title: switch (_tab) {
                    ReservationTab.upcoming => 'No upcoming reservations',
                    ReservationTab.waiting => 'No requests waiting',
                    ReservationTab.past => 'Nothing in the past yet',
                  },
                  message: _tab == ReservationTab.upcoming ? 'Confirmed and seated bookings show here.' : null,
                  actionLabel: canOperate && _tab == ReservationTab.upcoming ? 'Take a reservation' : null,
                  onAction: canOperate && _tab == ReservationTab.upcoming ? () => context.push(AppRoutes.reservationNew) : null,
                );
              }
              final days = groupByDay(list);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in days.entries) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: Sp.sm, top: Sp.xs),
                      child: Text(dayMonth(entry.key), style: context.textStyles.titleMedium),
                    ),
                    for (final r in entry.value)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Sp.md),
                        child: _ReservationCard(reservation: r, canOperate: canOperate, onChanged: _reload),
                      ),
                    const SizedBox(height: Sp.sm),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ReservationCard extends StatelessWidget {
  const _ReservationCard({required this.reservation, required this.canOperate, required this.onChanged});

  final Reservation reservation;
  final bool canOperate;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final r = reservation;
    final palette = context.palette;
    final text = context.textStyles;
    final status = reservationStatusInfo(r.status);
    return Material(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(Rad.panel),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.panel),
        onTap: () => context.push(AppRoutes.reservationDetail(r.id), extra: r),
        child: Container(
          padding: const EdgeInsets.all(Sp.lg),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Rad.panel),
            border: Border.all(color: palette.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(clockText(r.reservedAt), style: text.titleLarge),
                        const SizedBox(height: 2),
                        Text(r.guestName, style: text.titleMedium),
                        const SizedBox(height: 2),
                        Text(reservationLine(r), style: text.bodyMedium?.copyWith(color: palette.muted)),
                      ],
                    ),
                  ),
                  StatusPill(status.label, tone: reservationTone(status.tone)),
                ],
              ),
              if ((r.note ?? '').isNotEmpty) ...[
                const SizedBox(height: Sp.sm),
                Text(r.note!, style: text.bodySmall?.copyWith(color: palette.muted)),
              ],
              if (canOperate && actionsFor(r).any) ...[
                const SizedBox(height: Sp.md),
                ReservationActionBar(reservation: r, onChanged: onChanged),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
