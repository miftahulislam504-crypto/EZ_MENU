import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_providers.dart';
import 'report_logic.dart';
import 'report_models.dart';
import 'reports_repository.dart';
import 'widgets/report_charts.dart';
import 'widgets/report_parts.dart';

/// The start of the reports: the headline figures of the period, a chart of
/// sales by day and the way into each report.
class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(reportOverviewProvider);
    try {
      await ref.read(reportOverviewProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportOverviewProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final branches = ref.watch(accessibleBranchesProvider).valueOrNull ?? const [];

    return ReportScaffold(
      title: 'Reports',
      subtitle: 'How the business is doing',
      onRefresh: () => _reload(ref),
      children: [
        AsyncValueView<ReportOverview?>(
          value: async,
          onRetry: () => _reload(ref),
          loading: const SkeletonList(rows: 5),
          data: (o) {
            if (o == null) return const SizedBox.shrink();
            final t = o.totals;
            final p = o.previous;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KpiGrid(
                  children: [
                    KpiCard(label: 'Sales', value: money(t.sales), note: changeText(t.sales, p.sales), trend: trendOf(t.sales, p.sales)),
                    KpiCard(label: 'Orders', value: '${t.orders}', note: changeText(t.orders, p.orders), trend: trendOf(t.orders, p.orders)),
                    KpiCard(
                      label: 'Average order',
                      value: money(t.averageOrder),
                      note: changeText(t.averageOrder, p.averageOrder),
                      trend: trendOf(t.averageOrder, p.averageOrder),
                    ),
                    KpiCard(
                      label: 'Discounts given',
                      value: money(t.discounts),
                      note: changeText(t.discounts, p.discounts),
                      trend: trendOf(t.discounts, p.discounts, higherIsBetter: false),
                    ),
                    KpiCard(
                      label: 'Cancelled orders',
                      value: '${t.cancelled}',
                      note: changeText(t.cancelled, p.cancelled),
                      trend: trendOf(t.cancelled, p.cancelled, higherIsBetter: false),
                    ),
                    KpiCard(
                      label: 'Refunded',
                      value: money(t.refunded),
                      note: changeText(t.refunded, p.refunded),
                      trend: trendOf(t.refunded, p.refunded, higherIsBetter: false),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Sales by day',
                  subtitle: o.byDay.isEmpty ? null : 'Best day: ${_bestDay(o, money)}',
                  child: o.totals.orders == 0
                      ? const EmptyState(icon: Icons.bar_chart_rounded, title: 'No sales in this period')
                      : BarChartView(
                          bars: [
                            for (final b in o.byDay)
                              ChartBar(label: bucketDayLabel(b.key), value: b.sales, caption: '${bucketDayLabel(b.key)}, ${ordersText(b.orders)}'),
                          ],
                          format: (v) => compactMoney(v),
                          semanticsLabel: 'Sales by day',
                        ),
                ),
              ],
            );
          },
        ),
        ListGroup(
          title: 'Reports',
          children: [
            ListRow(
              title: 'Sales',
              subtitle: 'Totals, order types, hours and weekdays',
              leading: const IconBadge(Icons.show_chart_rounded),
              showChevron: true,
              onTap: () => context.push(AppRoutes.reportSales),
            ),
            ListRow(
              title: 'Dishes',
              subtitle: 'Best sellers, categories, combos and slow dishes',
              leading: const IconBadge(Icons.restaurant_menu_rounded),
              showChevron: true,
              onTap: () => context.push(AppRoutes.reportItems),
            ),
            ListRow(
              title: 'Payments',
              subtitle: 'What was collected, by method, and what is unpaid',
              leading: const IconBadge(Icons.payments_outlined),
              showChevron: true,
              onTap: () => context.push(AppRoutes.reportPayments),
            ),
            ListRow(
              title: 'Guests',
              subtitle: 'New and returning guests, top spenders',
              leading: const IconBadge(Icons.groups_outlined),
              showChevron: true,
              onTap: () => context.push(AppRoutes.reportCustomers),
            ),
            ListRow(
              title: 'Demand',
              subtitle: 'What sells on which day, and the busy hours',
              leading: const IconBadge(Icons.insights_outlined),
              showChevron: true,
              onTap: () => context.push(AppRoutes.reportDemand),
            ),
            if (branches.length > 1)
              ListRow(
                title: 'Branch comparison',
                subtitle: 'Sales, speed and ratings side by side',
                leading: const IconBadge(Icons.account_tree_outlined),
                showChevron: true,
                onTap: () => context.push(AppRoutes.reportBranches),
              ),
          ],
        ),
        ListGroup(
          title: 'Insights and files',
          children: [
            ListRow(
              title: 'Insights',
              subtitle: 'What changed, what sells and where to act',
              leading: const IconBadge(Icons.lightbulb_outline_rounded),
              showChevron: true,
              onTap: () => context.push(AppRoutes.insights),
            ),
            ListRow(
              title: 'Sales heatmap',
              subtitle: 'Orders and sales by weekday and hour',
              leading: const IconBadge(Icons.grid_on_rounded),
              showChevron: true,
              onTap: () => context.push(AppRoutes.heatmap),
            ),
            ListRow(
              title: 'Menu engineering',
              subtitle: 'Which dishes to promote, fix or drop',
              leading: const IconBadge(Icons.donut_small_outlined),
              showChevron: true,
              onTap: () => context.push(AppRoutes.menuEngineering),
            ),
            ListRow(
              title: 'Export centre',
              subtitle: 'Excel, CSV and PDF files of your reports and records',
              leading: const IconBadge(Icons.file_download_outlined),
              showChevron: true,
              onTap: () => context.push(AppRoutes.exportCenter),
            ),
            ListRow(
              title: 'Scheduled reports',
              subtitle: 'Email a report every day, week or month',
              leading: const IconBadge(Icons.schedule_send_outlined),
              showChevron: true,
              onTap: () => context.push(AppRoutes.reportSchedules),
            ),
          ],
        ),
      ],
    );
  }

  String _bestDay(ReportOverview o, String Function(num) money) {
    final best = peakBucket(o.byDay);
    return best == null ? 'none' : '${bucketDayLabel(best.key)}, ${money(best.sales)}';
  }
}
