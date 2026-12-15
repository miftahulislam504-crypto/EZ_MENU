import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../growth/growth_providers.dart';
import '../reports/report_logic.dart' show periodText;
import '../reports/widgets/report_parts.dart';
import 'heatmap_screen.dart';
import 'insight_logic.dart';
import 'insight_models.dart';
import 'insight_providers.dart';
import 'menu_engineering_screen.dart';
import 'widgets/insight_widgets.dart';

/// Plain language findings for the period: what moved, what is going well, and what to do next.
class InsightsScreen extends ConsumerWidget {
  const InsightsScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(insightsProvider);
    try {
      await ref.read(insightsProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  void _open(BuildContext context, Widget screen) {
    Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(insightsProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);

    return ReportScaffold(
      title: 'Insights',
      subtitle: 'What changed, and what to do about it',
      onRefresh: () => _reload(ref),
      children: [
        AsyncValueView<InsightsData?>(
          value: async,
          onRetry: () => _reload(ref),
          loading: const SkeletonList(rows: 5),
          data: (data) {
            if (data == null) return const SizedBox.shrink();
            if (!data.enoughData) {
              return EmptyState(
                icon: Icons.insights_outlined,
                title: 'Not enough orders yet',
                message: insightsTooLittleText(data),
              );
            }
            final groups = groupInsightCards(data.cards);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${plural(data.orders, 'order')}, ${periodText(data.from, data.to)}',
                        style: context.textStyles.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        insightsSummary(data.cards),
                        style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Sp.lg),
                for (final g in groups) ...[
                  SectionTitle(g.title),
                  Padding(
                    padding: const EdgeInsets.only(bottom: Sp.md),
                    child: Text(g.subtitle, style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
                  ),
                  for (final c in g.cards) ...[
                    InsightCardTile(card: c, money: money),
                    const SizedBox(height: Sp.md),
                  ],
                  const SizedBox(height: Sp.sm),
                ],
                if (data.skipped.isNotEmpty)
                  const InsightNote('Some findings are left out because the period holds too little data for them. A longer period shows more.'),
                const SizedBox(height: Sp.lg),
                ListGroup(
                  title: 'Look closer',
                  children: [
                    ListRow(
                      title: 'Busy hours',
                      subtitle: 'When guests order, by weekday and hour',
                      leading: const IconBadge(Icons.grid_view_rounded),
                      showChevron: true,
                      onTap: () => _open(context, const HeatmapScreen()),
                    ),
                    ListRow(
                      title: 'Menu groups',
                      subtitle: 'Stars, workhorses, puzzles and low sellers',
                      leading: const IconBadge(Icons.restaurant_menu_rounded),
                      showChevron: true,
                      onTap: () => _open(context, const MenuEngineeringScreen()),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
