import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_labels.dart';
import '../../ordering/order_models.dart';
import '../order_actions.dart';
import '../order_board_controller.dart';
import '../order_summary.dart';
import 'order_bits.dart';
import 'order_flow.dart';

/// One order on the live board: who and where, what is in it, how long it has
/// waited, and the one button that moves it along.
class OrderCard extends ConsumerStatefulWidget {
  const OrderCard({
    super.key,
    required this.order,
    required this.now,
    required this.alertMinutes,
    this.showStatus = false,
  });

  final OrderSummary order;
  final DateTime now;
  final int alertMinutes;

  /// Shows the status as a pill (the list view, where lanes do not tell it).
  final bool showStatus;

  @override
  ConsumerState<OrderCard> createState() => _OrderCardState();
}

class _OrderCardState extends ConsumerState<OrderCard> {
  bool _busy = false;

  OrderSummary get order => widget.order;

  void _open() => context.push(AppRoutes.orderDetail(order.id));

  Future<void> _runPrimary(PrimaryAction action) async {
    setState(() => _busy = true);
    try {
      if (action.kind == PrimaryKind.collectPayment) {
        await OrderFlow.collect(
          context,
          ref,
          orderId: order.id,
          orderNo: order.orderNo,
          due: order.amountDue,
          currency: order.currency,
        );
      } else {
        await OrderFlow.advance(context, ref, orderId: order.id, step: action.step!);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decline() async {
    setState(() => _busy = true);
    try {
      await OrderFlow.cancel(
        context,
        ref,
        orderId: order.id,
        orderNo: order.orderNo,
        status: order.status,
        orderType: order.orderType,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _whoLine() {
    final name = (order.customerName ?? '').trim();
    switch (order.orderType) {
      case 'dine_in':
        final table = (order.tableName ?? '').trim();
        if (table.isNotEmpty && name.isNotEmpty) return '$table, $name';
        return table.isNotEmpty ? table : (name.isNotEmpty ? name : 'Dine-in');
      case 'delivery':
        final area = (order.deliveryArea ?? '').trim();
        if (name.isNotEmpty && area.isNotEmpty) return '$name, $area';
        return name.isNotEmpty ? name : (area.isNotEmpty ? area : 'Delivery');
    }
    return name.isNotEmpty ? name : 'Walk-in customer';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final can = ref.watch(orderPermissionsProvider);
    final overdue = isOverdue(order, widget.now, widget.alertMinutes);
    final fresh = order.status == OrderStatus.fresh;
    final primary = primaryActionFor(
      status: order.status,
      orderType: order.orderType,
      amountDue: order.amountDue,
      can: can,
    );
    final canDecline = fresh && can.canCancel;
    final pay = paymentBadge(
      status: order.paymentStatus,
      orderStatus: order.status,
      amountDue: order.amountDue,
    );
    final status = statusBadge(order.status, order.orderType);

    final borderColor = overdue
        ? palette.danger
        : fresh
            ? scheme.primary
            : palette.line;
    final waited = order.placedAt == null ? null : widget.now.difference(order.placedAt!);

    final shown = order.lines.take(3).toList();
    final more = order.lines.length - shown.length;

    return Semantics(
      container: true,
      label: 'Order ${order.orderNo}, ${statusLabel(order.status, bangla: false)}',
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Rad.panel),
          side: BorderSide(color: borderColor, width: overdue || fresh ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _open,
          child: Padding(
            padding: const EdgeInsets.all(Sp.md + 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('#${order.orderNo}', style: context.textStyles.titleMedium),
                    const SizedBox(width: Sp.sm),
                    OrderTypePill(order.orderType),
                    const Spacer(),
                    if (order.isScheduled && order.scheduledFor != null)
                      IconText(
                        Icons.schedule_rounded,
                        'For ${formatWhen(order.scheduledFor!, now: widget.now)}',
                        color: palette.accent,
                        bold: true,
                      )
                    else if (waited != null)
                      IconText(
                        Icons.timer_outlined,
                        overdue
                            ? 'Waiting ${formatMinutes(waited.inMinutes)}'
                            : formatAgo(order.placedAt!, now: widget.now),
                        color: overdue ? palette.danger : palette.muted,
                        bold: overdue,
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _whoLine(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textStyles.titleSmall,
                      ),
                    ),
                    if (widget.showStatus) ...[
                      const SizedBox(width: Sp.sm),
                      StatusPill(status.label, tone: status.tone),
                    ],
                  ],
                ),
                if (shown.isNotEmpty) ...[
                  const SizedBox(height: Sp.sm),
                  for (final line in shown)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 30,
                            child: Text(
                              '${line.quantity} x',
                              style: context.textStyles.bodyMedium?.copyWith(
                                color: palette.muted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              line.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textStyles.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (more > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '+$more more ${more == 1 ? 'item' : 'items'}',
                        style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                      ),
                    ),
                ],
                if (order.hasNote) ...[
                  const SizedBox(height: Sp.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: palette.warningSoft,
                      borderRadius: BorderRadius.circular(Rad.control - 4),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.sticky_note_2_outlined, size: 15, color: palette.warning),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            order.note!.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.textStyles.bodySmall?.copyWith(color: palette.warning),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: Sp.md),
                Row(
                  children: [
                    StatusPill(pay.label, tone: pay.tone),
                    const Spacer(),
                    Text(
                      formatMoney(order.total, currency: order.currency),
                      style: context.textStyles.titleSmall,
                    ),
                  ],
                ),
                if (primary != null || canDecline) ...[
                  const SizedBox(height: Sp.md),
                  Row(
                    children: [
                      if (primary != null)
                        Expanded(
                          child: AppButton(
                            label: primary.text,
                            loading: _busy,
                            onPressed: () => _runPrimary(primary),
                          ),
                        ),
                      if (primary != null && canDecline) const SizedBox(width: Sp.sm),
                      if (canDecline)
                        AppButton(
                          label: 'Decline',
                          kind: AppButtonKind.secondary,
                          onPressed: _busy ? null : _decline,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
