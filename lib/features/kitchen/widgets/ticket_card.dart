import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';
import '../../ordering/order_labels.dart';
import '../../orders/widgets/order_bits.dart';
import '../kitchen_logic.dart';
import '../kitchen_models.dart';

/// One ticket of the kitchen display: what to cook, for whom, and how long it
/// has been waiting.
class KitchenTicketCard extends StatelessWidget {
  const KitchenTicketCard({
    super.key,
    required this.ticket,
    required this.now,
    required this.itemMode,
    required this.canOperate,
    required this.stations,
    this.busy = false,
    this.onAction,
    this.onItemTap,
    this.onItemUndo,
    this.onPriority,
    this.onPrint,
    this.onOpen,
  });

  final KitchenTicket ticket;

  /// The server time (device time plus clock skew).
  final DateTime now;

  /// Dishes are moved one by one.
  final bool itemMode;
  final bool canOperate;
  final List<KitchenStation> stations;

  /// A change is being saved; the buttons wait.
  final bool busy;
  final VoidCallback? onAction;
  final ValueChanged<KitchenItem>? onItemTap;
  final ValueChanged<KitchenItem>? onItemUndo;
  final VoidCallback? onPriority;
  final VoidCallback? onPrint;
  final VoidCallback? onOpen;

  KitchenStation? _station(String? id) {
    if (id == null) return null;
    for (final s in stations) {
      if (s.id == id) return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final column = columnOf(ticket, itemMode: itemMode);
    final urgency = ticketUrgency(ticket, now, ready: column == KitchenColumn.ready);
    final action = canOperate ? ticketAction(ticket, itemMode: itemMode) : null;

    Color edge;
    Color headBackground;
    switch (urgency) {
      case Urgency.late:
        edge = palette.danger;
        headBackground = palette.dangerSoft;
      case Urgency.dueSoon:
        edge = palette.warning;
        headBackground = palette.warningSoft;
      case Urgency.ready:
        edge = palette.success;
        headBackground = palette.successSoft;
      case Urgency.onTime:
        edge = palette.line;
        headBackground = scheme.surfaceContainerHigh;
    }

    final waited = minutesSince(ticket.receivedAt, now);
    final due = dueText(ticket, now);

    return Semantics(
      container: true,
      label: 'Ticket ${ticket.orderNo}',
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(Rad.panel),
          border: Border.all(color: edge, width: urgency == Urgency.onTime ? 1 : 2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: onOpen,
              child: Container(
                color: headBackground,
                padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.sm, Sp.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (ticket.priority) ...[
                                Icon(Icons.flag_rounded, size: 18, color: palette.danger),
                                const SizedBox(width: 4),
                              ],
                              Flexible(
                                child: Text(
                                  ticket.tableName != null && ticket.orderType == 'dine_in'
                                      ? 'Table ${ticket.tableName}'
                                      : orderTypeLabel(ticket.orderType, bangla: false),
                                  style: context.textStyles.titleMedium,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '#${ticket.orderNo}',
                            style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          elapsedText(waited),
                          style: withTabularFigures(
                            context.textStyles.titleMedium!.copyWith(
                              color: urgency == Urgency.late ? palette.danger : null,
                            ),
                          ),
                        ),
                        if (due.isNotEmpty)
                          Text(
                            due,
                            style: context.textStyles.labelSmall?.copyWith(
                              color: urgency == Urgency.late
                                  ? palette.danger
                                  : urgency == Urgency.dueSoon
                                      ? palette.warning
                                      : palette.muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                    if (canOperate && (onPriority != null || onPrint != null || onOpen != null))
                      PopupMenuButton<String>(
                        tooltip: 'More',
                        icon: const Icon(Icons.more_vert_rounded, size: 20),
                        onSelected: (v) {
                          switch (v) {
                            case 'priority':
                              onPriority?.call();
                            case 'print':
                              onPrint?.call();
                            case 'open':
                              onOpen?.call();
                          }
                        },
                        itemBuilder: (_) => [
                          if (onPriority != null)
                            PopupMenuItem(
                              value: 'priority',
                              child: Text(ticket.priority ? 'Remove priority' : 'Mark as priority'),
                            ),
                          if (onPrint != null)
                            const PopupMenuItem(value: 'print', child: Text('Print ticket')),
                          if (onOpen != null)
                            const PopupMenuItem(value: 'open', child: Text('Open order')),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, 0),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OrderTypePill(ticket.orderType),
                  if (ticket.isScheduled)
                    StatusPill(
                      'For ${scheduledText(ticket.scheduledFor!)}',
                      tone: PillTone.info,
                      icon: Icons.event_rounded,
                    ),
                  if (itemMode && ticket.items.isNotEmpty && column != KitchenColumn.fresh)
                    StatusPill(progressText(ticket), tone: PillTone.neutral),
                ],
              ),
            ),
            if (ticket.note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, 0),
                child: _NoteBox(text: ticket.note!, label: 'Order note'),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, Sp.sm),
              child: Column(
                children: [
                  for (var i = 0; i < ticket.items.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: palette.line),
                    _ItemRow(
                      item: ticket.items[i],
                      station: _station(ticket.items[i].stationId),
                      itemMode: itemMode,
                      canOperate: canOperate && !busy,
                      onTap: onItemTap == null ? null : () => onItemTap!(ticket.items[i]),
                      onUndo: onItemUndo == null ? null : () => onItemUndo!(ticket.items[i]),
                    ),
                  ],
                ],
              ),
            ),
            if (action != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.md),
                child: AppButton(
                  label: action.label,
                  icon: column == KitchenColumn.fresh
                      ? Icons.play_arrow_rounded
                      : Icons.check_rounded,
                  expand: true,
                  loading: busy,
                  onPressed: onAction,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NoteBox extends StatelessWidget {
  const _NoteBox({required this.text, required this.label});

  final String text;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 6),
      decoration: BoxDecoration(
        color: palette.warningSoft,
        borderRadius: BorderRadius.circular(Rad.control - 4),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.sticky_note_2_outlined, size: 16, color: palette.warning),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: TextStyle(fontWeight: FontWeight.w700, color: palette.warning),
                  ),
                  TextSpan(text: text),
                ],
              ),
              style: context.textStyles.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.item,
    required this.station,
    required this.itemMode,
    required this.canOperate,
    this.onTap,
    this.onUndo,
  });

  final KitchenItem item;
  final KitchenStation? station;
  final bool itemMode;
  final bool canOperate;
  final VoidCallback? onTap;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final done = itemMode && item.isDone;
    final next = nextItemStatus(item.itemStatus);
    final text = context.textStyles;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (station != null)
            Container(
              width: 4,
              height: 36,
              margin: const EdgeInsets.only(right: Sp.sm),
              decoration: BoxDecoration(
                color: Color(parseHexColor(station!.color)),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          SizedBox(
            width: 34,
            child: Text(
              '${item.quantity}x',
              style: withTabularFigures(text.titleMedium!),
            ),
          ),
          Expanded(
            child: Opacity(
              opacity: done ? 0.55 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        item.name,
                        style: text.titleSmall?.copyWith(
                          decoration: done ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      if (item.isAddition) const StatusPill('Added', tone: PillTone.info),
                      if (station != null)
                        Text(
                          station!.name,
                          style: text.labelSmall?.copyWith(color: palette.muted),
                        ),
                    ],
                  ),
                  if (item.nameBn != null && item.nameEn != null && item.nameBn != item.nameEn)
                    Text(item.nameBn!, style: text.bodySmall?.copyWith(color: palette.muted)),
                  for (final option in item.options)
                    Text(option.text, style: text.bodySmall?.copyWith(color: palette.muted)),
                  if (item.note != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: _NoteBox(text: item.note!, label: 'Note'),
                    ),
                ],
              ),
            ),
          ),
          if (itemMode) ...[
            const SizedBox(width: Sp.sm),
            if (next != null && canOperate)
              AppButton(
                label: itemActionLabel(item.itemStatus),
                kind: item.itemStatus == ItemStatus.pending
                    ? AppButtonKind.secondary
                    : AppButtonKind.tonal,
                onPressed: onTap,
              )
            else if (done)
              Tooltip(
                message: 'Undo',
                child: InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: canOperate && previousItemStatus(item.itemStatus) != null ? onUndo : null,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.check_circle_rounded, color: palette.success),
                  ),
                ),
              )
            else
              StatusPill(itemStatusText(item.itemStatus)),
          ],
        ],
      ),
    );
  }
}
