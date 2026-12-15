import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import 'kitchen_logic.dart';
import 'kitchen_models.dart';
import 'kitchen_providers.dart';

/// How fast the kitchen is: average wait before cooking starts, cooking time,
/// how many orders ran late, the busiest hours and the slowest dishes.
class KitchenPerformanceScreen extends ConsumerWidget {
  const KitchenPerformanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branch = ref.watch(selectedBranchProvider);
    final range = ref.watch(performanceRangeProvider);
    final async = ref.watch(kitchenPerformanceProvider);

    return AppPage(
      title: 'Kitchen performance',
      subtitle: branch == null ? 'All branches' : (branch.nameEn ?? branch.nameBn),
      onRefresh: () async {
        try {
          await ref.refresh(kitchenPerformanceProvider.future);
        } catch (_) {
          // The view shows the error.
        }
      },
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedChoice<PerformanceRange>(
            value: range,
            onChanged: ref.read(performanceRangeProvider.notifier).pick,
            options: const [
              ChoiceOption(value: PerformanceRange.today, label: 'Today'),
              ChoiceOption(value: PerformanceRange.week, label: '7 days'),
              ChoiceOption(value: PerformanceRange.month, label: '30 days'),
            ],
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<KitchenPerformance>(
            value: async,
            onRetry: () => ref.invalidate(kitchenPerformanceProvider),
            loading: const Padding(
              padding: EdgeInsets.only(top: Sp.xxl),
              child: LoadingView(),
            ),
            data: (p) {
              if (p.orders == 0) {
                return const SizedBox(
                  height: 320,
                  child: EmptyState(
                    icon: Icons.timer_outlined,
                    title: 'No finished orders in this period',
                    message:
                        'Times are counted from the moment an order is accepted to the moment it is marked ready. Scheduled orders are left out.',
                  ),
                );
              }
              final lateShare = p.orders == 0 ? 0 : (p.late * 100 / p.orders).round();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Stats(items: [
                    ('Orders finished', '${p.orders}'),
                    ('Average wait', minutesText(p.avgWaitMin)),
                    ('Average cooking', minutesText(p.avgPrepMin)),
                    ('Accepted to ready', minutesText(p.avgTotalMin)),
                    ('Late orders', '${p.late} ($lateShare%)'),
                  ]),
                  const SizedBox(height: Sp.xl),
                  if (p.byHour.isNotEmpty) ...[
                    const SectionTitle('Busiest hours'),
                    _HourBars(hours: p.byHour),
                    const SizedBox(height: Sp.xl),
                  ],
                  if (p.slowest.isNotEmpty) ...[
                    const SectionTitle('Slowest dishes'),
                    ListGroup(
                      children: [
                        for (final d in p.slowest)
                          ListRow(
                            title: d.name,
                            subtitle: '${d.orders} orders',
                            trailing: Text(
                              minutesText(d.avgTotalMin),
                              style: withTabularFigures(context.textStyles.titleSmall!),
                            ),
                          ),
                      ],
                    ),
                    Text(
                      'Only dishes ordered at least twice are listed. An order with several dishes counts for each of them.',
                      style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.items});

  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Wrap(
      spacing: Sp.md,
      runSpacing: Sp.md,
      children: [
        for (final (label, value) in items)
          Container(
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
          ),
      ],
    );
  }
}

/// One bar per hour: how many orders were finished, with the average time.
class _HourBars extends StatelessWidget {
  const _HourBars({required this.hours});

  final List<HourStat> hours;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    var most = 1;
    for (final h in hours) {
      if (h.orders > most) most = h.orders;
    }
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        children: [
          for (final h in hours)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Semantics(
                label: '${hourText(h.hour)}, ${h.orders} orders, average ${minutesText(h.avgTotalMin)}',
                child: Row(
                  children: [
                    SizedBox(
                      width: 52,
                      child: Text(hourText(h.hour), style: context.textStyles.bodySmall),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) => Stack(
                          children: [
                            Container(
                              height: 14,
                              decoration: BoxDecoration(
                                color: context.colors.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                            Container(
                              height: 14,
                              width: box.maxWidth * (h.orders / most),
                              decoration: BoxDecoration(
                                color: context.colors.primary,
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 96,
                      child: Text(
                        '${h.orders} - ${minutesText(h.avgTotalMin)}',
                        textAlign: TextAlign.end,
                        style: withTabularFigures(context.textStyles.bodySmall!),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
