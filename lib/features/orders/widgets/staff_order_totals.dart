import 'package:flutter/material.dart';

import '../../../core/logic/money.dart';
import '../../../core/widgets/widgets.dart';
import '../../ordering/growth_logic.dart';
import '../../ordering/order_models.dart';

/// Subtotal, charges and the total, as the server worked them out.
class StaffOrderTotals extends StatelessWidget {
  const StaffOrderTotals({
    super.key,
    required this.quote,
    required this.currency,
    required this.loading,
    this.error,
    this.dishesOnly = false,
  });

  final OrderQuote? quote;
  final String currency;
  final bool loading;
  final String? error;

  /// Adding to a running order: only the dishes are priced here.
  final bool dishesOnly;

  /// One line for every offer, code, points and staff discount, so the lines
  /// add up to the discount total. Falls back to one line when the quote has
  /// a total but no parts.
  List<Widget> _discountRows(
    OrderQuote q,
    Widget Function(String label, double value, {bool strong, bool negative}) row,
  ) {
    if (q.discountTotal <= 0.004) return const <Widget>[];
    final parts = discountRows(q, bangla: false, manualLabel: 'Discount from the restaurant');
    if (parts.isEmpty) return [row('Discount', q.discountTotal, negative: true)];
    return [for (final part in parts) row(part.label, part.amount, negative: true)];
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final q = quote;
    if (q == null) {
      return FormSection(
        children: [
          if (error != null)
            Text(error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger))
          else
            Row(
              children: [
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: Sp.md),
                Text('Working out the price', style: context.textStyles.bodyMedium),
              ],
            ),
        ],
      );
    }

    Widget row(String label, double value, {bool strong = false, bool negative = false}) {
      final style = strong ? context.textStyles.titleMedium : context.textStyles.bodyMedium;
      final text = formatMoney(value, currency: currency);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(child: Text(label, style: style)),
            Text(negative ? '- $text' : text, style: withTabularFigures(style!)),
          ],
        ),
      );
    }

    return FormSection(
      children: [
        Opacity(
          opacity: loading ? 0.55 : 1,
          child: Column(
            children: [
              row(dishesOnly ? 'Dishes' : 'Subtotal', q.subtotal),
              if (!dishesOnly) ...[
                ..._discountRows(q, row),
                if (q.serviceCharge > 0) row('Service charge', q.serviceCharge),
                if (q.taxTotal > 0 && q.taxMode != 'inclusive') row(q.taxLabel ?? 'Tax', q.taxTotal),
                if (q.deliveryCharge > 0) row('Delivery charge', q.deliveryCharge),
                const Divider(height: Sp.xl),
                row('Total', q.total, strong: true),
              ] else
                Padding(
                  padding: const EdgeInsets.only(top: Sp.sm),
                  child: Text(
                    'Service charge and tax are worked out again for the whole order when the dishes are added.',
                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                  ),
                ),
            ],
          ),
        ),
        if (error != null)
          Text(error!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
      ],
    );
  }
}
