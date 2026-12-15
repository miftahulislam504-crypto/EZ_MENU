import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logic/access.dart';
import '../../../core/logic/money.dart';
import '../../../core/session/session_providers.dart';
import '../../../core/widgets/widgets.dart';
import '../../growth/growth_format.dart' show plural;
import '../../growth/growth_providers.dart';
import '../../reports/report_logic.dart' show hourLabel;
import '../insight_logic.dart';
import '../insight_models.dart';
import '../insight_providers.dart';

/// The icon of an insight card, by its key.
IconData insightIcon(String key) {
  switch (key) {
    case 'sales_change':
      return Icons.payments_outlined;
    case 'orders_change':
      return Icons.receipt_long_outlined;
    case 'average_order':
      return Icons.shopping_basket_outlined;
    case 'best_day':
      return Icons.calendar_today_outlined;
    case 'best_hour':
      return Icons.schedule_rounded;
    case 'dish_rising':
      return Icons.trending_up_rounded;
    case 'dish_falling':
      return Icons.trending_down_rounded;
    case 'slow_dishes':
      return Icons.hourglass_empty_rounded;
    case 'cancellations':
      return Icons.cancel_outlined;
    case 'slow_preparation':
      return Icons.timer_outlined;
    case 'unpaid_orders':
      return Icons.account_balance_wallet_outlined;
    case 'discount_share':
      return Icons.local_offer_outlined;
    case 'customer_mix':
      return Icons.groups_outlined;
    case 'peak_load':
      return Icons.bolt_outlined;
    case 'soldout_top_sellers':
      return Icons.remove_shopping_cart_outlined;
    case 'rating_change':
      return Icons.star_outline_rounded;
  }
  return Icons.lightbulb_outline_rounded;
}

String _severityWord(InsightSeverity s) => switch (s) {
      InsightSeverity.warning => 'Needs attention',
      InsightSeverity.good => 'Going well',
      InsightSeverity.info => 'Good to know',
    };

/// One finding: what happened, the number behind it, and what to do about it.
class InsightCardTile extends StatelessWidget {
  const InsightCardTile({super.key, required this.card, required this.money, this.compact = false});

  final InsightCard card;

  /// Formats an amount in the business currency.
  final String Function(num) money;

  /// Title and number only, for the short list on the dashboard.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    final (Color fg, Color bg) = switch (card.severity) {
      InsightSeverity.warning => (palette.warning, palette.warningSoft),
      InsightSeverity.good => (palette.success, palette.successSoft),
      InsightSeverity.info => (context.colors.onPrimaryContainer, context.colors.primaryContainer),
    };
    final value = insightValueText(card, money);
    final change = insightChangeText(card);
    final hint = card.actionHint;

    return Semantics(
      container: true,
      label: '${_severityWord(card.severity)}: ${card.title}',
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(compact ? Sp.md : Sp.lg),
        decoration: BoxDecoration(
          color: context.colors.surface,
          borderRadius: BorderRadius.circular(Rad.panel),
          border: Border.all(color: palette.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
              child: Icon(insightIcon(card.key), size: 20, color: fg),
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(card.title, style: text.titleSmall),
                  if (!compact && card.detail.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(card.detail, style: text.bodyMedium?.copyWith(color: palette.muted)),
                  ],
                  if (value != null || change != null) ...[
                    const SizedBox(height: Sp.sm),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: Sp.sm,
                      children: [
                        if (value != null) Text(value, style: text.titleMedium),
                        if (change != null) Text(change, style: text.bodySmall?.copyWith(color: fg)),
                      ],
                    ),
                  ],
                  if (!compact && hint != null && hint.isNotEmpty) ...[
                    const SizedBox(height: Sp.md),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(Sp.md),
                      decoration: BoxDecoration(
                        color: palette.paper,
                        borderRadius: BorderRadius.circular(Rad.control),
                        border: Border.all(color: palette.line),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.lightbulb_outline_rounded, size: 18, color: palette.accent),
                          const SizedBox(width: Sp.sm),
                          Expanded(child: Text(hint, style: text.bodySmall)),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A short list of the most important findings, for the dashboard or the reports hub. It follows the
/// period and branch of the report filter. It shows a placeholder while it loads and hides itself when the
/// person cannot see reports, when the request fails and when the period holds too little data.
class InsightsStrip extends ConsumerWidget {
  const InsightsStrip({super.key, this.onOpenAll, this.count = 3});

  /// Opens the full Insights screen.
  final VoidCallback? onOpenAll;

  /// How many cards to show.
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(accessProfileProvider).has(Perm.reportsView)) return const SizedBox.shrink();
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final async = ref.watch(insightsProvider);
    return async.when(
      skipLoadingOnReload: true,
      loading: () => const SkeletonBox(height: 96, radius: 16),
      error: (_, __) => const SizedBox.shrink(),
      data: (data) {
        if (data == null || !data.enoughData) return const SizedBox.shrink();
        final cards = topInsightCards(data.cards, count: count);
        if (cards.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionTitle(
              'Insights',
              trailing: onOpenAll == null ? null : TextButton(onPressed: onOpenAll, child: const Text('See all')),
            ),
            for (final c in cards) ...[
              InsightCardTile(card: c, money: money, compact: true),
              const SizedBox(height: Sp.sm),
            ],
          ],
        );
      },
    );
  }
}

/// A colour for a heatmap level: 0 is an empty cell, 4 is the busiest.
Color heatColor(BuildContext context, int level) {
  final palette = context.palette;
  if (level <= 0) return context.colors.surfaceContainerHigh;
  const alphas = [0.0, 0.22, 0.42, 0.68, 0.95];
  return palette.success.withValues(alpha: alphas[level.clamp(1, 4)]);
}

const List<String> _dayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Weekdays across, hours down. Tap a cell for its figures.
class HeatmapGrid extends StatefulWidget {
  const HeatmapGrid({super.key, required this.map, required this.metric, required this.money});

  final SalesHeatmap map;
  final HeatMetric metric;
  final String Function(num) money;

  @override
  State<HeatmapGrid> createState() => _HeatmapGridState();
}

class _HeatmapGridState extends State<HeatmapGrid> {
  HeatmapCell? _selected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    final map = widget.map;
    final metric = widget.metric;
    final max = heatMax(map, metric);
    final range = activeHourRange(map);
    final selected = _selected;

    String caption() {
      if (selected == null) return 'Tap a square for the figures';
      return '${slotLabel(selected.weekday, selected.hour)}: ${plural(selected.orders, 'order')}, ${widget.money(selected.sales)}';
    }

    return Semantics(
      label: 'Heatmap of orders by weekday and hour',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(caption(), style: text.bodySmall?.copyWith(color: palette.muted)),
          const SizedBox(height: Sp.sm),
          Row(
            children: [
              const SizedBox(width: 44),
              for (final d in _dayShort)
                Expanded(
                  child: Center(child: Text(d, style: text.bodySmall?.copyWith(color: palette.muted))),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (var h = range.first; h <= range.last; h++)
            Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text(hourLabel(h), style: text.bodySmall?.copyWith(color: palette.muted)),
                ),
                for (var d = 1; d <= 7; d++) _cell(context, map.cellAt(d, h), max),
              ],
            ),
          const SizedBox(height: Sp.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text('Fewer', style: text.bodySmall?.copyWith(color: palette.muted)),
              const SizedBox(width: Sp.sm),
              for (var level = 0; level <= 4; level++)
                Container(
                  width: 18,
                  height: 12,
                  margin: const EdgeInsets.only(right: 3),
                  decoration: BoxDecoration(color: heatColor(context, level), borderRadius: BorderRadius.circular(3)),
                ),
              const SizedBox(width: 3),
              Text('More', style: text.bodySmall?.copyWith(color: palette.muted)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, HeatmapCell cell, double max) {
    final level = heatLevel(heatValue(cell, widget.metric), max);
    final isSelected = _selected != null && _selected!.weekday == cell.weekday && _selected!.hour == cell.hour;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selected = cell),
        child: Container(
          height: 24,
          margin: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(
            color: heatColor(context, level),
            borderRadius: BorderRadius.circular(5),
            border: isSelected ? Border.all(color: context.colors.onSurface, width: 1.5) : null,
          ),
        ),
      ),
    );
  }
}

/// A line of small explanatory text with an icon.
class InsightNote extends StatelessWidget {
  const InsightNote(this.text, {super.key, this.icon = Icons.info_outline_rounded});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: palette.muted),
        const SizedBox(width: Sp.sm),
        Expanded(child: Text(text, style: context.textStyles.bodySmall?.copyWith(color: palette.muted))),
      ],
    );
  }
}
