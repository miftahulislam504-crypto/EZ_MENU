import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/logic/sold_out.dart';
import '../../../core/widgets/widgets.dart';
import '../../orders/widgets/order_bits.dart';
import '../../orders/payment_logic.dart';
import '../table_models.dart';

/// Totals of the bill: subtotal, charges, paid, and what is still due.
class SessionMoneyCard extends StatelessWidget {
  const SessionMoneyCard({super.key, required this.money, required this.billRequested});

  final SessionMoney money;
  final bool billRequested;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final cur = money.currency;
    final settled = money.due <= 0.004 && money.total > 0;

    Widget line(String label, double value, {bool strong = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: (strong ? context.textStyles.titleSmall : context.textStyles.bodyMedium)
                      ?.copyWith(color: strong ? null : palette.muted),
                ),
              ),
              Text(
                formatMoney(value, currency: cur),
                style: (strong ? context.textStyles.titleSmall : context.textStyles.bodyMedium)
                    ?.copyWith(color: color),
              ),
            ],
          ),
        );

    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Bill', style: context.textStyles.titleMedium),
              ),
              if (billRequested) const StatusPill('Bill requested', tone: PillTone.warning),
              if (settled) ...[
                if (billRequested) const SizedBox(width: 6),
                const StatusPill('Paid in full', tone: PillTone.success),
              ],
            ],
          ),
          const SizedBox(height: Sp.sm),
          line('Subtotal', money.subtotal),
          if (money.serviceCharge > 0.004) line('Service charge', money.serviceCharge),
          if (money.taxTotal > 0.004) line('Tax', money.taxTotal),
          const Divider(height: Sp.lg),
          line('Total', money.total, strong: true),
          if (money.paid > 0.004) line('Paid', money.paid, color: palette.success),
          if (money.refunded > 0.004) line('Refunded', money.refunded),
          const SizedBox(height: Sp.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
            decoration: BoxDecoration(
              color: money.due > 0.004 ? palette.warningSoft : palette.successSoft,
              borderRadius: BorderRadius.circular(Rad.control),
            ),
            child: Row(
              children: [
                Expanded(child: Text('Amount due', style: context.textStyles.titleSmall)),
                Text(
                  formatMoney(money.due, currency: cur),
                  style: context.textStyles.titleLarge?.copyWith(
                    color: money.due > 0.004 ? palette.warning : palette.success,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One order of the sitting with its dishes, what was paid and what is due.
class SessionOrderCard extends StatelessWidget {
  const SessionOrderCard({
    super.key,
    required this.order,
    required this.currency,
    required this.onOpen,
    this.onAddDishes,
  });

  final SessionOrder order;
  final String currency;
  final VoidCallback onOpen;
  final VoidCallback? onAddDishes;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final placed = order.placedAt;
    final badge = statusBadge(order.status, order.orderType);
    final meta = <String>[
      if (placed != null) formatClock12(placed.toLocal()),
      if (order.createdByName != null) 'by ${order.createdByName}',
    ];

    return Semantics(
      container: true,
      label: 'Order ${order.orderNo}, ${badge.label}',
      child: Container(
        decoration: BoxDecoration(
          color: context.colors.surface,
          borderRadius: BorderRadius.circular(Rad.panel),
          border: Border.all(color: palette.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(Rad.panel)),
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.sm, Sp.sm),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Order #${order.orderNo}', style: context.textStyles.titleSmall),
                          if (meta.isNotEmpty)
                            Text(
                              meta.join(' - '),
                              style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                            ),
                        ],
                      ),
                    ),
                    StatusPill(badge.label, tone: badge.tone),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(Sp.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in order.items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Sp.sm),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 32,
                            child: Text('${item.quantity} x', style: context.textStyles.bodyMedium),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(item.name, style: context.textStyles.bodyMedium),
                                if (item.optionsText.isNotEmpty)
                                  Text(
                                    item.optionsText.join(', '),
                                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                                  ),
                                if (item.note != null)
                                  Text(
                                    item.note!,
                                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                                  ),
                                if (item.settled || item.isAddition)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Wrap(
                                      spacing: 6,
                                      children: [
                                        if (item.isAddition) const StatusPill('Added later'),
                                        if (item.settled) const StatusPill('Paid', tone: PillTone.success),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: Sp.sm),
                          Text(formatMoney(item.lineTotal, currency: currency), style: context.textStyles.bodyMedium),
                        ],
                      ),
                    ),
                  if (order.note != null) ...[
                    Text(
                      'Note: ${order.note}',
                      style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                    ),
                    const SizedBox(height: Sp.sm),
                  ],
                  const Divider(height: Sp.lg),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          order.amountPaid > 0.004
                              ? 'Paid ${formatMoney(order.amountPaid, currency: currency)}'
                              : 'Not paid yet',
                          style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                        ),
                      ),
                      Text(formatMoney(order.total, currency: currency), style: context.textStyles.titleSmall),
                    ],
                  ),
                  if (onAddDishes != null && order.canAddItems) ...[
                    const SizedBox(height: Sp.md),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AppButton(
                        label: 'Add dishes',
                        icon: Icons.add_rounded,
                        kind: AppButtonKind.tonal,
                        onPressed: onAddDishes,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Payments and refunds taken against the sitting, newest first.
class SessionPaymentsList extends StatelessWidget {
  const SessionPaymentsList({super.key, required this.payments, required this.currency});

  final List<SessionPayment> payments;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListGroup(
      children: [
        for (final p in payments)
          ListRow(
            leading: IconBadge(p.isRefund ? Icons.undo_rounded : Icons.payments_outlined),
            title: '${p.isRefund ? 'Refund' : 'Payment'} - ${PayMethod.shortLabel(p.method)}',
            subtitle: [
              if (p.orderNo != null) 'Order #${p.orderNo}',
              if (p.createdAt != null) formatClock12(p.createdAt!.toLocal()),
              if (p.receivedBy != null) p.receivedBy!,
              if (p.reference != null) p.reference!,
            ].join(' - '),
            trailing: Text(
              '${p.isRefund ? '-' : ''}${formatMoney(p.amount, currency: currency)}',
              style: context.textStyles.titleSmall?.copyWith(color: p.isRefund ? palette.danger : null),
            ),
          ),
      ],
    );
  }
}
