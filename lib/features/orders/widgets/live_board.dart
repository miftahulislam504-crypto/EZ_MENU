import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';
import '../order_summary.dart';
import 'order_card.dart';

enum BoardMode { board, list }

/// The live orders, as lanes (columns on a wide screen, lane chips on a
/// phone) or as one list.
class LiveBoard extends StatefulWidget {
  const LiveBoard({
    super.key,
    required this.orders,
    required this.mode,
    required this.now,
    required this.alertMinutes,
    required this.filtered,
    required this.onRefresh,
  });

  /// Already filtered.
  final List<OrderSummary> orders;
  final BoardMode mode;
  final DateTime now;
  final int alertMinutes;

  /// A filter is on, so an empty board says nothing matches.
  final bool filtered;
  final Future<void> Function() onRefresh;

  @override
  State<LiveBoard> createState() => _LiveBoardState();
}

class _LiveBoardState extends State<LiveBoard> {
  /// The lane the person picked on a phone. Null follows the busiest one.
  OrderLane? _picked;

  static const double _columnWidth = 320;
  static const double _wideFrom = 900;

  static const List<OrderLane> _always = [
    OrderLane.fresh,
    OrderLane.accepted,
    OrderLane.preparing,
    OrderLane.ready,
    OrderLane.served,
  ];

  /// On and off lanes: these show only while something is in them.
  List<OrderLane> _visibleLanes(Map<OrderLane, List<OrderSummary>> grouped) => [
        for (final lane in OrderLane.values)
          if (_always.contains(lane) || grouped[lane]!.isNotEmpty) lane,
      ];

  OrderLane _autoLane(Map<OrderLane, List<OrderSummary>> grouped, List<OrderLane> lanes) {
    for (final lane in lanes) {
      if (grouped[lane]!.isNotEmpty) return lane;
    }
    return OrderLane.fresh;
  }

  Widget _card(OrderSummary order, {bool showStatus = false}) => OrderCard(
        key: ValueKey(order.id),
        order: order,
        now: widget.now,
        alertMinutes: widget.alertMinutes,
        showStatus: showStatus,
      );

  @override
  Widget build(BuildContext context) {
    final orders = widget.orders;
    if (orders.isEmpty && widget.mode == BoardMode.list) {
      return _empty();
    }
    final grouped = groupByLane(orders);
    return LayoutBuilder(
      builder: (context, box) {
        if (widget.mode == BoardMode.list) return _list(orders, box.maxWidth);
        if (box.maxWidth >= _wideFrom) return _columns(grouped);
        return _chips(grouped);
      },
    );
  }

  Widget _empty() {
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: box.maxHeight.isFinite ? box.maxHeight : 360,
            child: EmptyState(
              icon: widget.filtered ? Icons.search_off_rounded : Icons.receipt_long_outlined,
              title: widget.filtered ? 'No orders match' : 'No open orders',
              message: widget.filtered
                  ? 'Clear the search or the filters to see every open order.'
                  : 'New orders show up here by themselves and a sound plays when one arrives.',
            ),
          ),
        ),
      ),
    );
  }

  // ---- list ------------------------------------------------------------------------------

  Widget _list(List<OrderSummary> orders, double width) {
    final sorted = sortOldestFirst(orders);
    final columns = width >= 1300 ? 3 : (width >= 860 ? 2 : 1);
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: columns == 1
          ? ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
              itemCount: sorted.length,
              separatorBuilder: (_, _) => const SizedBox(height: Sp.md),
              itemBuilder: (_, i) => _card(sorted[i], showStatus: true),
            )
          : SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
              child: _Masonry(
                columns: columns,
                gap: Sp.md,
                children: [for (final o in sorted) _card(o, showStatus: true)],
              ),
            ),
    );
  }

  // ---- lanes as columns (wide screens) --------------------------------------------------

  Widget _columns(Map<OrderLane, List<OrderSummary>> grouped) {
    final lanes = _visibleLanes(grouped);
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final lane in lanes)
                Padding(
                  padding: const EdgeInsets.only(right: Sp.md),
                  child: SizedBox(
                    width: _columnWidth,
                    child: _LaneColumn(
                      lane: lane,
                      orders: grouped[lane]!,
                      overdue: grouped[lane]!
                          .where((o) => isOverdue(o, widget.now, widget.alertMinutes))
                          .length,
                      cardBuilder: _card,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- lanes as chips (phones) ------------------------------------------------------------

  Widget _chips(Map<OrderLane, List<OrderSummary>> grouped) {
    final lanes = _visibleLanes(grouped);
    final lane = _picked != null && lanes.contains(_picked) ? _picked! : _autoLane(grouped, lanes);
    final orders = grouped[lane]!;
    final palette = context.palette;
    return Column(
      children: [
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
            itemCount: lanes.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final l = lanes[i];
              final count = grouped[l]!.length;
              final hot = l == OrderLane.fresh && count > 0;
              return ChoiceChip(
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(laneLabel(l)),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                      decoration: BoxDecoration(
                        color: hot ? palette.danger : context.colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '$count',
                        style: context.textStyles.labelSmall?.copyWith(
                          color: hot ? Colors.white : palette.muted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                selected: l == lane,
                onSelected: (_) => setState(() => _picked = l),
              );
            },
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: widget.onRefresh,
            child: orders.isEmpty
                ? LayoutBuilder(
                    builder: (context, box) => SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      child: SizedBox(
                        height: box.maxHeight,
                        child: EmptyState(
                          icon: widget.filtered ? Icons.search_off_rounded : Icons.inbox_outlined,
                          title: widget.filtered ? 'No orders match' : laneEmptyText(lane),
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.xxl),
                    itemCount: orders.length,
                    separatorBuilder: (_, _) => const SizedBox(height: Sp.md),
                    itemBuilder: (_, i) => _card(orders[i]),
                  ),
          ),
        ),
      ],
    );
  }
}

class _LaneColumn extends StatelessWidget {
  const _LaneColumn({
    required this.lane,
    required this.orders,
    required this.overdue,
    required this.cardBuilder,
  });

  final OrderLane lane;
  final List<OrderSummary> orders;
  final int overdue;
  final Widget Function(OrderSummary order, {bool showStatus}) cardBuilder;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hot = lane == OrderLane.fresh && orders.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, Sp.sm),
          child: Row(
            children: [
              Text(laneLabel(lane), style: context.textStyles.titleSmall),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: hot ? palette.danger : context.colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '${orders.length}',
                  style: context.textStyles.labelSmall?.copyWith(
                    color: hot ? Colors.white : palette.muted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (overdue > 0) ...[
                const Spacer(),
                StatusPill('$overdue waiting too long', tone: PillTone.danger),
              ],
            ],
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(Sp.sm),
          decoration: BoxDecoration(
            color: context.colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(Rad.panel),
            border: Border.all(color: palette.line),
          ),
          child: orders.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: Sp.xl),
                  child: Center(
                    child: Text(
                      laneEmptyText(lane),
                      style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < orders.length; i++) ...[
                      if (i > 0) const SizedBox(height: Sp.sm),
                      cardBuilder(orders[i], showStatus: false),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: Sp.xxl),
      ],
    );
  }
}

/// Lays children out in [columns] columns, each child going into the shortest
/// column so far (estimated by index; cards are close enough in height that a
/// round-robin looks even).
class _Masonry extends StatelessWidget {
  const _Masonry({required this.columns, required this.gap, required this.children});

  final int columns;
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final buckets = List.generate(columns, (_) => <Widget>[]);
    for (var i = 0; i < children.length; i++) {
      buckets[i % columns].add(children[i]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var c = 0; c < columns; c++) ...[
          if (c > 0) SizedBox(width: gap),
          Expanded(
            child: Column(
              children: [
                for (var i = 0; i < buckets[c].length; i++) ...[
                  if (i > 0) SizedBox(height: gap),
                  buckets[c][i],
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}
