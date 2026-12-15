import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../reports/report_export.dart';
import '../reports/report_logic.dart';
import '../reports/widgets/report_charts.dart';
import '../reports/widgets/report_parts.dart';
import '../segments/segment_widgets.dart' show SegmentNote;
import 'brand_logic.dart';
import 'brand_models.dart';
import 'brand_providers.dart';
import 'brand_widgets.dart';

/// The combined view of one group: sales of every brand side by side, how each brand and branch
/// contributes, how sales moved day by day and which dishes sell best across the group. The figures
/// come from the same calculation as the Reports screen of each brand, added up.
class BrandOverviewScreen extends ConsumerStatefulWidget {
  const BrandOverviewScreen({super.key, required this.groupId, required this.groupName});

  final String groupId;
  final String groupName;

  @override
  ConsumerState<BrandOverviewScreen> createState() => _BrandOverviewScreenState();
}

class _BrandOverviewScreenState extends ConsumerState<BrandOverviewScreen> {
  ReportRange _range = ReportRange.last30;
  bool _dishesByRevenue = false;

  GroupQuery get _query {
    final p = resolveRange(_range, DateTime.now());
    return (groupId: widget.groupId, from: p.from, to: p.to);
  }

  Future<void> _reload() async {
    final q = _query;
    ref.invalidate(groupOverviewProvider(q));
    ref.invalidate(groupTrendProvider(q));
    ref.invalidate(groupBestItemsProvider(q));
    try {
      await ref.read(groupOverviewProvider(q).future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query;
    final overview = ref.watch(groupOverviewProvider(q));
    final loaded = overview.valueOrNull;
    return AppPage(
      title: 'Group overview',
      subtitle: widget.groupName,
      maxWidth: 1000,
      onRefresh: _reload,
      actions: [
        if (loaded != null && loaded.brands.isNotEmpty)
          IconButton(
            tooltip: 'Download as CSV',
            icon: const Icon(Icons.download_rounded),
            onPressed: () => saveReportCsv(context, reportFileName('brands', q.from, q.to), overviewCsv(loaded)),
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _RangeBar(
            value: _range,
            onChanged: (r) => setState(() => _range = r),
          ),
          const SizedBox(height: Sp.xs),
          Text(periodText(q.from, q.to), style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
          const SizedBox(height: Sp.lg),
          AsyncValueView<GroupOverview>(
            value: overview,
            onRetry: _reload,
            loading: const SkeletonBox(height: 260, radius: 16),
            data: (o) => o.brands.isEmpty ? _empty() : _body(o, q),
          ),
        ],
      ),
    );
  }

  Widget _empty() {
    return const EmptyState(
      icon: Icons.folder_open_outlined,
      title: 'No brands in this group',
      message: 'Add the brands you want to compare from the brands screen.',
    );
  }

  Widget _body(GroupOverview o, GroupQuery q) {
    final t = o.totals;
    final p = o.previous;
    final lines = overviewHighlights(o);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Headline(overview: o, highlights: lines),
        const SizedBox(height: Sp.lg),
        KpiGrid(
          children: [
            KpiCard(
              label: 'Orders',
              value: '${t.orders}',
              note: changeText(t.orders, p.orders),
              trend: trendOf(t.orders, p.orders),
            ),
            KpiCard(
              label: 'Average order',
              value: groupMoney(t.averageOrder, o),
              note: changeText(t.averageOrder, p.averageOrder),
              trend: trendOf(t.averageOrder, p.averageOrder),
            ),
            KpiCard(
              label: 'Guests',
              value: '${t.uniqueCustomers}',
              note: changeText(t.uniqueCustomers, p.uniqueCustomers),
              trend: trendOf(t.uniqueCustomers, p.uniqueCustomers),
            ),
            KpiCard(
              label: 'Net sales',
              value: groupMoney(t.net, o),
              note: 'Sales without tax',
            ),
            KpiCard(
              label: 'Discounts given',
              value: groupMoney(t.report.discounts, o),
              note: changeText(t.report.discounts, p.report.discounts),
              trend: trendOf(t.report.discounts, p.report.discounts, higherIsBetter: false),
            ),
            KpiCard(
              label: 'Cancelled orders',
              value: '${t.report.cancelled}',
              note: groupMoney(t.report.cancelledValue, o),
              trend: trendOf(t.report.cancelled, p.report.cancelled, higherIsBetter: false),
            ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        ReportCard(
          title: 'Brands',
          subtitle: 'Ranked by sales, with each share of the group',
          child: Column(
            children: [for (final b in o.brands) _BrandLine(brand: b)],
          ),
        ),
        const SizedBox(height: Sp.lg),
        _TrendCard(query: q, overview: o),
        const SizedBox(height: Sp.lg),
        if (o.branches.length > 1) ...[
          _BranchesCard(overview: o),
          const SizedBox(height: Sp.lg),
        ],
        _DishesCard(
          query: q,
          overview: o,
          byRevenue: _dishesByRevenue,
          onChanged: (v) => setState(() => _dishesByRevenue = v),
        ),
      ],
    );
  }
}

/// The period chips. They are the periods of Reports, without a custom range.
class _RangeBar extends StatelessWidget {
  const _RangeBar({required this.value, required this.onChanged});

  final ReportRange value;
  final ValueChanged<ReportRange> onChanged;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final r in brandRanges)
            Padding(
              padding: const EdgeInsets.only(right: Sp.sm),
              child: ChoiceChip(
                label: Text(reportRangeLabel(r)),
                selected: value == r,
                onSelected: (_) => onChanged(r),
              ),
            ),
        ],
      ),
    );
  }
}

/// The big figure: the sales of the whole group and how they moved.
class _Headline extends StatelessWidget {
  const _Headline({required this.overview, required this.highlights});

  final GroupOverview overview;
  final List<String> highlights;

  @override
  Widget build(BuildContext context) {
    final text = context.textStyles;
    final palette = context.palette;
    final o = overview;
    final trend = trendOf(o.totals.sales, o.previous.sales);
    final changeColor = switch (trend) {
      Trend.good => palette.success,
      Trend.bad => palette.danger,
      Trend.flat => palette.muted,
    };
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Group sales', style: text.bodySmall?.copyWith(color: palette.muted)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(groupMoney(o.totals.sales, o), style: text.headlineMedium),
          ),
          const SizedBox(height: Sp.xs),
          Text(changeText(o.totals.sales, o.previous.sales), style: text.bodyMedium?.copyWith(color: changeColor)),
          const SizedBox(height: Sp.xs),
          Text(
            '${plural(o.brandCount, 'brand')}, ${plural(o.totals.orders, 'order')}',
            style: text.bodyMedium,
          ),
          if (highlights.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            for (final line in highlights)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(line, style: text.bodyMedium),
              ),
          ],
          if (o.mixedCurrency) ...[
            const SizedBox(height: Sp.md),
            const SegmentNote(mixedCurrencyNote, icon: Icons.warning_amber_rounded, warning: true),
          ],
        ],
      ),
    );
  }
}

class _BrandLine extends StatelessWidget {
  const _BrandLine({required this.brand});

  final BrandRow brand;

  @override
  Widget build(BuildContext context) {
    final text = context.textStyles;
    final palette = context.palette;
    final b = brand;
    final trend = trendOf(b.totals.sales, b.previous.sales);
    final changeColor = switch (trend) {
      Trend.good => palette.success,
      Trend.bad => palette.danger,
      Trend.flat => palette.muted,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              BrandAvatar(name: b.name, logoUrl: b.logoUrl, colorHex: b.brandColor, size: 36),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(b.name, style: text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                      '${plural(b.totals.orders, 'order')}, ${plural(b.totals.uniqueCustomers, 'guest')}',
                      style: text.bodySmall?.copyWith(color: palette.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(brandMoney(b.totals.sales, b), style: text.titleSmall),
                  Text(
                    changeText(b.totals.sales, b.previous.sales),
                    style: text.bodySmall?.copyWith(color: changeColor),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: Sp.sm),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (b.sharePct / 100).clamp(0, 1).toDouble(),
                    minHeight: 6,
                    backgroundColor: palette.line,
                    color: hexToColor(b.brandColor),
                  ),
                ),
              ),
              const SizedBox(width: Sp.sm),
              Text(sharePctText(b.sharePct), style: text.bodySmall?.copyWith(color: palette.muted)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Sales day by day for the group, with one small line per brand.
class _TrendCard extends ConsumerWidget {
  const _TrendCard({required this.query, required this.overview});

  final GroupQuery query;
  final GroupOverview overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(groupTrendProvider(query));
    return ReportCard(
      title: 'Sales by day',
      subtitle: 'Each brand is counted in its own time zone',
      child: AsyncValueView<GroupTrend>(
        value: async,
        onRetry: () => ref.invalidate(groupTrendProvider(query)),
        loading: const SkeletonBox(height: 160, radius: 12),
        data: (trend) {
          final text = context.textStyles;
          final palette = context.palette;
          if (trend.total.every((d) => d.sales <= 0)) {
            return Text('Nothing was sold in this period.', style: text.bodyMedium?.copyWith(color: palette.muted));
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BarChartView(
                bars: [
                  for (final d in trend.total)
                    ChartBar(label: trendLabel(d.key), value: d.sales, caption: trendCaption(d.key)),
                ],
                format: (v) => compactMoney(v),
                semanticsLabel: 'Group sales by day',
              ),
              if (trend.brands.length > 1) ...[
                const SizedBox(height: Sp.lg),
                for (final s in trend.brands)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Sp.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            BrandDot(s.brandColor),
                            const SizedBox(width: Sp.sm),
                            Expanded(child: Text(s.name, style: text.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis)),
                            Text(groupMoney(s.sales, overview), style: text.titleSmall),
                          ],
                        ),
                        SparkLine(
                          values: [for (final d in s.days) d.sales],
                          height: 36,
                          color: hexToColor(s.brandColor),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// The best branches of the whole group.
class _BranchesCard extends StatelessWidget {
  const _BranchesCard({required this.overview});

  final GroupOverview overview;

  @override
  Widget build(BuildContext context) {
    final names = {for (final b in overview.brands) b.businessId: b.name};
    final top = overview.branches.take(10).toList();
    return ReportCard(
      title: 'Branches',
      subtitle: overview.branches.length > top.length
          ? 'The ${top.length} best of ${overview.branches.length} branches'
          : 'Every branch of the group, ranked by sales',
      child: ShareBars(
        rows: shareRows<BranchRow>(
          top,
          label: (b) => b.name,
          amount: (b) => b.totals.sales,
          value: (b) => groupMoney(b.totals.sales, overview),
          detail: (b) => '${names[b.businessId] ?? ''}, ${plural(b.totals.orders, 'order')}',
        ),
      ),
    );
  }
}

/// The dishes that sell best across the group, by quantity or by revenue.
class _DishesCard extends ConsumerWidget {
  const _DishesCard({required this.query, required this.overview, required this.byRevenue, required this.onChanged});

  final GroupQuery query;
  final GroupOverview overview;
  final bool byRevenue;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(groupBestItemsProvider(query));
    return ReportCard(
      title: 'Best selling dishes',
      subtitle: 'Across every brand of the group',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice<bool>(
            value: byRevenue,
            onChanged: onChanged,
            options: const [
              ChoiceOption(value: false, label: 'Most sold'),
              ChoiceOption(value: true, label: 'Most revenue'),
            ],
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<GroupBestItems>(
            value: async,
            onRetry: () => ref.invalidate(groupBestItemsProvider(query)),
            loading: const SkeletonBox(height: 140, radius: 12),
            data: (items) {
              if (items.isEmpty) {
                return Text(
                  'No dishes were sold in this period.',
                  style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
                );
              }
              final list = byRevenue ? items.byRevenue : items.byQuantity;
              return ShareBars(
                rows: shareRows<GroupItem>(
                  list,
                  label: (i) => i.name,
                  amount: (i) => byRevenue ? i.revenue : i.quantity.toDouble(),
                  value: (i) => byRevenue ? groupMoney(i.revenue, overview) : '${i.quantity} sold',
                  detail: (i) => byRevenue ? '${i.brandName}, ${i.quantity} sold' : '${i.brandName}, ${groupMoney(i.revenue, overview)}',
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
