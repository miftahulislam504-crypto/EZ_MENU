import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';
import '../../kitchen/kitchen_logic.dart';
import '../table_logic.dart';

IconData _iconFor(AttentionKind kind) {
  switch (kind) {
    case AttentionKind.call:
      return Icons.notifications_active_rounded;
    case AttentionKind.bill:
      return Icons.receipt_long_rounded;
    case AttentionKind.ready:
      return Icons.room_service_outlined;
  }
}

class AttentionPanel extends StatelessWidget {
  const AttentionPanel({
    super.key,
    required this.rows,
    required this.now,
    required this.canOperate,
    required this.onOpen,
    required this.onRequest,
    this.limit = 5,
    this.onSeeAll,
  });

  final List<AttentionRow> rows;
  final DateTime now;
  final bool canOperate;
  final ValueChanged<AttentionRow> onOpen;

  /// Moves a request on: `acknowledged` or `done`.
  final void Function(AttentionRow row, String status) onRequest;
  final int limit;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final palette = context.palette;
    final shown = rows.take(limit).toList();
    return ListGroup(
      title: 'Needs attention',
      trailing: rows.length > limit && onSeeAll != null
          ? TextButton(onPressed: onSeeAll, child: Text('See all ${rows.length}'))
          : null,
      children: [
        for (final row in shown)
          ListRow(
            leading: IconBadge(_iconFor(row.kind), color: palette.danger, background: palette.dangerSoft),
            title: '${row.tableName} - ${row.label}',
            subtitle: row.since == null
                ? null
                : 'Waiting ${elapsedText(minutesSince(row.since, now))}${row.acknowledged ? ' - on the way' : ''}',
            onTap: row.sessionId == null && !row.isRequest ? null : () => onOpen(row),
            trailing: row.isRequest && canOperate
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!row.acknowledged)
                        AppButton(
                          label: 'On my way',
                          kind: AppButtonKind.tonal,
                          onPressed: () => onRequest(row, 'acknowledged'),
                        ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Mark done',
                        icon: const Icon(Icons.check_circle_outline_rounded),
                        onPressed: () => onRequest(row, 'done'),
                      ),
                    ],
                  )
                : null,
          ),
      ],
    );
  }
}
