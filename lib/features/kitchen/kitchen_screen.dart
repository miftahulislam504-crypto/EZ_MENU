import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../orders/alert_player.dart';
import '../orders/order_board_controller.dart';
import '../orders/orders_repository.dart';
import '../orders/widgets/order_bits.dart';
import '../shell/branch_switcher.dart';
import 'kitchen_logic.dart';
import 'kitchen_models.dart';
import 'kitchen_print.dart';
import 'kitchen_providers.dart';
import 'kitchen_repository.dart';
import 'widgets/kitchen_board_view.dart';
import 'widgets/ticket_card.dart';

/// The kitchen display: every accepted order as a ticket, in three columns
/// (new, preparing, ready), with the time each one has been waiting.
class KitchenScreen extends ConsumerStatefulWidget {
  const KitchenScreen({super.key});

  @override
  ConsumerState<KitchenScreen> createState() => _KitchenScreenState();
}

class _KitchenScreenState extends ConsumerState<KitchenScreen> {
  String? _stationId;
  bool _kitchenMode = false;
  final Set<String> _busy = <String>{};

  /// Dish and order changes made here, shown before the server confirms them.
  final Map<String, String> _itemOverride = <String, String>{};
  final Map<String, String> _orderOverride = <String, String>{};

  /// Tickets already seen, so only a new one rings.
  Set<String>? _seen;

  AutoDisposeFutureProvider<KitchenBoard?> get _provider => kitchenBoardProvider(_stationId);

  Future<void> _refresh() async {
    try {
      await ref.refresh(_provider.future);
    } catch (_) {
      // The error is shown by the view.
    }
  }

  void _onBoard(KitchenBoard? board) {
    if (board == null) return;
    final ids = {for (final t in board.orders) t.id};
    final seen = _seen;
    _seen = ids;
    if (seen == null) return;
    final arrived = board.orders.any(
      (t) => !seen.contains(t.id) && t.status == 'confirmed',
    );
    if (arrived) _ring();
  }

  Future<void> _ring() async {
    final prefs = ref.read(alertPrefsProvider);
    if (!prefs.soundOn) return;
    await ref.read(alertPlayerProvider).play(prefs.tone, prefs.volume);
  }

  List<KitchenTicket> _withOverrides(List<KitchenTicket> tickets) {
    var list = tickets;
    final byStatus = <String, Set<String>>{};
    _itemOverride.forEach((id, status) => (byStatus[status] ??= <String>{}).add(id));
    byStatus.forEach((status, ids) => list = applyItemStatus(list, ids, status));
    _orderOverride.forEach((id, status) => list = applyOrderStatus(list, id, status));
    return list;
  }

  Future<void> _run(KitchenTicket ticket, Future<void> Function() action,
      {Map<String, String> items = const {}, String? orderStatus}) async {
    if (_busy.contains(ticket.id)) return;
    setState(() {
      _busy.add(ticket.id);
      _itemOverride.addAll(items);
      if (orderStatus != null) _orderOverride[ticket.id] = orderStatus;
    });
    try {
      await action();
      // The order board (and the number on the tab) follows the change too.
      unawaited(ref.read(orderBoardProvider.notifier).refresh());
      await _refresh();
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _busy.remove(ticket.id);
          for (final id in items.keys) {
            _itemOverride.remove(id);
          }
          _orderOverride.remove(ticket.id);
        });
      }
    }
  }

  Future<void> _ticketAction(KitchenTicket ticket, TicketAction action) {
    final repo = ref.read(kitchenRepositoryProvider);
    if (action.movesItems) {
      return _run(
        ticket,
        () => repo.setItemStatus(action.itemIds, action.itemStatus!),
        items: {for (final id in action.itemIds) id: action.itemStatus!},
      );
    }
    return _run(
      ticket,
      () => ref.read(ordersRepositoryProvider).setStatus(ticket.id, action.orderStatus!),
      orderStatus: action.orderStatus,
    );
  }

  Future<void> _item(KitchenTicket ticket, KitchenItem item, String? status) async {
    if (status == null) return;
    final repo = ref.read(kitchenRepositoryProvider);
    await _run(
      ticket,
      () => repo.setItemStatus([item.id], status),
      items: {item.id: status},
    );
  }

  Future<void> _priority(KitchenTicket ticket) {
    final repo = ref.read(kitchenRepositoryProvider);
    return _run(ticket, () => repo.setPriority(ticket.id, !ticket.priority));
  }

  Future<void> _print(KitchenTicket ticket) async {
    final branch = ref.read(selectedBranchProvider);
    final stations = ref.read(kitchenBoardProvider(_stationId)).valueOrNull?.stations ?? const <KitchenStation>[];
    String? stationName;
    for (final s in stations) {
      if (s.id == _stationId) stationName = s.name;
    }
    try {
      await printKitchenTicket(ticket, branchName: branch?.nameEn ?? branch?.nameBn, stationName: stationName);
    } catch (error) {
      if (mounted) showToast(context, 'Could not print this ticket. ${friendlyError(error)}', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(selectedBranchProvider);
    final access = ref.watch(accessProfileProvider);
    if (branch == null) {
      final loading = ref.watch(branchesProvider).isLoading;
      return AppPage(
        title: 'Kitchen',
        scroll: false,
        body: loading
            ? const LoadingView()
            : const EmptyState(
                icon: Icons.storefront_outlined,
                title: 'No branch to show',
                message: 'The kitchen display belongs to a branch.',
              ),
      );
    }

    ref.listen<AsyncValue<KitchenBoard?>>(_provider, (previous, next) {
      final board = next.valueOrNull;
      if (board != null) _onBoard(board);
    });

    final async = ref.watch(_provider);
    final prefs = ref.watch(alertPrefsProvider);
    final canStations = access.has(Perm.operationsManage);
    final canReports = access.hasAny([Perm.reportsView, Perm.kitchenOperate]);

    final body = AsyncValueView<KitchenBoard?>(
      value: async,
      onRetry: _refresh,
      data: (board) {
        if (board == null) return const LoadingView();
        return _content(board, canStations: canStations);
      },
    );

    final page = AppPage(
      title: 'Kitchen',
      scroll: false,
      maxWidth: 1800,
      actions: [
        IconButton(
          tooltip: prefs.soundOn ? 'Turn the new-ticket sound off' : 'Turn the new-ticket sound on',
          icon: Icon(prefs.soundOn ? Icons.volume_up_rounded : Icons.volume_off_rounded),
          onPressed: () => ref.read(alertPrefsProvider.notifier).update(prefs.copyWith(soundOn: !prefs.soundOn)),
        ),
        IconButton(
          tooltip: _kitchenMode ? 'Leave kitchen mode' : 'Kitchen mode',
          icon: Icon(_kitchenMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          onPressed: () => setState(() => _kitchenMode = !_kitchenMode),
        ),
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: (v) {
            switch (v) {
              case 'sold':
                context.push(AppRoutes.soldOut);
              case 'stations':
                context.push(AppRoutes.kitchenStations);
              case 'performance':
                context.push(AppRoutes.kitchenPerformance);
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'sold', child: Text('Sold out dishes')),
            if (canStations) const PopupMenuItem(value: 'stations', child: Text('Stations')),
            if (canReports) const PopupMenuItem(value: 'performance', child: Text('Kitchen performance')),
          ],
        ),
      ],
      body: body,
    );

    if (!_kitchenMode) return page;
    // Kitchen mode: a dark display with larger type, easy to read from a distance.
    return Theme(
      data: AppTheme.dark(),
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.15)),
        child: page,
      ),
    );
  }

  Widget _content(KitchenBoard board, {required bool canStations}) {
    final itemMode = board.settings.itemTracking || _stationId != null;
    final skew = clockSkew(serverTime: board.serverTime, fetchedAt: board.fetchedAt);
    final tickets = sortTickets(_withOverrides(board.orders));
    final columns = splitColumns(tickets, itemMode: itemMode);

    return NowBuilder(
      builder: (context, deviceNow) {
        final now = deviceNow.add(skew);
        final late = lateCount([...columns.fresh, ...columns.preparing], now);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.sm),
              child: Wrap(
                spacing: Sp.md,
                runSpacing: Sp.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const BranchSwitcher(),
                  if (board.stations.isNotEmpty)
                    SizedBox(
                      height: 40,
                      child: ListView(
                        shrinkWrap: true,
                        scrollDirection: Axis.horizontal,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: const Text('All stations'),
                              selected: _stationId == null,
                              onSelected: (_) => _selectStation(null),
                            ),
                          ),
                          for (final s in board.stations)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                avatar: CircleAvatar(
                                  radius: 6,
                                  backgroundColor: Color(parseHexColor(s.color)),
                                ),
                                label: Text(s.name),
                                selected: _stationId == s.id,
                                onSelected: (_) => _selectStation(s.id),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (late > 0)
                    StatusPill(
                      late == 1 ? '1 ticket is late' : '$late tickets are late',
                      tone: PillTone.danger,
                      icon: Icons.schedule_rounded,
                    ),
                  if (board.upcomingScheduled > 0)
                    ActionChip(
                      avatar: const Icon(Icons.event_rounded, size: 18),
                      label: Text(
                        board.upcomingScheduled == 1
                            ? '1 scheduled order later'
                            : '${board.upcomingScheduled} scheduled orders later',
                      ),
                      onPressed: () => context.push(AppRoutes.scheduled),
                    ),
                  if (!board.canOperate)
                    const StatusPill('View only', tone: PillTone.neutral, icon: Icons.visibility_outlined),
                ],
              ),
            ),
            Expanded(
              child: KitchenBoardView(
                columns: columns,
                now: now,
                itemMode: itemMode,
                canOperate: board.canOperate,
                stations: board.stations,
                busyTickets: _busy,
                onRefresh: _refresh,
                cardBuilder: (ticket) {
                  final action = ticketAction(ticket, itemMode: itemMode);
                  return KitchenTicketCard(
                    ticket: ticket,
                    now: now,
                    itemMode: itemMode,
                    canOperate: board.canOperate,
                    stations: board.stations,
                    busy: _busy.contains(ticket.id),
                    onAction: action == null ? null : () => _ticketAction(ticket, action),
                    onItemTap: (item) => _item(ticket, item, nextItemStatus(item.itemStatus)),
                    onItemUndo: (item) => _item(ticket, item, previousItemStatus(item.itemStatus)),
                    onPriority: () => _priority(ticket),
                    onPrint: () => _print(ticket),
                    onOpen: () => context.push(AppRoutes.orderDetail(ticket.id)),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  void _selectStation(String? id) {
    if (id == _stationId) return;
    setState(() {
      _stationId = id;
      _seen = null;
    });
  }
}
