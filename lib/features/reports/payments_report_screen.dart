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

/// Money received by method, refunds, and orders not paid in full.
class PaymentsReportScreen extends ConsumerWidget {
  const PaymentsReportScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(reportPaymentsProvider);
    try {
      await ref.read(reportPaymentsProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportPaymentsProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final r = async.valueOrNull;

    return ReportScaffold(
      title: 'Payments report',
      onRefresh: () => _reload(ref),
      onExport: r == null
          ? null
          : () {
              final p = ref.read(reportFilterProvider).period;
              saveReportCsv(context, reportFileName('payments', p.from, p.to), paymentsCsv(r));
            },
      children: [
        AsyncValueView<ReportPayments?>(
          value: async,
          onRetry: () => _reload(ref),
          loading: const SkeletonList(rows: 5),
          data: (r) {
            if (r == null) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KpiGrid(
                  children: [
                    KpiCard(label: 'Collected', value: money(r.collected)),
                    KpiCard(label: 'Refunded', value: money(r.refunded)),
                    KpiCard(label: 'Net received', value: money(r.net)),
                  ],
                ),
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'By method',
                  child: r.byMethod.isEmpty
                      ? const EmptyState(icon: Icons.payments_outlined, title: 'No payments in this period')
                      : ShareBars(
                          rows: shareRows<PaymentMethodRow>(
                            r.byMethod,
                            label: (m) => paymentMethodLabel(m.method),
                            amount: (m) => m.net,
                            value: (m) => money(m.net),
                            detail: (m) =>
                                '${plural(m.count, 'payment')}, ${money(m.collected)} collected${m.refunded > 0 ? ', ${money(m.refunded)} refunded' : ''}',
                          ),
                        ),
                ),
                if (r.byDay.isNotEmpty) ...[
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Received by day',
                    child: BarChartView(
                      bars: [for (final b in r.byDay) ChartBar(label: bucketDayLabel(b.key), value: b.sales < 0 ? 0 : b.sales)],
                      format: compactMoney,
                      semanticsLabel: 'Net payments by day',
                    ),
                  ),
                ],
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Not paid yet',
                  subtitle: 'Orders of this period with a balance left',
                  child: Column(
                    children: [
                      FigureRow('Orders', '${r.outstandingOrders}'),
                      FigureRow('Amount', money(r.outstandingAmount), bold: true),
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
}
