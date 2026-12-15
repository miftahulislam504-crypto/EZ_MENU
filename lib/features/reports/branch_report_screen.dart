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

/// Branches side by side: sales, order value, speed, cancellations, rating.
class BranchReportScreen extends ConsumerWidget {
  const BranchReportScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(reportBranchesProvider);
    try {
      await ref.read(reportBranchesProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportBranchesProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final list = async.valueOrNull;

    return ReportScaffold(
      title: 'Branch comparison',
      showBranch: false,
      onRefresh: () => _reload(ref),
      onExport: list == null || list.isEmpty
          ? null
          : () {
              final p = ref.read(reportFilterProvider).period;
              saveReportCsv(context, reportFileName('branches', p.from, p.to), branchesCsv(list));
            },
      children: [
        AsyncValueView<List<BranchStats>>(
          value: async,
          onRetry: () => _reload(ref),
          loading: const SkeletonList(rows: 4),
          data: (branches) {
            if (branches.isEmpty) {
              return const EmptyState(icon: Icons.account_tree_outlined, title: 'No branches to compare');
            }
            final total = branches.fold<double>(0, (s, b) => s + b.sales);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ReportCard(
                  title: 'Sales',
                  subtitle: 'Total ${money(total)}',
                  child: ShareBars(
                    rows: shareRows<BranchStats>(
                      branches,
                      label: (b) => b.name,
                      amount: (b) => b.sales,
                      value: (b) => money(b.sales),
                      detail: (b) => '${ordersText(b.orders)}, ${percentText(shareOf(b.sales, total))} of all sales',
                    ),
                  ),
                ),
                const SizedBox(height: Sp.lg),
                for (final b in branches) ...[
                  ReportCard(
                    title: b.name,
                    child: Column(
                      children: [
                        FigureRow('Orders', '${b.orders}'),
                        FigureRow('Sales', money(b.sales)),
                        FigureRow('Average order', money(b.averageOrder)),
                        FigureRow('Discounts', money(b.discounts)),
                        FigureRow('Cancelled', '${b.cancelled} (${b.cancelRate.toStringAsFixed(1)}%)'),
                        FigureRow('Time to prepare', b.avgPrepMin == null ? 'Not enough data' : '${b.avgPrepMin!.round()} min'),
                        FigureRow(
                          'Guest rating',
                          b.rating == null ? 'No reviews' : '${b.rating!.toStringAsFixed(1)} of 5, ${plural(b.reviews, 'review')}',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: Sp.lg),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}
