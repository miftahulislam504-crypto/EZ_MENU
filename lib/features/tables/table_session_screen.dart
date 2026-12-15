import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/logic/money.dart';
import '../../core/logic/sold_out.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../staff/assign_sheet.dart';
import '../staff/team.dart';
import '../staff/team_models.dart';
import 'table_logic.dart';
import 'table_models.dart';
import 'tables_providers.dart';
import 'tables_repository.dart';
import 'widgets/bill_sheets.dart';
import 'widgets/session_bill_view.dart';
import 'widgets/session_sheets.dart';

/// One sitting: who is at the table, what was ordered, what is owed, and the
/// things staff do with it (take payment, split, merge, move, clear).
class TableSessionScreen extends ConsumerStatefulWidget {
  const TableSessionScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<TableSessionScreen> createState() => _TableSessionScreenState();
}

class _TableSessionScreenState extends ConsumerState<TableSessionScreen> {
  bool _busy = false;

  String get _id => widget.sessionId;

  Future<void> _reload() async {
    ref.invalidate(tableBoardProvider);
    try {
      await ref.refresh(tableSessionProvider(_id).future);
    } catch (_) {
      // The view shows the error.
    }
  }

  /// Runs a change, then reloads the sitting and the board.
  Future<bool> _run(Future<Object?> Function() action, {String? success}) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final ok = await runWithToast(
      context,
      () async {
        await action();
        await _reload();
      },
      onError: friendlyError,
      successMessage: success,
    );
    if (mounted) setState(() => _busy = false);
    return ok;
  }

  Future<List<TableInfo>> _boardTables() async {
    final board = ref.read(tableBoardProvider).valueOrNull ?? await ref.read(tableBoardProvider.future);
    return board?.tables ?? const <TableInfo>[];
  }

  // ---- payment -------------------------------------------------------------------------------

  Future<void> _collect(SessionView view) async {
    final updated = await showPayBillSheet(context, view: view);
    if (updated != null && mounted) {
      showToast(context, 'Payment recorded');
    }
    await _reload();
  }

  Future<void> _split(SessionView view) async {
    await showSplitBillSheet(context, view: view);
    await _reload();
  }

  Future<void> _toggleBill(SessionView view) {
    final asked = view.session.billRequestedAt != null;
    return _run(
      () => ref.read(tablesRepositoryProvider).setBillRequested(_id, !asked),
      success: asked ? 'Bill request removed' : 'Marked as bill requested',
    );
  }

  Future<void> _request(ServiceRequestInfo request, String status) => _run(
        () => ref.read(tablesRepositoryProvider).updateRequest(request.id, status),
      );

  // ---- the sitting --------------------------------------------------------------------------

  Future<void> _takeOrder(SessionView view) async {
    await context.push<Object?>(AppRoutes.orderNewFor(sessionId: view.session.id));
    if (mounted) await _reload();
  }

  Future<void> _edit(SessionView view) async {
    final updated = await showEditSittingSheet(context, view: view);
    if (updated != null) await _reload();
  }

  Future<void> _changeWaiter(SessionView view) async {
    final branchId = view.session.branchId ?? ref.read(selectedBranchProvider)?.id;
    if (branchId == null) return;
    final choice = await showAssignStaffSheet(
      context,
      branchId: branchId,
      title: 'Waiter for this table',
      currentUserId: view.session.waiterId,
    );
    if (choice == null || !mounted) return;
    await _run(
      () => ref.read(tablesRepositoryProvider).updateSession(
            _id,
            waiterId: choice.userId,
            clearWaiter: choice.userId == null,
          ),
      success: choice.userId == null ? 'Waiter removed' : 'Waiter changed',
    );
  }

  Future<void> _merge(SessionView view) async {
    final tables = await _boardTables();
    if (!mounted) return;
    final targets = mergeTargets(tables, exclude: view.openTables.map((t) => t.id));
    final picked = await showPickTableSheet(
      context,
      title: 'Merge another table',
      hint: 'A free table joins this sitting. A table with its own guests brings its bill onto this one.',
      tables: targets,
      emptyMessage: 'There is no other table to merge.',
    );
    if (picked == null || !mounted) return;
    if (picked.isOccupied) {
      final ok = await confirmAction(
        context,
        title: 'Merge ${picked.name} into this bill?',
        message: 'Its orders and payments move onto this bill. This cannot be undone.',
        confirmLabel: 'Merge',
      );
      if (!ok || !mounted) return;
    }
    await _run(
      () => ref.read(tablesRepositoryProvider).mergeTable(_id, picked.id),
      success: '${picked.name} joined this table',
    );
  }

  Future<TableInfo?> _pickOpenTable(SessionView view, String title, String hint) async {
    final tables = await _boardTables();
    if (!mounted) return null;
    final open = view.openTables.map((t) => t.id).toSet();
    final mine = [for (final t in tables) if (open.contains(t.id)) t];
    if (mine.length == 1) return mine.first;
    return showPickTableSheet(context, title: title, hint: hint, tables: mine);
  }

  Future<void> _move(SessionView view) async {
    final from = await _pickOpenTable(view, 'Which table is moving?', 'The guests and their orders move to another table.');
    if (from == null || !mounted) return;
    final tables = await _boardTables();
    if (!mounted) return;
    final targets = transferTargets(tables, exclude: view.openTables.map((t) => t.id));
    final to = await showPickTableSheet(
      context,
      title: 'Move ${from.name} to',
      hint: 'Only free tables are shown.',
      tables: targets,
      emptyMessage: 'No free table to move to.',
    );
    if (to == null || !mounted) return;
    await _run(
      () => ref.read(tablesRepositoryProvider).transferTable(_id, from.id, to.id),
      success: 'Moved to ${to.name}',
    );
  }

  Future<void> _release(SessionView view) async {
    final table = await _pickOpenTable(view, 'Release which table?', 'The bill stays; the guests leave this table.');
    if (table == null || !mounted) return;
    final ok = await confirmAction(
      context,
      title: 'Release ${table.name}?',
      message: 'The table is freed for cleaning. Orders and payments stay on this bill.',
      confirmLabel: 'Release',
    );
    if (!ok || !mounted) return;
    await _run(
      () => ref.read(tablesRepositoryProvider).releaseTable(_id, table.id),
      success: '${table.name} released',
    );
  }

  Future<void> _close(SessionView view) async {
    final blocker = closeBlocker(view);
    if (blocker != null) {
      showToast(context, blocker, isError: true);
      return;
    }
    final due = view.money.due;
    final ok = await confirmAction(
      context,
      title: 'Clear this table?',
      message: due > 0.004
          ? '${formatMoney(due, currency: view.money.currency)} is still unpaid. Clearing the table does not collect it.'
          : 'The bill is settled. The table moves to cleaning.',
      confirmLabel: 'Clear table',
      destructive: due > 0.004,
    );
    if (!ok || !mounted) return;
    final done = await _run(
      () => ref.read(tablesRepositoryProvider).closeSession(_id),
      success: 'Table cleared',
    );
    if (done && mounted && context.canPop()) context.pop();
  }

  // ---- screen ---------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(tableSessionProvider(_id));
    final access = ref.watch(accessProfileProvider);
    final team = ref.watch(teamProvider).valueOrNull ?? const <TeamMember>[];
    final view = async.valueOrNull;
    final names = view == null
        ? const <String>[]
        : (view.openTables.isNotEmpty ? view.openTables : view.tables).map((t) => t.name).toList();
    final title = names.isEmpty
        ? 'Table bill'
        : names.length == 1
            ? names.first
            : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

    final canOperate = access.has(Perm.tablesOperate);
    final isOpen = view?.session.isOpen ?? false;

    return AppPage(
      title: title,
      subtitle: view == null ? null : (isOpen ? seatedText(view.session.openedAt, DateTime.now()) : 'Cleared'),
      scroll: false,
      actions: [
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _reload),
        if (view != null && isOpen && canOperate)
          PopupMenuButton<String>(
            tooltip: 'Table actions',
            enabled: !_busy,
            onSelected: (v) {
              switch (v) {
                case 'edit':
                  _edit(view);
                case 'waiter':
                  _changeWaiter(view);
                case 'merge':
                  _merge(view);
                case 'move':
                  _move(view);
                case 'release':
                  _release(view);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'edit', child: Text('Guests and note')),
              const PopupMenuItem(value: 'waiter', child: Text('Change waiter')),
              const PopupMenuItem(value: 'merge', child: Text('Merge another table')),
              const PopupMenuItem(value: 'move', child: Text('Move to another table')),
              if (view.openTables.length > 1) const PopupMenuItem(value: 'release', child: Text('Release a table')),
            ],
          ),
      ],
      body: AsyncValueView<SessionView>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonList(),
        data: (v) => _content(v, access, team),
      ),
    );
  }

  Widget _content(SessionView view, AccessProfile access, List<TeamMember> team) {
    final session = view.session;
    final cur = view.money.currency;
    final isOpen = session.isOpen;
    final canOperate = access.has(Perm.tablesOperate);
    final canPay = access.has(Perm.ordersPayment);
    final canOrder = access.has(Perm.ordersCreate);
    final waiter = session.waiterName ?? teamName(team, session.waiterId);
    final openRequests = [for (final r in view.requests) if (r.status == 'open' || r.status == 'acknowledged') r];
    final payable = payableItems(view).isNotEmpty;
    final billAsked = session.billRequestedAt != null;
    final blocker = closeBlocker(view);
    final closedLine = [
      if (session.closedAt != null) formatClock12(session.closedAt!.toLocal()),
      if (session.closeReason != null) session.closeReason!,
    ].join(' - ');

    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
        children: [
          if (!isOpen)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.lg),
              child: ListGroup(
                children: [
                  ListRow(
                    leading: const IconBadge(Icons.check_circle_outline_rounded),
                    title: 'This table was cleared',
                    subtitle: closedLine.isEmpty ? null : closedLine,
                  ),
                ],
              ),
            ),
          ListGroup(
            children: [
              ListRow(
                leading: const IconBadge(Icons.groups_2_outlined),
                title: 'Guests',
                subtitle: session.guests == null ? 'Not counted' : '${session.guests}',
                showChevron: isOpen && canOperate,
                onTap: isOpen && canOperate ? () => _edit(view) : null,
              ),
              ListRow(
                leading: const IconBadge(Icons.person_outline_rounded),
                title: 'Waiter',
                subtitle: waiter ?? 'Not assigned',
                showChevron: isOpen && canOperate,
                onTap: isOpen && canOperate ? () => _changeWaiter(view) : null,
              ),
              if (session.note != null)
                ListRow(leading: const IconBadge(Icons.sticky_note_2_outlined), title: 'Note', subtitle: session.note),
            ],
          ),
          if (openRequests.isNotEmpty) ...[
            const SizedBox(height: Sp.lg),
            ListGroup(
              title: 'Needs attention',
              children: [
                for (final r in openRequests)
                  ListRow(
                    leading: IconBadge(
                      r.isBill ? Icons.receipt_long_rounded : Icons.notifications_active_rounded,
                      color: context.palette.warning,
                      background: context.palette.warningSoft,
                    ),
                    title: RequestKind.label(r.kind),
                    subtitle: r.acknowledged ? 'Seen, not done yet' : 'Waiting',
                    trailing: canOperate
                        ? TextButton(
                            onPressed: _busy ? null : () => _request(r, r.acknowledged ? 'done' : 'acknowledged'),
                            child: Text(r.acknowledged ? 'Done' : 'Acknowledge'),
                          )
                        : null,
                  ),
              ],
            ),
          ],
          const SizedBox(height: Sp.lg),
          SessionMoneyCard(money: view.money, billRequested: billAsked),
          if (isOpen) ...[
            const SizedBox(height: Sp.lg),
            Wrap(
              spacing: Sp.sm,
              runSpacing: Sp.sm,
              children: [
                if (canOrder)
                  AppButton(
                    label: 'Take an order',
                    icon: Icons.add_rounded,
                    kind: AppButtonKind.tonal,
                    onPressed: _busy ? null : () => _takeOrder(view),
                  ),
                if (canPay && canTakePayment(view))
                  AppButton(
                    label: 'Collect payment',
                    icon: Icons.payments_outlined,
                    onPressed: _busy ? null : () => _collect(view),
                  ),
                if (canPay && canTakePayment(view) && payable)
                  AppButton(
                    label: 'Split the bill',
                    icon: Icons.call_split_rounded,
                    kind: AppButtonKind.tonal,
                    onPressed: _busy ? null : () => _split(view),
                  ),
                if (canOperate)
                  AppButton(
                    label: billAsked ? 'Remove bill request' : 'Mark bill requested',
                    icon: Icons.receipt_long_outlined,
                    kind: AppButtonKind.secondary,
                    onPressed: _busy ? null : () => _toggleBill(view),
                  ),
              ],
            ),
          ],
          const SizedBox(height: Sp.xl),
          SectionTitle('Orders (${view.orders.length})'),
          if (view.orders.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: Sp.lg),
              child: Text('Nothing has been ordered for this table yet.'),
            )
          else
            for (final order in view.orders)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.md),
                child: SessionOrderCard(
                  order: order,
                  currency: cur,
                  onOpen: () => context.push(AppRoutes.orderDetail(order.id)),
                ),
              ),
          if (view.cancelledCount > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(
                view.cancelledCount == 1
                    ? '1 cancelled order is not shown.'
                    : '${view.cancelledCount} cancelled orders are not shown.',
                style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
              ),
            ),
          if (view.payments.isNotEmpty) ...[
            const SizedBox(height: Sp.lg),
            const SectionTitle('Payments'),
            SessionPaymentsList(payments: view.payments, currency: cur),
          ],
          if (isOpen && canOperate) ...[
            const SizedBox(height: Sp.xl),
            const SectionTitle('Finish'),
            AppButton(
              label: 'Clear the table',
              icon: Icons.cleaning_services_outlined,
              kind: AppButtonKind.secondary,
              expand: true,
              onPressed: _busy ? null : () => _close(view),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Sp.sm),
              child: Text(
                blocker ?? 'Use this when the guests have left. The table moves to cleaning.',
                style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
