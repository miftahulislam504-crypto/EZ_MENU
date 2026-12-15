import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_providers.dart';
import 'report_export.dart';
import 'report_logic.dart';
import 'report_models.dart';
import 'reports_repository.dart';
import 'widgets/report_parts.dart';

/// New and returning guests, sign ups and the guests who spent the most.
class CustomersReportScreen extends ConsumerWidget {
  const CustomersReportScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(reportCustomersProvider);
    try {
      await ref.read(reportCustomersProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportCustomersProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final canOpen = ref.watch(accessProfileProvider).has(Perm.customersContact);
    final r = async.valueOrNull;

    return ReportScaffold(
      title: 'Guests report',
      onRefresh: () => _reload(ref),
      onExport: r == null
          ? null
          : () {
              final p = ref.read(reportFilterProvider).period;
              saveReportCsv(context, reportFileName('guests', p.from, p.to), customersCsv(r));
            },
      children: [
        AsyncValueView<ReportCustomers?>(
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
                    KpiCard(label: 'Guests who ordered', value: '${r.active}'),
                    KpiCard(label: 'New guests', value: '${r.newGuests}'),
                    KpiCard(label: 'Came back', value: '${r.returning}', note: '${r.repeatRate.round()}% of guests'),
                  ],
                ),
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Accounts',
                  child: Column(
                    children: [
                      FigureRow('New accounts', '${r.signups}'),
                      FigureRow('Phone numbers confirmed', '${r.verifiedSignups}'),
                      FigureRow('Orders without a phone number', '${r.ordersWithoutPhone}'),
                    ],
                  ),
                ),
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Top guests',
                  subtitle: 'By what they spent in this period',
                  child: r.top.isEmpty
                      ? const EmptyState(icon: Icons.groups_outlined, title: 'No guest orders in this period')
                      : Column(
                          children: [
                            for (final t in r.top)
                              ListRow(
                                title: t.label,
                                subtitle: ordersText(t.orders),
                                trailing: Text(money(t.spent), style: context.textStyles.titleSmall),
                                showChevron: canOpen,
                                onTap: canOpen ? () => context.push(AppRoutes.customerDetail(t.id)) : null,
                              ),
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
