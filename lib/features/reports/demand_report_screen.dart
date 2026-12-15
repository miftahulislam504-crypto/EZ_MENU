import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import 'report_export.dart';
import 'report_logic.dart';
import 'report_models.dart';
import 'reports_repository.dart';
import 'widgets/report_charts.dart';
import 'widgets/report_parts.dart';

/// What each dish sells on each day of the week, which dishes are rising or
/// falling, and the hours that need the most hands.
class DemandReportScreen extends ConsumerWidget {
  const DemandReportScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(reportDemandProvider);
    try {
      await ref.read(reportDemandProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(reportDemandProvider);
    final days = ref.watch(demandDaysProvider);
    final r = async.valueOrNull;

    return ReportScaffold(
      title: 'Demand report',
      subtitle: 'Plan what to prepare and when to staff up',
      showRange: false,
      onRefresh: () => _reload(ref),
      onExport: r == null ? null : () => saveReportCsv(context, 'demand-last-${r.days}-days', demandCsv(r)),
      header: [
        SegmentedChoice<int>(
          value: days,
          onChanged: (v) => ref.read(demandDaysProvider.notifier).state = v,
          options: const [
            ChoiceOption(value: 14, label: '14 days'),
            ChoiceOption(value: 28, label: '28 days'),
            ChoiceOption(value: 60, label: '60 days'),
          ],
        ),
      ],
      children: [
        AsyncValueView<ReportDemand?>(
          value: async,
          onRetry: () => _reload(ref),
          loading: const SkeletonList(rows: 5),
          data: (r) {
            if (r == null) return const SizedBox.shrink();
            if (r.items.isEmpty) {
              return const EmptyState(
                icon: Icons.insights_outlined,
                title: 'Not enough orders yet',
                message: 'Demand shows after guests have ordered for a few days.',
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ReportCard(
                  title: 'Orders through the day',
                  subtitle: _busiest(r),
                  child: BarChartView(
                    bars: [
                      for (final h in r.hours)
                        ChartBar(label: hourLabel(h.hour), value: h.ordersPerDay, caption: hourLabel(h.hour)),
                    ],
                    format: (v) => v.toStringAsFixed(v >= 10 ? 0 : 1),
                    semanticsLabel: 'Orders per day by hour',
                  ),
                ),
                const SizedBox(height: Sp.lg),
                ReportCard(
                  title: 'Dishes',
                  subtitle: 'Average sold per day over the last ${r.days} days. The line under each dish shows the weekdays, Monday first.',
                  child: Column(
                    children: [for (final i in r.items) _DemandRow(item: i)],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  String? _busiest(ReportDemand r) {
    HourLoad? best;
    for (final h in r.hours) {
      if (h.ordersPerDay > 0 && (best == null || h.ordersPerDay > best.ordersPerDay)) best = h;
    }
    return best == null ? null : 'Busiest hour: ${hourLabel(best.hour)}, about ${best.ordersPerDay.toStringAsFixed(1)} orders a day';
  }
}

class _DemandRow extends StatelessWidget {
  const _DemandRow({required this.item});

  final DemandItem item;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    final change = changePercent(item.last7, item.prev7);
    final rising = change != null && change >= 10;
    final falling = change != null && change <= -10;
    final avg = item.weekdayAvg;
    final top = avg.fold<double>(0, (m, v) => v > m ? v : m);
    var bestDay = 0;
    for (var i = 0; i < avg.length; i++) {
      if (avg[i] > avg[bestDay]) bestDay = i;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(item.name, style: text.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (rising) StatusPill('Rising', tone: PillTone.success),
              if (falling) StatusPill('Falling', tone: PillTone.warning),
              const SizedBox(width: Sp.sm),
              Text('${item.perDay.toStringAsFixed(1)} a day', style: text.titleSmall),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: Tooltip(
                      message: '${weekdayName(i + 1)}: ${i < avg.length ? avg[i].toStringAsFixed(1) : '0'} a day',
                      child: Container(
                        height: 18,
                        decoration: BoxDecoration(
                          color: top <= 0 || i >= avg.length
                              ? palette.line
                              : palette.accent.withValues(alpha: 0.12 + 0.88 * (avg[i] / top)),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            top <= 0
                ? '${item.total} sold in ${plural(item.total, 'order line')}'
                : 'Best on ${weekdayName(bestDay + 1)}, ${avg[bestDay].toStringAsFixed(1)} a day. Last 7 days: ${item.last7}, the 7 before: ${item.prev7}.',
            style: text.bodySmall?.copyWith(color: palette.muted),
          ),
        ],
      ),
    );
  }
}
