import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../growth/growth_providers.dart';
import '../reports/report_logic.dart' show weekdayName;
import '../reports/widgets/report_charts.dart';
import '../reports/widgets/report_parts.dart';
import 'insight_logic.dart';
import 'insight_models.dart';
import 'insight_providers.dart';
import 'widgets/insight_widgets.dart';

/// When guests order: a grid of weekdays and hours, the busiest slots and the quiet hours.
class HeatmapScreen extends ConsumerStatefulWidget {
  const HeatmapScreen({super.key});

  @override
  ConsumerState<HeatmapScreen> createState() => _HeatmapScreenState();
}

class _HeatmapScreenState extends ConsumerState<HeatmapScreen> {
  HeatMetric _metric = HeatMetric.orders;

  Future<void> _reload() async {
    ref.invalidate(salesHeatmapProvider);
    try {
      await ref.read(salesHeatmapProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(salesHeatmapProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final text = context.textStyles;
    final palette = context.palette;

    return ReportScaffold(
      title: 'Busy hours',
      subtitle: 'When guests order, by weekday and hour',
      onRefresh: _reload,
      header: [
        SegmentedChoice<HeatMetric>(
          value: _metric,
          onChanged: (v) => setState(() => _metric = v),
          options: const [
            ChoiceOption(value: HeatMetric.orders, label: 'Orders'),
            ChoiceOption(value: HeatMetric.sales, label: 'Sales'),
          ],
        ),
      ],
      children: [
        AsyncValueView<SalesHeatmap?>(
          value: async,
          onRetry: _reload,
          loading: const SkeletonList(rows: 6),
          data: (map) {
            if (map == null) return const SizedBox.shrink();
            if (map.isEmpty) {
              return const EmptyState(
                icon: Icons.grid_view_rounded,
                title: 'No orders in this period',
                message: 'Choose a longer period, such as the last 30 days, to see when guests order.',
              );
            }
            final top = topSlots(map, _metric);
            final quiet = quietHours(map);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(heatmapHeadline(map, _metric), style: text.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        '${plural(map.totalOrders, 'order')} and ${money(map.totalSales)} in total. Times are in your business time zone.',
                        style: text.bodySmall?.copyWith(color: palette.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: _metric == HeatMetric.orders ? 'Orders by weekday and hour' : 'Sales by weekday and hour',
                  subtitle: 'Darker means busier',
                  child: HeatmapGrid(map: map, metric: _metric, money: money),
                ),
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Busiest slots',
                  child: Column(
                    children: [
                      for (final c in top)
                        FigureRow(
                          slotLabel(c.weekday, c.hour),
                          _metric == HeatMetric.orders ? plural(c.orders, 'order') : money(c.sales),
                        ),
                    ],
                  ),
                ),
                if (quiet.isNotEmpty) ...[
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Quietest hours',
                    subtitle: 'Hours with orders, but the fewest. A good time for an offer.',
                    child: Wrap(
                      spacing: Sp.sm,
                      runSpacing: Sp.sm,
                      children: [for (final h in quiet) StatusPill(hourRangeLabel(h))],
                    ),
                  ),
                ],
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Orders on a typical day',
                  subtitle: 'The average for each weekday in the period',
                  child: BarChartView(
                    bars: [
                      for (var d = 1; d <= 7; d++)
                        ChartBar(
                          label: weekdayName(d).substring(0, 3),
                          value: ordersPerWeekday(map, d),
                          caption: weekdayName(d),
                        ),
                    ],
                    format: (v) => v.toStringAsFixed(v >= 10 ? 0 : 1),
                    semanticsLabel: 'Orders on a typical day by weekday',
                  ),
                ),
                const SizedBox(height: Sp.lg),
                if (busiestHour(map) case final hour?)
                  InsightNote('The busiest hour overall is ${hourRangeLabel(hour)}.', icon: Icons.schedule_rounded),
              ],
            );
          },
        ),
      ],
    );
  }
}
