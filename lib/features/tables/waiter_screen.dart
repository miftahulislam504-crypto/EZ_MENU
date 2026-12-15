import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/logic/sold_out.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../kitchen/kitchen_logic.dart';
import '../orders/orders_repository.dart';
import '../orders/widgets/order_bits.dart';
import '../ordering/order_models.dart';
import 'table_models.dart';
import 'tables_providers.dart';
import 'tables_repository.dart';
import 'widgets/table_tile.dart';

/// The waiter's own view: dishes to carry out, guests calling, bills to bring,
/// and the tables they look after.
class WaiterScreen extends ConsumerStatefulWidget {
  const WaiterScreen({super.key});

  @override
  ConsumerState<WaiterScreen> createState() => _WaiterScreenState();
}

class _WaiterScreenState extends ConsumerState<WaiterScreen> {
  String? _busyId;

  Future<void> _refresh() async {
    ref.invalidate(tableBoardProvider);
    try {
      await ref.refresh(waiterBoardProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _do(String id, Future<void> Function() action, {String? success}) async {
    if (_busyId != null) return;
    setState(() => _busyId = id);
    await runWithToast(
      context,
      () async {
        await action();
        await _refresh();
      },
      onError: friendlyError,
      successMessage: success,
    );
    if (mounted) setState(() => _busyId = null);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(waiterBoardProvider);
    final branch = ref.watch(selectedBranchProvider);
    final access = ref.watch(accessProfileProvider);
    final currency = ref.watch(currentBusinessProvider).valueOrNull?.currency ?? 'BDT';
    final tables = ref.watch(tableBoardProvider).valueOrNull?.tables ?? const <TableInfo>[];

    return AppPage(
      title: 'My service',
      scroll: false,
      maxWidth: 1100,
      actions: [
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
      ],
      body: branch == null
          ? const EmptyState(
              icon: Icons.storefront_outlined,
              title: 'No branch to show',
              message: 'Service belongs to a branch.',
            )
          : AsyncValueView<WaiterBoard?>(
              value: async,
              onRetry: _refresh,
              loading: const SkeletonList(),
              data: (board) {
                if (board == null) return const LoadingView();
                return NowBuilder(builder: (context, now) => _content(board, now, access, currency, tables));
              },
            ),
    );
  }

  Widget _content(WaiterBoard board, DateTime now, AccessProfile access, String currency, List<TableInfo> tables) {
    final canServe = access.has(Perm.ordersOperate);
    final canOperate = access.has(Perm.tablesOperate);
    final mine = board.myTableIds.toSet();
    final myTables = [for (final t in tables) if (mine.contains(t.id)) t];

    // A bill request that a guest sent can be acknowledged, which marks the
    // bill as presented.
    final billRequests = <String, ServiceRequestInfo>{
      for (final r in board.requests)
        if (r.isBill && r.sessionId != null) r.sessionId!: r,
    };
    final calls = [for (final r in board.requests) if (!r.isBill) r];

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
        children: [
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              StatusPill('Ready to serve ${board.ready.length}',
                  tone: board.ready.isEmpty ? PillTone.neutral : PillTone.success),
              StatusPill('Calls ${calls.length}', tone: calls.isEmpty ? PillTone.neutral : PillTone.warning),
              StatusPill('Bills ${board.bills.length}', tone: board.bills.isEmpty ? PillTone.neutral : PillTone.warning),
              StatusPill('My tables ${myTables.length}', tone: PillTone.info),
            ],
          ),
          const SizedBox(height: Sp.lg),
          const SectionTitle('Ready to serve'),
          if (board.ready.isEmpty)
            const _Quiet('No dishes are waiting in the kitchen window.')
          else
            ListGroup(
              children: [
                for (final r in board.ready)
                  ListRow(
                    leading: IconBadge(Icons.room_service_outlined,
                        color: context.palette.success, background: context.palette.successSoft),
                    title: '${r.tableName ?? 'Table'} - Order #${r.orderNo}',
                    subtitle: [
                      r.itemCount == 1 ? '1 dish' : '${r.itemCount} dishes',
                      if (r.readyAt != null) 'ready ${elapsedText(minutesSince(r.readyAt, now))}',
                    ].join(', '),
                    onTap: () => context.push(AppRoutes.orderDetail(r.orderId)),
                    trailing: canServe
                        ? TextButton(
                            onPressed: _busyId == r.orderId
                                ? null
                                : () => _do(
                                      r.orderId,
                                      () async {
                                        await ref
                                            .read(ordersRepositoryProvider)
                                            .setStatus(r.orderId, OrderStatus.served);
                                      },
                                      success: 'Marked as served',
                                    ),
                            child: const Text('Mark served'),
                          )
                        : null,
                  ),
              ],
            ),
          const SizedBox(height: Sp.xl),
          const SectionTitle('Calls'),
          if (calls.isEmpty)
            const _Quiet('No guest is calling.')
          else
            ListGroup(
              children: [
                for (final r in calls)
                  ListRow(
                    leading: IconBadge(Icons.notifications_active_rounded,
                        color: context.palette.warning, background: context.palette.warningSoft),
                    title: r.tableName ?? 'Table',
                    subtitle: r.acknowledged
                        ? 'Seen, waiting ${elapsedText(minutesSince(r.createdAt, now))}'
                        : 'Waiting ${elapsedText(minutesSince(r.createdAt, now))}',
                    onTap: r.sessionId == null ? null : () => context.push(AppRoutes.tableSession(r.sessionId!)),
                    trailing: canOperate
                        ? TextButton(
                            onPressed: _busyId == r.id
                                ? null
                                : () => _do(
                                      r.id,
                                      () => ref
                                          .read(tablesRepositoryProvider)
                                          .updateRequest(r.id, r.acknowledged ? 'done' : 'acknowledged'),
                                    ),
                            child: Text(r.acknowledged ? 'Done' : 'Acknowledge'),
                          )
                        : null,
                  ),
              ],
            ),
          const SizedBox(height: Sp.xl),
          const SectionTitle('Bills to bring'),
          if (board.bills.isEmpty)
            const _Quiet('No table has asked for the bill.')
          else
            ListGroup(
              children: [
                for (final b in board.bills)
                  ListRow(
                    leading: const IconBadge(Icons.receipt_long_rounded),
                    title: '${b.tableName ?? 'Table'} - Bill',
                    subtitle: b.presentedAt != null
                        ? 'Brought at ${formatClock12(b.presentedAt!.toLocal())}'
                        : 'Waiting ${elapsedText(minutesSince(b.requestedAt, now))}'
                            '${b.requestedBy == null ? '' : ', asked by ${b.requestedBy}'}',
                    showChevron: true,
                    onTap: () => context.push(AppRoutes.tableSession(b.sessionId)),
                    trailing: canOperate && b.presentedAt == null && billRequests.containsKey(b.sessionId)
                        ? TextButton(
                            onPressed: _busyId == b.sessionId
                                ? null
                                : () => _do(
                                      b.sessionId,
                                      () => ref
                                          .read(tablesRepositoryProvider)
                                          .updateRequest(billRequests[b.sessionId]!.id, 'acknowledged'),
                                      success: 'Marked as brought to the table',
                                    ),
                            child: const Text('Mark brought'),
                          )
                        : null,
                  ),
              ],
            ),
          const SizedBox(height: Sp.xl),
          const SectionTitle('My tables'),
          if (myTables.isEmpty)
            const _Quiet('No table is assigned to you yet. Seat guests from the Tables tab and they appear here.')
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 240,
                mainAxisExtent: 128,
                crossAxisSpacing: Sp.md,
                mainAxisSpacing: Sp.md,
              ),
              itemCount: myTables.length,
              itemBuilder: (_, i) {
                final t = myTables[i];
                final id = t.session?.id;
                return TableTile(
                  table: t,
                  now: now,
                  currency: currency,
                  mine: true,
                  onTap: id == null ? () => context.go(AppRoutes.tables) : () => context.push(AppRoutes.tableSession(id)),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _Quiet extends StatelessWidget {
  const _Quiet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      child: Text(text, style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted)),
    );
  }
}
