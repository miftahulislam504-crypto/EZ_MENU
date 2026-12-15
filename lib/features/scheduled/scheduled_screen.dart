import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../ordering/order_labels.dart';
import '../orders/order_board_controller.dart';
import 'scheduled_logic.dart';
import 'scheduled_models.dart';
import 'scheduled_providers.dart';
import 'widgets/reschedule_sheet.dart';

/// Orders booked for a later time, by day, with how full each quarter hour is.
class ScheduledScreen extends ConsumerWidget {
  const ScheduledScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(scheduledBoardProvider);
    try {
      await ref.read(scheduledBoardProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _move(BuildContext context, WidgetRef ref, ScheduledOrder order) async {
    final saved = await showRescheduleSheet(
      context,
      orderId: order.id,
      orderNo: order.orderNo,
      current: order.scheduledFor,
    );
    if (saved && context.mounted) {
      await ref.read(orderBoardProvider.notifier).refresh();
      if (context.mounted) showToast(context, 'Order ${order.orderNo} moved.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branch = ref.watch(selectedBranchProvider);
    final async = ref.watch(scheduledBoardProvider);
    final permissions = ref.watch(orderPermissionsProvider);
    final currency = ref.watch(currentBusinessProvider).valueOrNull?.currency ?? 'BDT';

    return AppPage(
      title: 'Scheduled orders',
      subtitle: branch?.name,
      onRefresh: () => _reload(ref),
      body: branch == null
          ? const SizedBox(
              height: 360,
              child: EmptyState(
                icon: Icons.storefront_outlined,
                title: 'Choose a branch',
                message: 'Bookings belong to one branch. Pick it at the top of the app.',
              ),
            )
          : AsyncValueView<ScheduledBoard?>(
              value: async,
              onRetry: () => ref.invalidate(scheduledBoardProvider),
              data: (board) {
                if (board == null || board.orders.isEmpty) {
                  return const SizedBox(
                    height: 380,
                    child: EmptyState(
                      icon: Icons.event_outlined,
                      title: 'No scheduled orders',
                      message: 'Orders booked for later today or the coming days show up here.',
                    ),
                  );
                }
                final now = DateTime.now();
                final days = groupByDay(board.orders, now);
                final soon = board.orders.where((o) => startsSoon(o, now, minutes: 120)).length;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Summary(
                      total: board.orders.length,
                      soon: soon,
                      capacity: board.capacity,
                    ),
                    for (final day in days) ...[
                      const SizedBox(height: Sp.xl),
                      SectionTitle(
                        day.label,
                        trailing: Text(
                          day.orders.length == 1 ? '1 order' : '${day.orders.length} orders',
                          style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                        ),
                      ),
                      if (slotsOfDay(board, day.day).isNotEmpty) ...[
                        _SlotStrip(slots: slotsOfDay(board, day.day), capacity: board.capacity),
                        const SizedBox(height: Sp.md),
                      ],
                      ListGroup(
                        children: [
                          for (final order in day.orders)
                            _BookingRow(
                              order: order,
                              now: now,
                              currency: currency,
                              canMove: permissions.canOperate && canRescheduleStatus(order.status),
                              onOpen: () => context.push(AppRoutes.orderDetail(order.id)),
                              onMove: () => _move(context, ref, order),
                            ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.total, required this.soon, required this.capacity});

  final int total;
  final int soon;
  final int capacity;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Sp.md,
      runSpacing: Sp.md,
      children: [
        _Tile('Booked', '$total'),
        _Tile('Starting within 2 hours', '$soon'),
        _Tile('Limit per 15 minutes', capacity > 0 ? '$capacity' : 'No limit'),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: 168,
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
          const SizedBox(height: 6),
          Text(value, style: withTabularFigures(context.textStyles.headlineSmall!)),
        ],
      ),
    );
  }
}

/// The quarter hours of one day that already have bookings.
class _SlotStrip extends StatelessWidget {
  const _SlotStrip({required this.slots, required this.capacity});

  final List<SlotLoad> slots;
  final int capacity;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Wrap(
      spacing: Sp.sm,
      runSpacing: Sp.sm,
      children: [
        for (final slot in slots)
          Builder(builder: (context) {
            final state = slotState(slot.count, capacity);
            final color = switch (state) {
              SlotState.free => palette.muted,
              SlotState.busy => palette.warning,
              SlotState.full => palette.danger,
            };
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Rad.control),
                border: Border.all(color: state == SlotState.free ? palette.line : color),
              ),
              child: Text(
                '${formatClock(slot.slot)}  ${capacity > 0 ? '${slot.count}/$capacity' : slot.count}',
                style: withTabularFigures(context.textStyles.bodySmall!).copyWith(color: color),
              ),
            );
          }),
      ],
    );
  }
}

class _BookingRow extends StatelessWidget {
  const _BookingRow({
    required this.order,
    required this.now,
    required this.currency,
    required this.canMove,
    required this.onOpen,
    required this.onMove,
  });

  final ScheduledOrder order;
  final DateTime now;
  final String currency;
  final bool canMove;
  final VoidCallback onOpen;
  final VoidCallback onMove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final late = order.scheduledFor.isBefore(now);
    final name = (order.customerName ?? '').trim();
    final subtitle = [
      if (name.isNotEmpty) name,
      orderTypeLabel(order.orderType, bangla: false),
      statusLabel(order.status, bangla: false, orderType: order.orderType),
      order.itemCount == 1 ? '1 item' : '${order.itemCount} items',
      if (order.rescheduledCount > 0)
        order.rescheduledCount == 1 ? 'Moved once' : 'Moved ${order.rescheduledCount} times',
    ].join(', ');

    return ListRow(
      leading: SizedBox(
        width: 64,
        child: Text(
          formatClock(order.scheduledFor),
          style: withTabularFigures(context.textStyles.titleSmall!).copyWith(
            color: late ? palette.danger : null,
          ),
        ),
      ),
      title: '#${order.orderNo}  -  ${formatMoney(order.total, currency: currency)}',
      subtitle: subtitle,
      trailing: canMove
          ? IconButton(
              tooltip: 'Change the time',
              icon: const Icon(Icons.edit_calendar_outlined),
              onPressed: onMove,
            )
          : null,
      showChevron: !canMove,
      onTap: onOpen,
    );
  }
}
