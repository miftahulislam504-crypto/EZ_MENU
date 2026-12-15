import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import '../../core/widgets/widgets.dart';
import '../orders/widgets/order_bits.dart';
import '../shell/branch_switcher.dart';
import '../staff/assign_sheet.dart';
import '../staff/team.dart';
import 'table_logic.dart';
import 'table_models.dart';
import 'tables_providers.dart';
import 'tables_repository.dart';
import '../reservations/reservations_repository.dart';
import 'widgets/attention_panel.dart';
import 'widgets/floor_plan_view.dart';
import 'widgets/table_sheets.dart';
import 'widgets/table_tile.dart';

/// Every table of the branch: free, seated, waiting for the bill, being
/// cleaned or held. Shown as a floor plan or as a list of tiles.
class TablesScreen extends ConsumerStatefulWidget {
  const TablesScreen({super.key});

  @override
  ConsumerState<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends ConsumerState<TablesScreen> {
  TableFilter _filter = const TableFilter();
  bool _plan = true;
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      await ref.refresh(tableBoardProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _request(AttentionRow row, String status) async {
    final id = row.requestId;
    if (id == null) return;
    try {
      await ref.read(tablesRepositoryProvider).updateRequest(id, status);
      await _refresh();
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  void _openAttention(AttentionRow row) {
    final id = row.sessionId;
    if (id != null) context.push(AppRoutes.tableSession(id));
  }

  Future<void> _tapTable(TableInfo table, String branchId) async {
    final access = ref.read(accessProfileProvider);
    final canOperate = access.has(Perm.tablesOperate);
    final canOrder = access.has(Perm.ordersCreate);
    final me = ref.read(currentUserIdProvider);
    final team = ref.read(teamProvider).valueOrNull ?? const <TeamMember>[];
    final waiterName = teamName(team, table.session?.waiterId ?? table.assignedWaiterId);
    final currency = ref.read(currentBusinessProvider).valueOrNull?.currency ?? 'BDT';

    final names = table.session?.tables.isNotEmpty == true ? table.session!.tables : [table.name];
    final title = names.length == 1
        ? names.first
        : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

    await showAppSheet<void>(
      context,
      title: title,
      builder: (sheetContext) {
        void close() => Navigator.of(sheetContext).pop();
        final status = table.status;
        final rows = <Widget>[];

        void add(IconData icon, String title, String? subtitle, VoidCallback onTap) {
          rows.add(ListRow(leading: IconBadge(icon), title: title, subtitle: subtitle, onTap: () {
            close();
            onTap();
          }));
        }

        if (table.isOccupied && table.session != null) {
          final id = table.session!.id;
          add(Icons.receipt_long_rounded, 'Open the bill', 'Orders, payment, moving and clearing the table',
              () => context.push(AppRoutes.tableSession(id)));
          if (canOrder) {
            add(Icons.add_circle_outline_rounded, 'Take an order', 'Add dishes to this bill',
                () => context.push(AppRoutes.orderNewFor(sessionId: id)));
          }
        } else {
          if (canOrder && (status == TableStatus.available || status == TableStatus.reserved)) {
            add(Icons.add_circle_outline_rounded, 'Take an order', 'Start an order for this table',
                () => context.push(AppRoutes.orderNewFor(tableId: table.id)));
          }
          if (canOperate && (status == TableStatus.available || status == TableStatus.reserved)) {
            add(Icons.event_seat_outlined, 'Seat guests', 'Open a bill for this table', () async {
              final view = await showSeatGuestsSheet(
                context,
                table: table,
                branchId: branchId,
                suggestedWaiterId: access.role == 'waiter' ? me : null,
              );
              if (view != null && mounted) {
                await _refresh();
                if (mounted) context.push(AppRoutes.tableSession(view.session.id));
              }
            });
          }
          if (canOperate && status == TableStatus.available) {
            add(Icons.bookmark_border_rounded, 'Hold for a booking', 'Shows as reserved on the board', () async {
              final saved = await showReserveSheet(context, table: table);
              if (saved == true && mounted) await _refresh();
            });
            add(Icons.cleaning_services_outlined, 'Mark as being cleaned', null,
                () => _setStatus(table, TableStatus.cleaning));
          }
          if (canOperate && status == TableStatus.cleaning) {
            add(Icons.check_circle_outline_rounded, 'Mark as available', 'The table is clean and free',
                () => _setStatus(table, TableStatus.available));
          }
          if (canOperate && status == TableStatus.reserved) {
            add(Icons.bookmark_remove_outlined, 'Release the hold', null,
                () => _setStatus(table, TableStatus.available));
          }
        }
        if (canOperate && !table.isOccupied) {
          add(Icons.person_outline_rounded, 'Default waiter', waiterName ?? 'Not assigned', () async {
            final choice = await showAssignStaffSheet(
              context,
              branchId: branchId,
              title: 'Default waiter for ${table.name}',
              currentUserId: table.assignedWaiterId,
            );
            if (choice == null || !mounted) return;
            try {
              await ref.read(tablesRepositoryProvider).assignTableWaiter(table.id, choice.userId);
              await _refresh();
            } catch (error) {
              if (mounted) showToast(context, friendlyError(error), isError: true);
            }
          });
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 2, bottom: Sp.md),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusPill(TableStatus.label(status), tone: tableTone(status)),
                    Text(
                      tableSubtitle(table, DateTime.now(), currency: currency),
                      style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                    ),
                  ],
                ),
              ),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(Sp.lg),
                  child: Text('Your role can look at this table but not change it.'),
                )
              else
                ListGroup(children: rows),
            ],
          ),
        );
      },
    );
  }

  Future<void> _setStatus(TableInfo table, String status) async {
    try {
      await ref.read(tablesRepositoryProvider).setTableStatus(table.id, status);
      await _refresh();
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(selectedBranchProvider);
    final access = ref.watch(accessProfileProvider);
    final async = ref.watch(tableBoardProvider);
    final me = ref.watch(currentUserIdProvider);
    final currency = ref.watch(currentBusinessProvider).valueOrNull?.currency ?? 'BDT';

    if (branch == null) {
      return AppPage(
        title: 'Tables',
        scroll: false,
        body: ref.watch(branchesProvider).isLoading
            ? const LoadingView()
            : const EmptyState(
                icon: Icons.storefront_outlined,
                title: 'No branch to show',
                message: 'Tables belong to a branch.',
              ),
      );
    }

    final canFloors = access.has(Perm.operationsManage);
    final canReports = access.has(Perm.reportsView);

    return AppPage(
      title: 'Tables',
      scroll: false,
      maxWidth: 1400,
      actions: [
        IconButton(
          tooltip: _plan ? 'Show as a list' : 'Show the floor plan',
          icon: Icon(_plan ? Icons.grid_view_rounded : Icons.map_outlined),
          onPressed: () => setState(() => _plan = !_plan),
        ),
        IconButton(
          tooltip: 'Reservations',
          icon: Badge(
            isLabelVisible: ref.watch(pendingReservationsProvider) > 0,
            label: Text('${ref.watch(pendingReservationsProvider)}'),
            child: const Icon(Icons.event_seat_outlined),
          ),
          onPressed: () => context.push(AppRoutes.reservations),
        ),
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: (v) {
            switch (v) {
              case 'requests':
                context.push(AppRoutes.serviceRequests);
              case 'floors':
                context.push(AppRoutes.floors);
              case 'waiters':
                context.push(AppRoutes.waiterPerformance);
              case 'qr':
                context.go(AppRoutes.qr);
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'requests', child: Text('Calls and bill requests')),
            if (canFloors) const PopupMenuItem(value: 'floors', child: Text('Floors and layout')),
            if (canReports) const PopupMenuItem(value: 'waiters', child: Text('Waiter performance')),
            if (canFloors) const PopupMenuItem(value: 'qr', child: Text('Table QR codes')),
          ],
        ),
      ],
      body: AsyncValueView<TableBoard?>(
        value: async,
        onRetry: _refresh,
        loading: const SkeletonList(),
        data: (board) {
          if (board == null) return const LoadingView();
          return NowBuilder(
            builder: (context, now) => _body(board, now, branch.id, me, currency, access),
          );
        },
      ),
    );
  }

  Widget _body(
    TableBoard board,
    DateTime now,
    String branchId,
    String? me,
    String currency,
    AccessProfile access,
  ) {
    if (board.tables.isEmpty) {
      return EmptyState(
        icon: Icons.table_restaurant_outlined,
        title: 'No tables yet',
        message: 'Add the tables of this branch first. Each one gets its own QR code.',
        actionLabel: access.has(Perm.operationsManage) ? 'Add tables' : null,
        onAction: () => context.go(AppRoutes.qr),
      );
    }

    final counts = countTables(board.tables);
    final mine = myTableIds(board.tables, me);
    final hasUnplaced = board.tables.any((t) => t.floorId == null);

    // The floor plan shows one floor at a time.
    final planFloor = _plan ? _planFloorOf(board.floors) : null;
    final planFloorId = planFloor?.id;
    final showPlan = planFloor != null;

    final listTables = filterTables(board.tables, _filter, myTableIds: mine);
    final rows = attentionRows(board.tables);

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
        children: [
          const Align(alignment: Alignment.centerLeft, child: BranchSwitcher()),
          const SizedBox(height: Sp.md),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _chip('All ${counts.total}', _filter.status == null, () => _setFilter(status: null)),
                for (final s in TableStatus.all)
                  if (counts.of(s) > 0 || _filter.status == s)
                    _chip('${TableStatus.label(s)} ${counts.of(s)}', _filter.status == s, () => _setFilter(status: s)),
              ],
            ),
          ),
          const SizedBox(height: Sp.sm),
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (board.floors.isNotEmpty) ...[
                if (!showPlan)
                  ChoiceChip(
                    label: const Text('All floors'),
                    selected: _filter.floorId == null,
                    onSelected: (_) => _setFilter(floorId: null),
                  ),
                for (final f in board.floors)
                  ChoiceChip(
                    label: Text(f.name),
                    selected: showPlan ? planFloorId == f.id : _filter.floorId == f.id,
                    onSelected: (_) => _setFilter(floorId: f.id),
                  ),
                if (!showPlan && hasUnplaced)
                  ChoiceChip(
                    label: const Text('No floor'),
                    selected: _filter.floorId == TableFilter.noFloor,
                    onSelected: (_) => _setFilter(floorId: TableFilter.noFloor),
                  ),
              ],
              if (mine.isNotEmpty)
                FilterChip(
                  avatar: const Icon(Icons.person_pin_circle_outlined, size: 18),
                  label: const Text('My tables'),
                  selected: _filter.mineOnly,
                  onSelected: (v) => setState(() => _filter = _filter.copyWith(mineOnly: v)),
                ),
            ],
          ),
          if (!showPlan) ...[
            const SizedBox(height: Sp.md),
            AppTextField(
              label: 'Search tables',
              controller: _search,
              prefixIcon: Icons.search_rounded,
              onChanged: (v) => setState(() => _filter = _filter.copyWith(query: v)),
              suffix: _filter.query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _search.clear();
                        setState(() => _filter = _filter.copyWith(query: ''));
                      },
                    ),
            ),
          ],
          const SizedBox(height: Sp.lg),
          AttentionPanel(
            rows: rows,
            now: now,
            canOperate: access.has(Perm.tablesOperate),
            onOpen: _openAttention,
            onRequest: _request,
            onSeeAll: () => context.push(AppRoutes.serviceRequests),
          ),
          if (planFloor != null)
            _planView(board, planFloor, now, branchId, mine, currency)
          else if (listTables.isEmpty)
            SizedBox(
              height: 240,
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: 'No tables match',
                message: 'Try another status or floor.',
                actionLabel: _filter.isActive ? 'Clear filters' : null,
                onAction: () {
                  _search.clear();
                  setState(() => _filter = const TableFilter());
                },
              ),
            )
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
              itemCount: listTables.length,
              itemBuilder: (_, i) => TableTile(
                table: listTables[i],
                now: now,
                currency: currency,
                mine: mine.contains(listTables[i].id),
                onTap: () => _tapTable(listTables[i], branchId),
              ),
            ),
        ],
      ),
    );
  }

  /// The floor chosen on the chips, or the first floor.
  FloorInfo? _planFloorOf(List<FloorInfo> floors) {
    if (floors.isEmpty) return null;
    for (final f in floors) {
      if (f.id == _filter.floorId) return f;
    }
    return floors.first;
  }

  Widget _planView(
    TableBoard board,
    FloorInfo floor,
    DateTime now,
    String branchId,
    Set<String> mine,
    String currency,
  ) {
    final onFloor = [
      for (final t in board.tables)
        if (t.floorId == floor.id && t.isPlaced) t,
    ];
    // On the plan a status or "My tables" choice dims the other tables rather
    // than hiding them, so the layout stays recognisable.
    final dimming = _filter.status != null || _filter.mineOnly;
    final lit = dimming
        ? filterTables(
            board.tables,
            TableFilter(status: _filter.status, mineOnly: _filter.mineOnly),
            myTableIds: mine,
          ).map((t) => t.id).toSet()
        : const <String>{};
    final off = board.tables.where((t) => !(t.floorId != null && t.isPlaced)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onFloor.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.xl),
            child: EmptyState(
              icon: Icons.map_outlined,
              title: 'No tables on ${floor.name} yet',
              message: 'Place tables on the floor to see them here. The list view shows every table.',
              actionLabel: ref.read(accessProfileProvider).has(Perm.operationsManage) ? 'Edit the layout' : null,
              onAction: () => context.push(AppRoutes.floors),
            ),
          )
        else
          FloorPlanView(
            floor: floor,
            tables: onFloor,
            tileBuilder: (t, compact) => AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: !dimming || lit.contains(t.id) ? 1 : 0.3,
              child: TableTile(
                table: t,
                now: now,
                currency: currency,
                compact: compact,
                mine: mine.contains(t.id),
                onTap: () => _tapTable(t, branchId),
              ),
            ),
          ),
        if (off.isNotEmpty) ...[
          const SizedBox(height: Sp.xl),
          const SectionTitle('Tables not on this floor'),
          Wrap(
            spacing: Sp.md,
            runSpacing: Sp.md,
            children: [
              for (final t in off)
                SizedBox(
                  width: 168,
                  height: 112,
                  child: TableTile(
                    table: t,
                    now: now,
                    currency: currency,
                    mine: mine.contains(t.id),
                    onTap: () => _tapTable(t, branchId),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(label: Text(label), selected: selected, onSelected: (_) => onTap()),
      );

  void _setFilter({Object? floorId = _unset, Object? status = _unset}) {
    setState(() {
      _filter = _filter.copyWith(
        floorId: identical(floorId, _unset) ? _filter.floorId : floorId as String?,
        status: identical(status, _unset) ? _filter.status : status as String?,
      );
    });
  }
}

const Object _unset = Object();
