import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../growth/growth_providers.dart';
import 'report_export.dart';
import 'report_logic.dart';
import 'report_models.dart';
import 'reports_repository.dart';
import 'widgets/report_charts.dart';
import 'widgets/report_parts.dart';

/// Sales in detail: where the total comes from and when guests order.
class SalesReportScreen extends ConsumerWidget {
  const SalesReportScreen({super.key});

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
    final o = async.valueOrNull;

    return ReportScaffold(
      title: 'Sales report',
      onRefresh: () => _reload(ref),
      onExport: o == null ? null : () => saveReportCsv(context, reportFileName('sales', o.from, o.to), salesCsv(o)),
      children: [
        AsyncValueView<ReportOverview?>(
          value: async,
          onRetry: () => _reload(ref),
          loading: const SkeletonList(rows: 6),
          data: (o) {
            if (o == null) return const SizedBox.shrink();
            final t = o.totals;
            final sold = t.orders == 0;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ReportCard(
                  title: 'Where the total comes from',
                  subtitle: '${ordersText(t.orders)}, ${changeText(t.sales, o.previous.sales).toLowerCase()}',
                  child: Column(
                    children: [
                      FigureRow('Dishes', money(t.subtotal)),
                      FigureRow('Discounts', '-${money(t.discounts)}'),
                      FigureRow('Service charge', money(t.serviceCharge)),
                      FigureRow('Tax', money(t.tax)),
                      FigureRow('Delivery charge', money(t.delivery)),
                      const Divider(),
                      FigureRow('Total sales', money(t.sales), bold: true),
                    ],
                  ),
                ),
                if (!sold) ...[
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Order types',
                    child: ShareBars(
                      rows: shareRows<ReportBucket>(
                        o.byType,
                        label: (b) => orderTypeLabel(b.key),
                        amount: (b) => b.sales,
                        value: (b) => money(b.sales),
                        detail: (b) => '${ordersText(b.orders)}, ${percentText(shareOf(b.sales, t.sales))} of sales',
                      ),
                    ),
                  ),
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'How orders arrive',
                    child: ShareBars(
                      rows: shareRows<ReportBucket>(
                        o.bySource,
                        label: (b) => orderSourceLabel(b.key),
                        amount: (b) => b.sales,
                        value: (b) => money(b.sales),
                        detail: (b) => ordersText(b.orders),
                      ),
                    ),
                  ),
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Busy hours',
                    subtitle: _peakHour(o),
                    child: BarChartView(
                      bars: [
                        for (final b in o.byHour)
                          ChartBar(label: hourLabel(int.tryParse(b.key) ?? 0), value: b.sales, caption: '${hourLabel(int.tryParse(b.key) ?? 0)}, ${ordersText(b.orders)}'),
                      ],
                      format: compactMoney,
                      semanticsLabel: 'Sales by hour',
                    ),
                  ),
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Days of the week',
                    subtitle: _peakWeekday(o),
                    child: BarChartView(
                      bars: [
                        for (final b in o.byWeekday)
                          ChartBar(
                            label: weekdayName(int.tryParse(b.key) ?? 1).substring(0, 3),
                            value: b.sales,
                            caption: '${weekdayName(int.tryParse(b.key) ?? 1)}, ${ordersText(b.orders)}',
                          ),
                      ],
                      format: compactMoney,
                      semanticsLabel: 'Sales by weekday',
                    ),
                  ),
                ],
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Discounts',
                  subtitle: plural(o.discounts.ordersWithDiscount, 'order') + ' had a discount',
                  child: Column(
                    children: [
                      FigureRow('Offers and promo codes', money(o.discounts.offers)),
                      FigureRow('Loyalty points', money(o.discounts.loyalty)),
                      FigureRow('Given by staff', money(o.discounts.manual)),
                      const Divider(),
                      FigureRow('Total', money(o.discounts.total), bold: true),
                    ],
                  ),
                ),
                if (o.topOffers.isNotEmpty) ...[
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Offers that were used',
                    child: ShareBars(
                      rows: shareRows<ReportOffer>(
                        o.topOffers,
                        label: (x) => x.name,
                        amount: (x) => x.amount,
                        value: (x) => money(x.amount),
                        detail: (x) => '${plural(x.uses, 'use')}${(x.code ?? '').isEmpty ? '' : ', code ${x.code}'}',
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Loyalty points',
                  child: Column(
                    children: [
                      FigureRow('Points given to guests', '${o.pointsEarned}'),
                      FigureRow('Points guests spent', '${o.pointsRedeemed}'),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  String? _peakHour(ReportOverview o) {
    final best = peakBucket(o.byHour);
    return best == null ? null : 'Busiest hour: ${hourLabel(int.tryParse(best.key) ?? 0)}';
  }

  String? _peakWeekday(ReportOverview o) {
    final best = peakBucket(o.byWeekday);
    return best == null ? null : 'Strongest day: ${weekdayName(int.tryParse(best.key) ?? 1)}';
  }
}
