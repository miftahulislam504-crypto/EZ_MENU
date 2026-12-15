import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/launch.dart';
import '../../core/widgets/widgets.dart';
import '../orders/order_board_controller.dart';
import '../orders/orders_repository.dart';
import '../orders/widgets/order_bits.dart';
import 'delivery_logic.dart';
import 'delivery_models.dart';
import 'delivery_providers.dart';
import 'delivery_repository.dart';
import 'widgets/delivery_card.dart';
import 'widgets/rider_sheet.dart';

/// Every delivery order of the branch in four lanes, with the rider and the
/// next step on each card.
class DeliveryScreen extends ConsumerStatefulWidget {
  const DeliveryScreen({super.key});

  @override
  ConsumerState<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends ConsumerState<DeliveryScreen> {
  DeliveryLane _lane = DeliveryLane.ready;
  bool _laneTouched = false;
  String? _busyId;

  Future<void> _reload() async {
    try {
      ref.invalidate(deliveryBoardProvider);
      await ref.read(deliveryBoardProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _run(DeliveryOrder order, Future<void> Function() action, String done) async {
    if (_busyId != null) return;
    setState(() => _busyId = order.id);
    try {
      await action();
      unawaited(ref.read(orderBoardProvider.notifier).refresh());
      await _reload();
      if (mounted) showToast(context, done);
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _chooseRider(DeliveryOrder order, DeliveryBoard board) async {
    final pick = await showRiderSheet(
      context,
      order: order,
      riders: board.riders,
      provider: board.provider,
    );
    if (pick == null) return;
    final repo = ref.read(deliveryRepositoryProvider);
    await _run(
      order,
      () => repo.assignRider(
        order.id,
        riderId: pick.riderId,
        name: pick.name,
        phone: pick.phone,
        reference: pick.reference,
      ),
      pick.isNone ? 'Rider taken off order ${order.orderNo}.' : 'Rider chosen for order ${order.orderNo}.',
    );
  }

  Future<void> _sendOut(DeliveryOrder order, DeliveryBoard board) async {
    final repo = ref.read(deliveryRepositoryProvider);
    if (order.hasRider) {
      await _run(
        order,
        () => repo.dispatch(
          order.id,
          riderId: order.riderId,
          name: order.riderName,
          phone: order.riderPhone,
          reference: order.deliveryRef,
        ),
        'Order ${order.orderNo} is on its way.',
      );
      return;
    }
    final pick = await showRiderSheet(
      context,
      order: order,
      riders: board.riders,
      sendOut: true,
      provider: board.provider,
    );
    if (pick == null || pick.isNone) return;
    await _run(
      order,
      () => repo.dispatch(
        order.id,
        riderId: pick.riderId,
        name: pick.name,
        phone: pick.phone,
        reference: pick.reference,
      ),
      'Order ${order.orderNo} is on its way.',
    );
  }

  Future<void> _delivered(DeliveryOrder order) async {
    final cash = cashToCollect(order);
    final ok = await confirmAction(
      context,
      title: 'Mark order ${order.orderNo} as delivered?',
      message: cash == null
          ? 'The guest has received the order.'
          : 'The guest has received the order. The payment is still open, so remember to record the cash you collected.',
      confirmLabel: 'Mark delivered',
    );
    if (!ok) return;
    final repo = ref.read(ordersRepositoryProvider);
    await _run(order, () async => repo.setStatus(order.id, 'served'), 'Order ${order.orderNo} marked as delivered.');
  }

  DeliveryCard _card(DeliveryOrder order, DeliveryBoard board, DateTime now, String currency) {
    return DeliveryCard(
      key: ValueKey(order.id),
      order: order,
      now: now,
      currency: currency,
      canManage: board.canManage,
      canContacts: board.canContacts,
      busy: _busyId == order.id,
      onOpen: () => context.push(AppRoutes.orderDetail(order.id)),
      onChooseRider: () => _chooseRider(order, board),
      onSendOut: () => _sendOut(order, board),
      onDelivered: () => _delivered(order),
      onCall: (phone) => unawaited(callPhone(phone)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(selectedBranchProvider);
    final async = ref.watch(deliveryBoardProvider);
    final permissions = ref.watch(orderPermissionsProvider);
    final currency = ref.watch(currentBusinessProvider).valueOrNull?.currency ?? 'BDT';
    final board = async.valueOrNull;

    return AppPage(
      title: 'Deliveries',
      subtitle: branch == null ? null : (branch.nameEn ?? branch.nameBn),
      scroll: false,
      maxWidth: 1480,
      actions: [
        if (permissions.canManageDelivery || (board?.canManage ?? false))
          IconButton(
            tooltip: 'Riders',
            icon: const Icon(Icons.two_wheeler_rounded),
            onPressed: () => context.push(AppRoutes.riders),
          ),
        IconButton(
          tooltip: 'Delivery numbers',
          icon: const Icon(Icons.insights_rounded),
          onPressed: () => context.push(AppRoutes.deliveryStats),
        ),
      ],
      body: branch == null
          ? const EmptyState(
              icon: Icons.storefront_outlined,
              title: 'Choose a branch',
              message: 'Deliveries belong to one branch. Pick it at the top of the app.',
            )
          : AsyncValueView<DeliveryBoard?>(
              value: async,
              onRetry: () => ref.invalidate(deliveryBoardProvider),
              data: (data) {
                if (data == null) return const SizedBox.shrink();
                return NowBuilder(
                  builder: (context, now) => _Lanes(
                    board: data,
                    now: now,
                    selected: _lane,
                    onSelect: (lane) => setState(() {
                      _lane = lane;
                      _laneTouched = true;
                    }),
                    autoPick: !_laneTouched,
                    onAutoPick: (lane) => _lane = lane,
                    onRefresh: _reload,
                    cardFor: (order) => _card(order, data, now, currency),
                  ),
                );
              },
            ),
    );
  }
}

/// The four lanes: side by side on a wide screen, one at a time on a phone.
class _Lanes extends StatelessWidget {
  const _Lanes({
    required this.board,
    required this.now,
    required this.selected,
    required this.onSelect,
    required this.autoPick,
    required this.onAutoPick,
    required this.onRefresh,
    required this.cardFor,
  });

  final DeliveryBoard board;
  final DateTime now;
  final DeliveryLane selected;
  final ValueChanged<DeliveryLane> onSelect;

  /// Until the person picks a lane, show the one that needs attention first.
  final bool autoPick;
  final ValueChanged<DeliveryLane> onAutoPick;
  final Future<void> Function() onRefresh;
  final Widget Function(DeliveryOrder order) cardFor;

  @override
  Widget build(BuildContext context) {
    final groups = groupByLane(board.orders);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 960;

    if (board.orders.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: 420,
              child: EmptyState(
                icon: Icons.delivery_dining_outlined,
                title: 'No delivery orders right now',
                message: board.provider == null
                    ? 'Delivery orders appear here once guests place them or staff take them.'
                    : 'Delivery orders appear here once guests place them. Courier: ${board.provider}.',
              ),
            ),
          ],
        ),
      );
    }

    if (wide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final lane in DeliveryLane.values) ...[
              Expanded(
                child: _LaneColumn(
                  lane: lane,
                  orders: groups[lane]!,
                  cardFor: cardFor,
                ),
              ),
              if (lane != DeliveryLane.values.last) const SizedBox(width: Sp.md),
            ],
          ],
        ),
      );
    }

    var current = selected;
    if (autoPick) {
      for (final lane in [DeliveryLane.ready, DeliveryLane.preparing, DeliveryLane.onTheRoad]) {
        if (groups[lane]!.isNotEmpty) {
          current = lane;
          break;
        }
      }
      onAutoPick(current);
    }
    final orders = groups[current]!;

    return Column(
      children: [
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm),
            children: [
              for (final lane in DeliveryLane.values)
                Padding(
                  padding: const EdgeInsets.only(right: Sp.sm),
                  child: ChoiceChip(
                    label: Text('${laneTitle(lane)}  ${groups[lane]!.length}'),
                    selected: lane == current,
                    onSelected: (_) => onSelect(lane),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: onRefresh,
            child: orders.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      SizedBox(
                        height: 320,
                        child: EmptyState(
                          icon: Icons.inbox_outlined,
                          title: laneTitle(current),
                          message: laneEmpty(current),
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
                    itemCount: orders.length,
                    separatorBuilder: (context, index) => const SizedBox(height: Sp.md),
                    itemBuilder: (context, index) => cardFor(orders[index]),
                  ),
          ),
        ),
      ],
    );
  }
}

class _LaneColumn extends StatelessWidget {
  const _LaneColumn({required this.lane, required this.orders, required this.cardFor});

  final DeliveryLane lane;
  final List<DeliveryOrder> orders;
  final Widget Function(DeliveryOrder order) cardFor;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: context.colors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.sm),
            child: Row(
              children: [
                Expanded(child: Text(laneTitle(lane), style: context.textStyles.titleSmall)),
                StatusPill('${orders.length}', tone: orders.isEmpty ? PillTone.neutral : PillTone.info),
              ],
            ),
          ),
          Divider(height: 1, color: palette.line),
          Expanded(
            child: orders.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Sp.lg),
                      child: Text(
                        laneEmpty(lane),
                        textAlign: TextAlign.center,
                        style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(Sp.md),
                    itemCount: orders.length,
                    separatorBuilder: (context, index) => const SizedBox(height: Sp.md),
                    itemBuilder: (context, index) => cardFor(orders[index]),
                  ),
          ),
        ],
      ),
    );
  }
}
