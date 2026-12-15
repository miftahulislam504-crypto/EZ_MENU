import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../reports/report_logic.dart';
import '../reports/report_models.dart';
import '../reports/reports_repository.dart';
import '../reports/widgets/report_charts.dart';

/// Sales of the last days on the Home screen, with how they moved against the
/// days before. Only people who may see reports get it.
class SalesTrendCard extends ConsumerStatefulWidget {
  const SalesTrendCard({super.key, required this.currency});

  final String currency;

  @override
  ConsumerState<SalesTrendCard> createState() => _SalesTrendCardState();
}

class _SalesTrendCardState extends ConsumerState<SalesTrendCard> {
  int _days = 7;

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(accessProfileProvider).has(Perm.reportsView)) return const SizedBox.shrink();
    final async = ref.watch(salesTrendProvider(_days));
    final palette = context.palette;
    final text = context.textStyles;
    String money(num v) => formatMoney(v, currency: widget.currency);

    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xl),
      child: Material(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        child: InkWell(
          borderRadius: BorderRadius.circular(Rad.panel),
          onTap: () => context.push(AppRoutes.reports),
          child: Container(
            padding: const EdgeInsets.all(Sp.lg),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Rad.panel),
              border: Border.all(color: palette.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Sales trend', style: text.titleMedium)),
                    SegmentedChoice<int>(
                      value: _days,
                      onChanged: (v) => setState(() => _days = v),
                      options: const [
                        ChoiceOption(value: 7, label: '7 days'),
                        ChoiceOption(value: 30, label: '30 days'),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: Sp.md),
                async.when(
                  skipLoadingOnReload: true,
                  loading: () => const SizedBox(height: 96, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                  error: (_, __) => Text('The trend could not be loaded. Open Reports to try again.', style: text.bodySmall?.copyWith(color: palette.muted)),
                  data: (SalesTrend? t) {
                    if (t == null) return const SizedBox.shrink();
                    final trend = trendOf(t.sales, t.previousSales);
                    final color = switch (trend) {
                      Trend.good => palette.success,
                      Trend.bad => palette.danger,
                      Trend.flat => palette.muted,
                    };
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(money(t.sales), style: text.headlineSmall),
                        const SizedBox(height: 2),
                        Text(
                          changeText(t.sales, t.previousSales).replaceFirst('the period before', 'the $_days days before'),
                          style: text.bodySmall?.copyWith(color: color),
                        ),
                        const SizedBox(height: Sp.sm),
                        SparkLine(values: [for (final d in t.days) d.sales], height: 56),
                        const SizedBox(height: Sp.xs),
                        Text('See all reports', style: text.labelLarge?.copyWith(color: palette.accent)),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
