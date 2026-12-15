import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/widgets/widgets.dart';
import '../../ordering/order_labels.dart';
import '../../ordering/order_models.dart';

/// Rebuilds its child every few seconds with the current time, so "5 min ago"
/// and the overdue colour stay true without a refresh.
class NowBuilder extends StatefulWidget {
  const NowBuilder({
    super.key,
    required this.builder,
    this.every = const Duration(seconds: 20),
  });

  final Widget Function(BuildContext context, DateTime now) builder;
  final Duration every;

  @override
  State<NowBuilder> createState() => _NowBuilderState();
}

class _NowBuilderState extends State<NowBuilder> {
  late DateTime _now = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.every, (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _now);
}

IconData orderTypeIcon(String type) {
  switch (type) {
    case 'dine_in':
      return Icons.table_restaurant_outlined;
    case 'delivery':
      return Icons.delivery_dining_outlined;
  }
  return Icons.shopping_bag_outlined;
}

/// "Dine-in", "Takeaway" or "Delivery" with its icon.
class OrderTypePill extends StatelessWidget {
  const OrderTypePill(this.type, {super.key});

  final String type;

  @override
  Widget build(BuildContext context) {
    return StatusPill(
      orderTypeLabel(type, bangla: false),
      icon: orderTypeIcon(type),
    );
  }
}

/// The label and colour of a payment state, for cards and lists.
({String label, PillTone tone}) paymentBadge({
  required String status,
  required String orderStatus,
  required double amountDue,
}) {
  if (orderStatus == OrderStatus.pendingPayment) {
    return (label: 'Awaiting online payment', tone: PillTone.info);
  }
  switch (status) {
    case 'paid':
      return (label: 'Paid', tone: PillTone.success);
    case 'partially_paid':
      return (label: 'Part paid', tone: PillTone.warning);
    case 'refunded':
      return (label: 'Refunded', tone: PillTone.neutral);
    case 'failed':
      return (label: 'Payment failed', tone: PillTone.danger);
    case 'pending':
      return (label: 'Payment pending', tone: PillTone.info);
  }
  return (label: 'Unpaid', tone: PillTone.warning);
}

/// The pill for an order's status.
({String label, PillTone tone}) statusBadge(String status, String orderType) {
  final label = statusLabel(status, bangla: false, orderType: orderType);
  switch (status) {
    case OrderStatus.fresh:
      return (label: label, tone: PillTone.warning);
    case OrderStatus.pendingPayment:
      return (label: label, tone: PillTone.info);
    case OrderStatus.completed:
    case OrderStatus.served:
    case OrderStatus.ready:
      return (label: label, tone: PillTone.success);
    case OrderStatus.cancelled:
    case OrderStatus.rejected:
      return (label: label, tone: PillTone.danger);
  }
  return (label: label, tone: PillTone.info);
}

/// A small line of text with a leading icon ("Table 5", "Mirpur").
class IconText extends StatelessWidget {
  const IconText(this.icon, this.text, {super.key, this.color, this.bold = false});

  final IconData icon;
  final String text;
  final Color? color;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final tone = color ?? context.palette.muted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: tone),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: context.textStyles.bodyMedium?.copyWith(
              color: tone,
              fontWeight: bold ? FontWeight.w700 : null,
            ),
          ),
        ),
      ],
    );
  }
}
