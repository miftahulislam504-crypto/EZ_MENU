import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/utils/launch.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import 'reservation_logic.dart';
import 'reservation_models.dart';
import 'reservations_repository.dart';
import 'widgets/reservation_actions.dart';

/// One booking: when, who, where, what happened, and what staff can do.
class ReservationDetailScreen extends ConsumerWidget {
  const ReservationDetailScreen({super.key, required this.reservationId, this.initial});

  final String reservationId;

  /// The booking as the list had it, used when the list no longer holds it.
  final Reservation? initial;

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(reservationsProvider);
    try {
      await ref.read(reservationsProvider.future);
    } catch (_) {
      // The view shows what it has.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(reservationsProvider);
    Reservation? r = initial;
    for (final x in list.valueOrNull?.reservations ?? const <Reservation>[]) {
      if (x.id == reservationId) r = x;
    }
    final access = ref.watch(accessProfileProvider);
    final canOperate = access.has(Perm.tablesOperate);
    final canGuests = access.has(Perm.customersContact);
    final palette = context.palette;
    final text = context.textStyles;

    if (r == null) {
      return AppPage(
        title: 'Reservation',
        body: list.isLoading
            ? const SkeletonList(rows: 4)
            : const EmptyState(
                icon: Icons.search_off_rounded,
                title: 'This reservation could not be found',
                message: 'It may be older than the list shows. Open it from the Past tab.',
              ),
      );
    }
    final res = r;
    final status = reservationStatusInfo(res.status);
    final reason = res.status == ReservationStatus.rejected ? res.rejectReason : res.cancelReason;

    return AppPage(
      title: 'Reservation ${res.number}',
      subtitle: '${dayMonth(res.reservedAt)}, ${clockText(res.reservedAt)}',
      onRefresh: () => _reload(ref),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [StatusPill(status.label, tone: reservationTone(status.tone))]),
          const SizedBox(height: Sp.lg),
          ListGroup(
            title: 'Booking',
            children: [
              ListRow(title: 'Date', trailing: Text(shortDate(res.reservedAt))),
              ListRow(title: 'Time', trailing: Text(timeRangeText(res))),
              ListRow(title: 'Guests', trailing: Text('${res.guests}')),
              ListRow(title: 'Table', trailing: Text((res.tableName ?? '').isEmpty ? 'Not chosen yet' : res.tableName!)),
              if ((res.source ?? '').isNotEmpty) ListRow(title: 'Taken from', trailing: Text(humanize(res.source!))),
            ],
          ),
          const SizedBox(height: Sp.lg),
          ListGroup(
            title: 'Guest',
            children: [
              ListRow(title: 'Name', trailing: Text(res.guestName)),
              if ((res.customerPhone ?? '').isNotEmpty)
                ListRow(
                  title: res.customerPhone!,
                  leading: const IconBadge(Icons.phone_outlined),
                  trailing: AppButton(label: 'Call', kind: AppButtonKind.tonal, onPressed: () => callPhone(res.customerPhone)),
                ),
              if ((res.customerEmail ?? '').isNotEmpty) ListRow(title: res.customerEmail!, leading: const IconBadge(Icons.mail_outline_rounded)),
              if (canGuests && res.customerId != null)
                ListRow(
                  title: 'Open the guest profile',
                  leading: const IconBadge(Icons.person_outline_rounded),
                  showChevron: true,
                  onTap: () => context.push(AppRoutes.customerDetail(res.customerId!)),
                ),
            ],
          ),
          if ((res.note ?? '').isNotEmpty) ...[
            const SizedBox(height: Sp.lg),
            ListGroup(title: 'Note from the guest', children: [ListRow(title: res.note!)]),
          ],
          if ((reason ?? '').isNotEmpty) ...[
            const SizedBox(height: Sp.lg),
            ListGroup(
              title: res.status == ReservationStatus.rejected ? 'Why it was declined' : 'Why it was cancelled',
              children: [
                ListRow(title: reason!, subtitle: res.cancelledBy == null ? null : 'By ${humanize(res.cancelledBy!)}'),
              ],
            ),
          ],
          const SizedBox(height: Sp.lg),
          ListGroup(
            title: 'History',
            children: [
              if (res.createdAt != null) ListRow(title: 'Requested', trailing: Text(shortDateTime(res.createdAt!))),
              if (res.confirmedAt != null) ListRow(title: 'Confirmed', trailing: Text(shortDateTime(res.confirmedAt!))),
              if (res.seatedAt != null) ListRow(title: 'Seated', trailing: Text(shortDateTime(res.seatedAt!))),
              if (res.completedAt != null) ListRow(title: 'Completed', trailing: Text(shortDateTime(res.completedAt!))),
            ],
          ),
          if (res.sessionId != null) ...[
            const SizedBox(height: Sp.lg),
            ListGroup(
              children: [
                ListRow(
                  title: 'Open the table bill',
                  subtitle: 'Orders and payment for this sitting',
                  leading: const IconBadge(Icons.receipt_long_outlined),
                  showChevron: true,
                  onTap: () => context.push(AppRoutes.tableSession(res.sessionId!)),
                ),
              ],
            ),
          ],
          if (canOperate && actionsFor(res).any) ...[
            const SizedBox(height: Sp.xl),
            Text('Actions', style: text.titleMedium?.copyWith(color: palette.muted)),
            const SizedBox(height: Sp.sm),
            ReservationActionBar(reservation: res, onChanged: () => _reload(ref)),
          ],
        ],
      ),
    );
  }
}
