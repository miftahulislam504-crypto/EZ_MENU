import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import 'delivery_logic.dart';
import 'delivery_models.dart';
import 'delivery_providers.dart';

/// How deliveries went in a period: how many, how long they took, and what
/// each rider carried.
class DeliveryStatsScreen extends ConsumerWidget {
  const DeliveryStatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branch = ref.watch(selectedBranchProvider);
    final range = ref.watch(deliveryRangeProvider);
    final async = ref.watch(deliveryStatsProvider);
    final currency = ref.watch(currentBusinessProvider).valueOrNull?.currency ?? 'BDT';

    return AppPage(
      title: 'Delivery numbers',
      subtitle: branch == null ? 'All branches' : branch.name,
      onRefresh: () async {
        ref.invalidate(deliveryStatsProvider);
        try {
          await ref.read(deliveryStatsProvider.future);
        } catch (_) {
          // The view shows the error.
        }
      },
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedChoice<DeliveryRange>(
            value: range,
            onChanged: ref.read(deliveryRangeProvider.notifier).pick,
            options: const [
              ChoiceOption(value: DeliveryRange.today, label: 'Today'),
              ChoiceOption(value: DeliveryRange.week, label: '7 days'),
              ChoiceOption(value: DeliveryRange.month, label: '30 days'),
            ],
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<DeliveryStats?>(
            value: async,
            onRetry: () => ref.invalidate(deliveryStatsProvider),
            loading: const Padding(
              padding: EdgeInsets.only(top: Sp.xxl),
              child: LoadingView(),
            ),
            data: (stats) {
              if (stats == null || stats.delivered == 0) {
                return const SizedBox(
                  height: 320,
                  child: EmptyState(
                    icon: Icons.delivery_dining_outlined,
                    title: 'No deliveries in this period',
                    message: 'Orders that were sent out and then marked delivered are counted here.',
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: Sp.md,
                    runSpacing: Sp.md,
                    children: [
                      _Stat('Delivered', '${stats.delivered}'),
                      _Stat('Sales', formatMoney(stats.sales, currency: currency)),
                      _Stat('Leaves to door', averageText(stats.avgDispatchToDoor)),
                      _Stat('Order to door', averageText(stats.avgOrderToDoor)),
                    ],
                  ),
                  const SizedBox(height: Sp.xl),
                  const SectionTitle('By rider'),
                  ListGroup(
                    children: [
                      for (final r in stats.riders)
                        ListRow(
                          leading: const IconBadge(Icons.two_wheeler_rounded),
                          title: r.rider,
                          subtitle: r.avgMinutes == null
                              ? null
                              : 'About ${averageText(r.avgMinutes)} from leaving to the door',
                          trailing: Text(
                            r.deliveries == 1 ? '1 delivery' : '${r.deliveries} deliveries',
                            style: withTabularFigures(context.textStyles.titleSmall!),
                          ),
                          showChevron: false,
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: Sp.sm),
                    child: Text(
                      'Only orders that were sent out and then delivered count. "Leaves to door" runs from the moment the order was sent out. "Order to door" runs from when the guest placed it.',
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
