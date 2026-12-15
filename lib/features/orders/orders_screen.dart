import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../delivery/delivery_providers.dart';
import '../scheduled/scheduled_providers.dart';
import '../shell/branch_switcher.dart';
import 'order_board_controller.dart';
import 'order_summary.dart';
import 'widgets/live_board.dart';
import 'widgets/order_bits.dart';
import 'widgets/order_filter_bar.dart';
import 'widgets/order_history_view.dart';

enum _OrdersTab { live, history }

/// The restaurant's orders: the live board (what needs work now) and the
/// history of finished orders.
class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});

  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen> {
  _OrdersTab _tab = _OrdersTab.live;
  BoardMode _mode = BoardMode.board;
  OrderFilter _filter = const OrderFilter();
  int _historyToken = 0;

  Future<void> _refresh() async {
    if (_tab == _OrdersTab.history) {
      setState(() => _historyToken++);
      return;
    }
    await ref.read(orderBoardProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(selectedBranchProvider);
    if (branch == null) {
      final loading = ref.watch(branchesProvider).isLoading;
      return AppPage(
        title: 'Orders',
        scroll: false,
        body: loading
            ? const LoadingView()
            : EmptyState(
                icon: Icons.storefront_outlined,
                title: 'Add a branch to receive orders',
                message: 'Orders belong to a branch. Create your first branch and customers can start ordering.',
                actionLabel: 'Add branch',
                onAction: () => context.push(AppRoutes.branchNew),
              ),
      );
    }

    final board = ref.watch(orderBoardProvider);
    final live = _tab == _OrdersTab.live;
    final can = ref.watch(orderPermissionsProvider);
    final deliveryCount = can.canOperate ? ref.watch(deliveryAttentionProvider) : 0;
    final bookedCount = can.canOperate ? ref.watch(scheduledSoonCountProvider) : 0;

    return AppPage(
      title: 'Orders',
      scroll: false,
      maxWidth: 1600,
      floatingActionButton: live && can.canCreateOrders
          ? FloatingActionButton.extended(
              onPressed: () => context.push(AppRoutes.orderNew),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New order'),
            )
          : null,
      actions: [
        if (live)
          IconButton(
            tooltip: _mode == BoardMode.board ? 'Show as a list' : 'Show as a board',
            icon: Icon(
              _mode == BoardMode.board ? Icons.view_agenda_outlined : Icons.view_column_outlined,
            ),
            onPressed: () => setState(
              () => _mode = _mode == BoardMode.board ? BoardMode.list : BoardMode.board,
            ),
          ),
        IconButton(
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh_rounded),
          onPressed: _refresh,
        ),
      ],
      body: Column(
        children: [
          if (live && board.soundBlocked)
            _Banner(
              icon: Icons.volume_off_rounded,
              text: 'Your browser is blocking the new-order sound.',
              actionLabel: 'Tap to enable',
              tone: PillTone.warning,
              onAction: () => ref.read(orderBoardProvider.notifier).enableSound(),
            ),
          if (live && board.error != null && board.hasData)
            _Banner(
              icon: Icons.cloud_off_rounded,
              text: 'Could not refresh. Showing the last orders we received.',
              actionLabel: 'Try again',
              tone: PillTone.danger,
              onAction: () => ref.read(orderBoardProvider.notifier).refresh(),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.sm),
            child: Wrap(
              spacing: Sp.md,
              runSpacing: Sp.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 240,
                  child: SegmentedChoice<_OrdersTab>(
                    options: const [
                      ChoiceOption(value: _OrdersTab.live, label: 'Live'),
                      ChoiceOption(value: _OrdersTab.history, label: 'History'),
                    ],
                    value: _tab,
                    onChanged: (t) => setState(() => _tab = t),
                  ),
                ),
                const BranchSwitcher(),
                if (live && can.canOperate) ...[
                  _Shortcut(
                    icon: Icons.delivery_dining_outlined,
                    label: 'Deliveries',
                    count: deliveryCount,
                    onTap: () => context.push(AppRoutes.delivery),
                  ),
                  _Shortcut(
                    icon: Icons.event_available_outlined,
                    label: 'Booked',
                    count: bookedCount,
                    onTap: () => context.push(AppRoutes.scheduled),
                  ),
                ],
                if (live)
                  Tooltip(
                    message: board.live
                        ? 'Orders appear the moment they arrive'
                        : 'Checking for new orders every few seconds',
                    child: StatusPill(
                      board.live ? 'Live' : 'Checking often',
                      tone: board.live ? PillTone.success : PillTone.neutral,
                      icon: board.live ? Icons.bolt_rounded : Icons.sync_rounded,
                    ),
                  ),
                if (live && board.hasData)
                  Text(
                    _summary(board),
                    style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
                  ),
              ],
            ),
          ),
          Expanded(child: live ? _liveBody(board) : OrderHistoryView(branchId: branch.id, reloadToken: _historyToken)),
        ],
      ),
    );
  }

  String _summary(OrderBoardState board) {
    final open = board.orders.length;
    final parts = <String>[
      '$open open',
      if (board.attention > 0) '${board.attention} new',
      if (board.overdue > 0) '${board.overdue} waiting too long',
    ];
    return parts.join(', ');
  }

  Widget _liveBody(OrderBoardState board) {
    if (!board.hasData) {
      if (board.error != null) {
        return ErrorState(
          title: 'Could not load orders',
          message: friendlyError(board.error!),
          onRetry: () => ref.read(orderBoardProvider.notifier).refresh(),
        );
      }
      return const SkeletonList();
    }
    final shown = applyFilter(board.orders, _filter);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.sm),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: OrderFilterBar(
                filter: _filter,
                onChanged: (f) => setState(() => _filter = f),
              ),
            ),
          ),
        ),
        Expanded(
          child: NowBuilder(
            builder: (context, now) => LiveBoard(
              orders: shown,
              mode: _mode,
              now: now,
              alertMinutes: board.alertMinutes,
              filtered: _filter.isActive,
              onRefresh: () => ref.read(orderBoardProvider.notifier).refresh(),
            ),
          ),
        ),
      ],
    );
  }
}

/// A small button to a related board, with the number that needs attention.
class _Shortcut extends StatelessWidget {
  const _Shortcut({required this.icon, required this.label, required this.count, required this.onTap});

  final IconData icon;
  final String label;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon, size: 18),
      label: Text(count > 0 ? '$label  $count' : label),
      onPressed: onTap,
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.text,
    required this.actionLabel,
    required this.onAction,
    required this.tone,
  });

  final IconData icon;
  final String text;
  final String actionLabel;
  final VoidCallback onAction;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final danger = tone == PillTone.danger;
    final background = danger ? palette.dangerSoft : palette.warningSoft;
    final foreground = danger ? palette.danger : palette.warning;
    return Container(
      width: double.infinity,
      color: background,
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm),
      child: Row(
        children: [
          Icon(icon, size: 20, color: foreground),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              text,
              style: context.textStyles.bodyMedium?.copyWith(color: foreground),
            ),
          ),
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(foregroundColor: foreground),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}
