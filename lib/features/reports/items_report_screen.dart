import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_providers.dart';
import 'report_export.dart';
import 'report_logic.dart';
import 'report_models.dart';
import 'reports_repository.dart';
import 'widgets/report_charts.dart';
import 'widgets/report_parts.dart';

/// Which dishes sell, which category earns, how combos do and what is slow.
class ItemsReportScreen extends ConsumerStatefulWidget {
  const ItemsReportScreen({super.key});

  @override
  ConsumerState<ItemsReportScreen> createState() => _ItemsReportScreenState();
}

class _ItemsReportScreenState extends ConsumerState<ItemsReportScreen> {
  bool _byRevenue = false;

  Future<void> _reload() async {
    ref.invalidate(reportItemsProvider);
    try {
      await ref.read(reportItemsProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(reportItemsProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final r = async.valueOrNull;

    return ReportScaffold(
      title: 'Dishes report',
      onRefresh: _reload,
      onExport: r == null ? null : () {
        final p = ref.read(reportFilterProvider).period;
        saveReportCsv(context, reportFileName('dishes', p.from, p.to), itemsCsv(r));
      },
      children: [
        AsyncValueView<ReportItems?>(
          value: async,
          onRetry: _reload,
          loading: const SkeletonList(rows: 6),
          data: (r) {
            if (r == null) return const SizedBox.shrink();
            final top = _byRevenue ? r.byRevenue : r.byQuantity;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ReportCard(
                  title: 'Best sellers',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SegmentedChoice<bool>(
                        value: _byRevenue,
                        onChanged: (v) => setState(() => _byRevenue = v),
                        options: const [
                          ChoiceOption(value: false, label: 'Most sold'),
                          ChoiceOption(value: true, label: 'Most revenue'),
                        ],
                      ),
                      const SizedBox(height: Sp.lg),
                      if (top.isEmpty)
                        const EmptyState(icon: Icons.restaurant_menu_rounded, title: 'No dishes sold in this period')
                      else
                        ShareBars(
                          rows: shareRows<SoldRow>(
                            top,
                            label: (i) => i.name,
                            amount: (i) => _byRevenue ? i.revenue : i.quantity.toDouble(),
                            value: (i) => _byRevenue ? money(i.revenue) : '${i.quantity} sold',
                            detail: (i) => _byRevenue ? '${i.quantity} sold' : money(i.revenue),
                          ),
                        ),
                    ],
                  ),
                ),
                if (r.byCategory.isNotEmpty) ...[
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Categories',
                    child: ShareBars(
                      rows: shareRows<SoldRow>(
                        r.byCategory,
                        label: (i) => i.name,
                        amount: (i) => i.revenue,
                        value: (i) => money(i.revenue),
                        detail: (i) => '${i.quantity} sold',
                      ),
                    ),
                  ),
                ],
                if (r.combos.isNotEmpty) ...[
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Combos',
                    child: ShareBars(
                      rows: shareRows<SoldRow>(
                        r.combos,
                        label: (i) => i.name,
                        amount: (i) => i.quantity.toDouble(),
                        value: (i) => '${i.quantity} sold',
                        detail: (i) => money(i.revenue),
                      ),
                    ),
                  ),
                ],
                if (r.slowMovers.isNotEmpty) ...[
                  const SizedBox(height: Sp.lg),
                  ReportCard(
                    title: 'Slow dishes',
                    subtitle: 'Dishes on the menu that sold the least. Think about a promotion or removing them.',
                    child: Column(
                      children: [for (final i in r.slowMovers) FigureRow(i.name, i.quantity == 0 ? 'None sold' : '${i.quantity} sold')],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}
