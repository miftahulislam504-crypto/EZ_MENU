import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/order_labels.dart';
import '../../orders/widgets/order_bits.dart';
import '../delivery_logic.dart';
import '../delivery_models.dart';

/// One delivery order: who and where, what is owed, who carries it, and the
/// next thing to do.
class DeliveryCard extends StatelessWidget {
  const DeliveryCard({
    super.key,
    required this.order,
    required this.now,
    required this.currency,
    required this.canManage,
    required this.canContacts,
    required this.onOpen,
    required this.onChooseRider,
    required this.onSendOut,
    required this.onDelivered,
    required this.onCall,
    this.busy = false,
  });

  final DeliveryOrder order;
  final DateTime now;
  final String currency;
  final bool canManage;
  final bool canContacts;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onChooseRider;
  final VoidCallback onSendOut;
  final VoidCallback onDelivered;
  final void Function(String phone) onCall;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final lane = laneOf(order);
    final late = delayText(order, now);
    final cash = cashToCollect(order);
    final address = canContacts ? addressLine(order) : '';
    final name = (order.customerName ?? '').trim();
    final zone = (order.zone ?? '').trim();
    final phone = canContacts ? order.customerPhone : null;

    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Rad.panel),
        side: BorderSide(color: late != null ? palette.danger : palette.line, width: late != null ? 1.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(Sp.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('#${order.orderNo}', style: context.textStyles.titleMedium),
                  const SizedBox(width: Sp.sm),
                  if (order.itemCount > 0)
                    Text(
                      order.itemCount == 1 ? '1 item' : '${order.itemCount} items',
                      style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                    ),
                  const Spacer(),
                  Text(
                    formatMoney(order.total, currency: currency),
                    style: withTabularFigures(context.textStyles.titleSmall!),
                  ),
                ],
              ),
              const SizedBox(height: Sp.sm),
              if (name.isNotEmpty || zone.isNotEmpty)
                Text(
                  [if (name.isNotEmpty) name, if (zone.isNotEmpty) zone].join('  -  '),
                  style: context.textStyles.bodyMedium,
                ),
              if (address.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(address, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
                ),
              if (canContacts && (order.instructions ?? '').trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Note: ${order.instructions!.trim()}',
                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted, fontStyle: FontStyle.italic),
                  ),
                ),
              const SizedBox(height: Sp.sm),
              Wrap(
                spacing: Sp.sm,
                runSpacing: Sp.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconText(
                    late != null ? Icons.warning_amber_rounded : Icons.timer_outlined,
                    late ?? progressText(order, now),
                    color: late != null ? palette.danger : palette.muted,
                    bold: late != null,
                  ),
                  if (cash != null)
                    StatusPill('Cash ${formatMoney(cash, currency: currency)}', tone: PillTone.warning),
                  if (order.scheduledFor != null && lane != DeliveryLane.delivered)
                    StatusPill('For ${formatWhen(order.scheduledFor!, now: now)}', tone: PillTone.info),
                ],
              ),
              const SizedBox(height: Sp.md),
              _RiderLine(order: order, onCall: onCall, canContacts: canContacts),
              if (_hasAction(lane)) ...[
                const SizedBox(height: Sp.md),
                Row(
                  children: [
                    if (phone != null && phone.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(right: Sp.sm),
                        child: IconButton.outlined(
                          tooltip: 'Call the customer',
                          icon: const Icon(Icons.call_rounded),
                          onPressed: () => onCall(phone),
                        ),
                      ),
                    Expanded(child: _action(lane)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  bool _hasAction(DeliveryLane lane) {
    if (!canManage) return false;
    switch (lane) {
      case DeliveryLane.preparing:
        return canChooseRider(order);
      case DeliveryLane.ready:
      case DeliveryLane.onTheRoad:
        return true;
      case DeliveryLane.delivered:
        return false;
    }
  }

  Widget _action(DeliveryLane lane) {
    switch (lane) {
      case DeliveryLane.preparing:
        return AppButton(
          label: order.hasRider ? 'Change rider' : 'Choose a rider',
          icon: Icons.two_wheeler_rounded,
          kind: AppButtonKind.secondary,
          expand: true,
          loading: busy,
          onPressed: onChooseRider,
        );
      case DeliveryLane.ready:
        return AppButton(
          label: order.hasRider ? 'Send out with ${order.riderName}' : 'Choose a rider and send out',
          icon: Icons.delivery_dining_rounded,
          expand: true,
          loading: busy,
          onPressed: onSendOut,
        );
      case DeliveryLane.onTheRoad:
        return AppButton(
          label: 'Mark delivered',
          icon: Icons.check_circle_outline_rounded,
          expand: true,
          loading: busy,
          onPressed: onDelivered,
        );
      case DeliveryLane.delivered:
        return const SizedBox.shrink();
    }
  }
}

class _RiderLine extends StatelessWidget {
  const _RiderLine({required this.order, required this.onCall, required this.canContacts});

  final DeliveryOrder order;
  final void Function(String phone) onCall;
  final bool canContacts;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!order.hasRider) {
      if (laneOf(order) == DeliveryLane.delivered) return const SizedBox.shrink();
      return Row(
        children: [
          Icon(Icons.two_wheeler_rounded, size: 18, color: palette.warning),
          const SizedBox(width: Sp.sm),
          Text('No rider yet', style: context.textStyles.bodySmall?.copyWith(color: palette.warning)),
        ],
      );
    }
    final phone = order.riderPhone;
    return Row(
      children: [
        Icon(Icons.two_wheeler_rounded, size: 18, color: palette.muted),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Text(
            [
              order.riderName!,
              if ((order.deliveryRef ?? '').isNotEmpty) 'Ref ${order.deliveryRef}',
            ].join('  -  '),
            style: context.textStyles.bodyMedium,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (canContacts && phone != null && phone.isNotEmpty)
          IconButton(
            tooltip: 'Call the rider',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.call_outlined),
            onPressed: () => onCall(phone),
          ),
      ],
    );
  }
}
