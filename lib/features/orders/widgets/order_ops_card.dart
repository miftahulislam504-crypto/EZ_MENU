import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/session/session_providers.dart';
import '../../../core/supabase/error_text.dart';
import '../../../core/utils/launch.dart';
import '../../../core/widgets/widgets.dart';
import '../../delivery/delivery_logic.dart';
import '../../delivery/delivery_models.dart';
import '../../delivery/delivery_providers.dart';
import '../../delivery/delivery_repository.dart';
import '../../delivery/widgets/rider_sheet.dart';
import '../../ordering/order_labels.dart';
import '../../ordering/order_models.dart';
import '../../scheduled/scheduled_logic.dart';
import '../../scheduled/widgets/reschedule_sheet.dart';
import '../../staff/assign_sheet.dart';
import '../order_ops_logic.dart';
import '../order_permissions.dart';
import '../staff_order_repository.dart';

/// The people and the plan around one order: who looks after it, who carries
/// it, when it is booked for, and the buttons to add to it or repeat it.
/// Shows nothing when none of that applies to the person or the order.
class OrderOpsCard extends ConsumerStatefulWidget {
  const OrderOpsCard({
    super.key,
    required this.view,
    required this.can,
    required this.onChanged,
    required this.onReload,
  });

  final OrderView view;
  final OrderPermissions can;

  /// An action returned the order as it is now.
  final ValueChanged<OrderView> onChanged;

  /// Something else changed the order (a new screen added dishes): read it again.
  final Future<void> Function() onReload;

  @override
  ConsumerState<OrderOpsCard> createState() => _OrderOpsCardState();
}

class _OrderOpsCardState extends ConsumerState<OrderOpsCard> {
  bool _busy = false;

  OrderHeader get _order => widget.view.order;

  Future<void> _run(Future<OrderView> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await action();
      if (!mounted) return;
      widget.onChanged(updated);
      showToast(context, done);
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? get _branchId => _order.branchId ?? ref.read(selectedBranchProvider)?.id;

  Future<void> _assign() async {
    final branchId = _branchId;
    if (branchId == null) return;
    final choice = await showAssignStaffSheet(
      context,
      branchId: branchId,
      title: 'Who looks after this order',
      currentUserId: _order.assignedTo,
    );
    if (choice == null || !mounted) return;
    await _run(
      () => ref.read(staffOrderRepositoryProvider).assign(_order.id, choice.userId),
      choice.userId == null ? 'Nobody is in charge of this order now.' : 'Order handed over.',
    );
  }

  Future<DeliveryBoard?> _board() async {
    final branchId = _branchId;
    if (branchId == null) return null;
    try {
      return await ref.read(deliveryRepositoryProvider).board(branchId);
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
      return null;
    }
  }

  void _afterDeliveryChange() => ref.invalidate(deliveryBoardProvider);

  Future<void> _chooseRider({required bool sendOut}) async {
    if (_busy) return;
    final order = deliveryOrderOf(_order);
    if (sendOut && order.hasRider) {
      await _dispatch(order);
      return;
    }
    final board = await _board();
    if (board == null || !mounted) return;
    final pick = await showRiderSheet(
      context,
      order: order,
      riders: board.riders,
      sendOut: sendOut,
      provider: board.provider,
    );
    if (pick == null || !mounted) return;
    if (sendOut) {
      if (pick.isNone) return;
      await _run(
        () => ref.read(deliveryRepositoryProvider).dispatch(
              order.id,
              riderId: pick.riderId,
              name: pick.name,
              phone: pick.phone,
              reference: pick.reference,
            ),
        'Order ${order.orderNo} is on its way.',
      );
    } else {
      await _run(
        () => ref.read(deliveryRepositoryProvider).assignRider(
              order.id,
              riderId: pick.riderId,
              name: pick.name,
              phone: pick.phone,
              reference: pick.reference,
            ),
        pick.isNone ? 'Rider taken off this order.' : 'Rider chosen.',
      );
    }
    _afterDeliveryChange();
  }

  Future<void> _dispatch(DeliveryOrder order) async {
    await _run(
      () => ref.read(deliveryRepositoryProvider).dispatch(
            order.id,
            riderId: order.riderId,
            name: order.riderName,
            phone: order.riderPhone,
            reference: order.deliveryRef,
          ),
      'Order ${order.orderNo} is on its way.',
    );
    _afterDeliveryChange();
  }

  Future<void> _reschedule() async {
    final current = _order.scheduledFor;
    if (current == null) return;
    final saved = await showRescheduleSheet(
      context,
      orderId: _order.id,
      orderNo: _order.orderNo,
      current: current,
    );
    if (saved && mounted) {
      await widget.onReload();
      if (mounted) showToast(context, 'Time changed.');
    }
  }

  Future<void> _open(String location) async {
    await context.push<Object?>(location);
    if (mounted) await widget.onReload();
  }

  @override
  Widget build(BuildContext context) {
    final order = _order;
    final can = widget.can;
    final palette = context.palette;
    final active = order.isActive;

    final rows = <Widget>[];

    // Who looks after it.
    final assignee = (order.assignedToName ?? '').trim();
    if (can.canOperate && active) {
      rows.add(
        ListRow(
          title: assignee.isEmpty ? 'Nobody yet' : assignee,
          titleColor: assignee.isEmpty ? palette.muted : null,
          subtitle: 'In charge of this order',
          leading: const IconBadge(Icons.badge_outlined),
          trailing: TextButton(
            onPressed: _busy ? null : _assign,
            child: Text(assignee.isEmpty ? 'Assign' : 'Change'),
          ),
        ),
      );
    } else if (assignee.isNotEmpty) {
      rows.add(
        ListRow(
          title: assignee,
          subtitle: 'In charge of this order',
          leading: const IconBadge(Icons.badge_outlined),
        ),
      );
    }

    // Who took it, accepted it, served it.
    final trail = <String>[
      if ((order.createdByName ?? '').trim().isNotEmpty && order.isStaffOrder)
        'Taken by ${order.createdByName!.trim()}',
      if ((order.acceptedByName ?? '').trim().isNotEmpty) 'Accepted by ${order.acceptedByName!.trim()}',
      if ((order.servedByName ?? '').trim().isNotEmpty) 'Served by ${order.servedByName!.trim()}',
    ];
    if (trail.isNotEmpty) {
      rows.add(
        ListRow(
          title: trail.join(', '),
          subtitle: 'Staff',
          leading: const IconBadge(Icons.groups_2_outlined),
        ),
      );
    }

    // The rider of a delivery order.
    if (order.orderType == 'delivery') {
      final rider = order.rider;
      final delivery = deliveryOrderOf(order);
      final mayChoose = can.canManageDelivery && canChooseRider(delivery);
      if (rider != null) {
        rows.add(
          ListRow(
            title: rider.name,
            subtitle: [
              'Rider',
              if ((rider.phone ?? '').trim().isNotEmpty) rider.phone!.trim(),
              if ((rider.ref ?? '').trim().isNotEmpty) 'Ref ${rider.ref!.trim()}',
            ].join('  |  '),
            leading: const IconBadge(Icons.two_wheeler_rounded),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((rider.phone ?? '').trim().isNotEmpty)
                  IconButton(
                    tooltip: 'Call the rider',
                    icon: const Icon(Icons.call_rounded),
                    onPressed: () => unawaited(callPhone(rider.phone!.trim())),
                  ),
                if (mayChoose)
                  TextButton(
                    onPressed: _busy ? null : () => _chooseRider(sendOut: false),
                    child: const Text('Change'),
                  ),
              ],
            ),
          ),
        );
      } else if (mayChoose) {
        rows.add(
          ListRow(
            title: 'No rider yet',
            titleColor: palette.muted,
            subtitle: 'Rider',
            leading: const IconBadge(Icons.two_wheeler_rounded),
            trailing: TextButton(
              onPressed: _busy ? null : () => _chooseRider(sendOut: false),
              child: const Text('Choose'),
            ),
          ),
        );
      }
      if (can.canManageDelivery && order.status == OrderStatus.ready) {
        rows.add(
          ListRow(
            title: rider == null ? 'Choose a rider and send it out' : 'Ready to leave',
            subtitle: rider == null ? 'The order is ready' : 'Send it out with ${rider.name}',
            leading: const IconBadge(Icons.delivery_dining_outlined),
            trailing: AppButton(
              label: 'Send out',
              loading: _busy,
              onPressed: () => _chooseRider(sendOut: true),
            ),
          ),
        );
      }
    }

    // A booked time.
    final booked = order.scheduledFor;
    if (booked != null) {
      final moves = order.rescheduledCount;
      rows.add(
        ListRow(
          title: formatWhen(booked),
          subtitle: [
            'Booked for',
            if (moves > 0) 'moved ${moves == 1 ? 'once' : '$moves times'}',
          ].join('  |  '),
          leading: const IconBadge(Icons.event_available_outlined),
          trailing: can.canOperate && canRescheduleStatus(order.status)
              ? TextButton(
                  onPressed: _busy ? null : _reschedule,
                  child: const Text('Change time'),
                )
              : null,
        ),
      );
    }

    // Add to it, or start the same again.
    final addDishes = can.canCreateOrders && canAddDishes(order.status);
    final again = can.canCreateOrders;
    if (addDishes || again) {
      rows.add(
        Padding(
          padding: const EdgeInsets.all(Sp.md),
          child: Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              if (addDishes)
                AppButton(
                  label: 'Add dishes',
                  icon: Icons.add_rounded,
                  kind: AppButtonKind.tonal,
                  onPressed: _busy ? null : () => _open(AppRoutes.orderNewFor(addTo: order.id)),
                ),
              if (again)
                AppButton(
                  label: 'Order again',
                  icon: Icons.replay_rounded,
                  kind: AppButtonKind.secondary,
                  onPressed: _busy ? null : () => _open(AppRoutes.orderNewFor(copyOf: order.id)),
                ),
            ],
          ),
        ),
      );
    }

    if (rows.isEmpty) return const SizedBox.shrink();
    return ListGroup(title: 'Handling', children: rows);
  }
}
