import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../table_logic.dart';
import '../table_models.dart';

/// Fill, edge and ink colours of a table by its status.
class TableColors {
  const TableColors({required this.fill, required this.edge, required this.ink});

  final Color fill;
  final Color edge;
  final Color ink;
}

TableColors tableColors(BuildContext context, String status) {
  final palette = context.palette;
  final scheme = context.colors;
  switch (status) {
    case TableStatus.occupied:
      return TableColors(fill: scheme.primaryContainer, edge: scheme.primary, ink: scheme.onPrimaryContainer);
    case TableStatus.billRequested:
      return TableColors(fill: palette.warningSoft, edge: palette.warning, ink: palette.warning);
    case TableStatus.cleaning:
      return TableColors(fill: scheme.surfaceContainerHigh, edge: palette.muted, ink: palette.muted);
    case TableStatus.reserved:
      return TableColors(fill: scheme.tertiaryContainer, edge: scheme.tertiary, ink: scheme.onTertiaryContainer);
  }
  return TableColors(fill: scheme.surface, edge: palette.success, ink: scheme.onSurface);
}

PillTone tableTone(String status) {
  switch (status) {
    case TableStatus.occupied:
      return PillTone.info;
    case TableStatus.billRequested:
      return PillTone.warning;
    case TableStatus.available:
      return PillTone.success;
  }
  return PillTone.neutral;
}

/// One table on the board or on the floor plan: its name, who is seated, how
/// long, what is owed, and a bell when someone needs help.
class TableTile extends StatelessWidget {
  const TableTile({
    super.key,
    required this.table,
    required this.now,
    this.currency = 'BDT',
    this.onTap,
    this.selected = false,
    this.mine = false,
    this.compact = false,
  });

  final TableInfo table;
  final DateTime now;
  final String currency;
  final VoidCallback? onTap;
  final bool selected;

  /// The signed-in waiter looks after this table.
  final bool mine;

  /// Used on the floor plan, where a tile is one grid cell: only the name and
  /// the signals fit.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colors = tableColors(context, table.status);
    final text = context.textStyles;
    final session = table.session;
    final ready = (session?.readyCount ?? 0) > 0;
    final due = session?.due ?? 0;
    final radius = table.shape == 'round' ? BorderRadius.circular(999) : BorderRadius.circular(Rad.panel);

    final signals = <Widget>[
      if (table.hasRequest)
        Icon(Icons.notifications_active_rounded, size: compact ? 14 : 18, color: palette.danger),
      if (ready) Icon(Icons.room_service_outlined, size: compact ? 14 : 18, color: palette.success),
      if (mine) Icon(Icons.person_pin_circle_outlined, size: compact ? 14 : 18, color: colors.ink),
    ];

    final label = StringBuffer('${table.name}, ${TableStatus.label(table.status)}');
    final subtitle = tableSubtitle(table, now, currency: currency);
    if (subtitle.isNotEmpty) label.write(', $subtitle');
    if (table.hasRequest) label.write(', needs help');

    return Semantics(
      button: onTap != null,
      selected: selected,
      label: label.toString(),
      child: Material(
        color: colors.fill,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: selected ? context.colors.onSurface : colors.edge, width: selected ? 3 : 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(compact ? 4 : Sp.md),
            child: compact
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          table.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall?.copyWith(color: colors.ink, fontWeight: FontWeight.w800),
                        ),
                        if (signals.isNotEmpty) Wrap(spacing: 2, children: signals),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              table.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleMedium?.copyWith(color: colors.ink, fontWeight: FontWeight.w800),
                            ),
                          ),
                          ...signals,
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle.isEmpty ? TableStatus.label(table.status) : subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: colors.ink),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          StatusPill(TableStatus.label(table.status), tone: tableTone(table.status)),
                          const Spacer(),
                          if (table.isOccupied && due > 0.004)
                            Text(
                              formatMoney(due, currency: currency),
                              style: withTabularFigures(text.titleSmall!.copyWith(color: colors.ink)),
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
