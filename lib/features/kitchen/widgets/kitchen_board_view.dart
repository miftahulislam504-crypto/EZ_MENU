import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';
import '../kitchen_logic.dart';
import '../kitchen_models.dart';
import 'ticket_card.dart';

String columnLabel(KitchenColumn column) {
  switch (column) {
    case KitchenColumn.fresh:
      return 'New';
    case KitchenColumn.preparing:
      return 'Preparing';
    case KitchenColumn.ready:
      return 'Ready';
  }
}

/// The three columns of the kitchen display: side by side on a wide screen,
/// one at a time (chosen with chips) on a phone.
class KitchenBoardView extends StatefulWidget {
  const KitchenBoardView({
    super.key,
    required this.columns,
    required this.now,
    required this.itemMode,
    required this.canOperate,
    required this.stations,
    required this.busyTickets,
    required this.onRefresh,
    required this.cardBuilder,
  });

  final KitchenColumns columns;
  final DateTime now;
  final bool itemMode;
  final bool canOperate;
  final List<KitchenStation> stations;
  final Set<String> busyTickets;
  final Future<void> Function() onRefresh;

  /// Builds the card of a ticket, so the screen decides what each button does.
  final Widget Function(KitchenTicket ticket) cardBuilder;

  @override
  State<KitchenBoardView> createState() => _KitchenBoardViewState();
}

class _KitchenBoardViewState extends State<KitchenBoardView> {
  KitchenColumn? _picked;

  static const double _wideFrom = 900;

  KitchenColumn _auto() {
    final c = widget.columns;
    if (c.fresh.isNotEmpty) return KitchenColumn.fresh;
    if (c.preparing.isNotEmpty) return KitchenColumn.preparing;
    if (c.ready.isNotEmpty) return KitchenColumn.ready;
    return KitchenColumn.fresh;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.columns.total == 0) {
      return RefreshIndicator(
        onRefresh: widget.onRefresh,
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: SizedBox(
              height: box.maxHeight.isFinite ? box.maxHeight : 360,
              child: const EmptyState(
                icon: Icons.soup_kitchen_outlined,
                title: 'No tickets right now',
                message: 'Accepted orders show up here by themselves and a sound plays when one arrives.',
              ),
            ),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= _wideFrom ? _wide() : _narrow(),
    );
  }

  Widget _wide() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final column in KitchenColumn.values)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: column == KitchenColumn.ready ? 0 : Sp.md),
                child: _Lane(
                  column: column,
                  tickets: widget.columns.of(column),
                  onRefresh: widget.onRefresh,
                  cardBuilder: widget.cardBuilder,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _narrow() {
    final column = _picked ?? _auto();
    return Column(
      children: [
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
            itemCount: KitchenColumn.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final c = KitchenColumn.values[i];
              final count = widget.columns.of(c).length;
              return ChoiceChip(
                label: Text('${columnLabel(c)}  $count'),
                selected: c == column,
                onSelected: (_) => setState(() => _picked = c),
              );
            },
          ),
        ),
        Expanded(
          child: _Lane(
            column: column,
            tickets: widget.columns.of(column),
            onRefresh: widget.onRefresh,
            cardBuilder: widget.cardBuilder,
            showHeader: false,
            padded: true,
          ),
        ),
      ],
    );
  }
}

class _Lane extends StatelessWidget {
  const _Lane({
    required this.column,
    required this.tickets,
    required this.onRefresh,
    required this.cardBuilder,
    this.showHeader = true,
    this.padded = false,
  });

  final KitchenColumn column;
  final List<KitchenTicket> tickets;
  final Future<void> Function() onRefresh;
  final Widget Function(KitchenTicket ticket) cardBuilder;
  final bool showHeader;
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader)
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.sm),
            child: Row(
              children: [
                Text(columnLabel(column), style: context.textStyles.titleMedium),
                const SizedBox(width: Sp.sm),
                StatusPill(
                  '${tickets.length}',
                  tone: column == KitchenColumn.fresh && tickets.isNotEmpty
                      ? PillTone.warning
                      : PillTone.neutral,
                ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: onRefresh,
            child: tickets.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: padded ? const EdgeInsets.all(Sp.lg) : EdgeInsets.zero,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(Sp.xl),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(Rad.panel),
                          border: Border.all(color: palette.line),
                        ),
                        child: Text(
                          'Nothing here',
                          textAlign: TextAlign.center,
                          style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(padded ? Sp.lg : 0, padded ? Sp.sm : 0,
                        padded ? Sp.lg : 0, Sp.xxl),
                    itemCount: tickets.length,
                    separatorBuilder: (_, _) => const SizedBox(height: Sp.md),
                    itemBuilder: (_, i) => KeyedSubtree(
                      key: ValueKey(tickets[i].id),
                      child: cardBuilder(tickets[i]),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
