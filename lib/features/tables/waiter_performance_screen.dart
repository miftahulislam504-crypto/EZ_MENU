import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../kitchen/kitchen_logic.dart';
import '../orders/order_permissions.dart';
import 'table_models.dart';
import 'tables_providers.dart';

/// What each waiter handled in a period: tables, orders taken, sales and how
/// quickly ready dishes reached the guests.
class WaiterPerformanceScreen extends ConsumerWidget {
  const WaiterPerformanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branch = ref.watch(selectedBranchProvider);
    final range = ref.watch(waiterRangeProvider);
    final async = ref.watch(waiterPerformanceProvider);
    final currency = ref.watch(currentBusinessProvider).valueOrNull?.currency ?? 'BDT';

    return AppPage(
      title: 'Waiter performance',
      subtitle: branch == null ? 'All branches' : (branch.nameEn ?? branch.nameBn),
      onRefresh: () async {
        try {
          await ref.refresh(waiterPerformanceProvider.future);
        } catch (_) {
          // The view shows the error.
        }
      },
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedChoice<WaiterRange>(
            value: range,
            onChanged: ref.read(waiterRangeProvider.notifier).pick,
            options: const [
              ChoiceOption(value: WaiterRange.today, label: 'Today'),
              ChoiceOption(value: WaiterRange.week, label: '7 days'),
              ChoiceOption(value: WaiterRange.month, label: '30 days'),
            ],
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<List<WaiterRow>>(
            value: async,
            onRetry: () => ref.invalidate(waiterPerformanceProvider),
            loading: const Padding(
              padding: EdgeInsets.only(top: Sp.xxl),
              child: LoadingView(),
            ),
            data: (rows) {
              if (rows.isEmpty) {
                return const SizedBox(
                  height: 320,
                  child: EmptyState(
                    icon: Icons.groups_2_outlined,
                    title: 'No waiter activity in this period',
                    message:
                        'Orders taken, tables seated and dishes served by staff appear here once they happen.',
                  ),
                );
              }
              final sales = rows.fold<double>(0, (sum, r) => sum + r.salesTaken);
              final taken = rows.fold<int>(0, (sum, r) => sum + r.ordersTaken);
              final served = rows.fold<int>(0, (sum, r) => sum + r.ordersServed);
              final tables = rows.fold<int>(0, (sum, r) => sum + r.tables);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: Sp.md,
                    runSpacing: Sp.md,
                    children: [
                      _Stat('Sales taken', formatMoney(sales, currency: currency)),
                      _Stat('Orders taken', '$taken'),
                      _Stat('Orders served', '$served'),
                      _Stat('Tables seated', '$tables'),
                    ],
                  ),
                  const SizedBox(height: Sp.xl),
                  const SectionTitle('By person'),
                  ListGroup(
                    children: [
                      for (final r in rows)
                        ListRow(
                          leading: const IconBadge(Icons.person_outline_rounded),
                          title: r.name,
                          subtitle: [
                            MemberRole.label(r.role),
                            r.tables == 1 ? '1 table' : '${r.tables} tables',
                            r.ordersTaken == 1 ? '1 order taken' : '${r.ordersTaken} orders taken',
                            '${r.ordersServed} served',
                            if (r.avgServeMinutes != null) 'dishes reach the table in ${minutesText(r.avgServeMinutes)}',
                          ].join(', '),
                          trailing: Text(
                            formatMoney(r.salesTaken, currency: currency),
                            style: withTabularFigures(context.textStyles.titleSmall!),
                          ),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: Sp.sm),
                    child: Text(
                      'Sales count orders a person entered, except cancelled and declined ones. Serving time runs from "ready" to "served". Tables count sittings where the person was the waiter.',
                      style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: 168,
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
          const SizedBox(height: 6),
          Text(value, style: withTabularFigures(context.textStyles.headlineSmall!)),
        ],
      ),
    );
  }
}
