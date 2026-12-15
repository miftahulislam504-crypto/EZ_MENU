import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../growth/growth_providers.dart';
import '../reports/widgets/report_charts.dart';
import '../reports/widgets/report_parts.dart';
import 'insight_logic.dart';
import 'insight_models.dart';
import 'insight_providers.dart';
import 'widgets/insight_widgets.dart';

/// How many dishes the list shows before it says there are more.
const int _listCap = 50;

PillTone _tone(DishGroup g) => switch (g) {
      DishGroup.star => PillTone.success,
      DishGroup.workhorse => PillTone.info,
      DishGroup.puzzle => PillTone.warning,
      DishGroup.dog => PillTone.neutral,
    };

/// Which dishes to promote, rework or drop: every dish sold is placed in a group by how often it sells
/// and its price. A second tab shows which options and add-ons guests choose.
class MenuEngineeringScreen extends ConsumerStatefulWidget {
  const MenuEngineeringScreen({super.key});

  @override
  ConsumerState<MenuEngineeringScreen> createState() => _MenuEngineeringScreenState();
}

class _MenuEngineeringScreenState extends ConsumerState<MenuEngineeringScreen> {
  int _tab = 0;
  DishGroup? _group;

  Future<void> _reload() async {
    if (_tab == 0) {
      ref.invalidate(menuEngineeringProvider);
      try {
        await ref.read(menuEngineeringProvider.future);
      } catch (_) {
        // The view shows the error.
      }
    } else {
      ref.invalidate(variantPopularityProvider);
      try {
        await ref.read(variantPopularityProvider.future);
      } catch (_) {
        // The view shows the error.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ReportScaffold(
      title: 'Menu groups',
      subtitle: 'Which dishes to promote, rework or drop',
      onRefresh: _reload,
      header: [
        SegmentedChoice<int>(
          value: _tab,
          onChanged: (v) => setState(() => _tab = v),
          options: const [
            ChoiceOption(value: 0, label: 'Dishes'),
            ChoiceOption(value: 1, label: 'Options and add-ons'),
          ],
        ),
      ],
      children: [
        if (_tab == 0)
          _DishesView(group: _group, onGroup: (g) => setState(() => _group = g), onRetry: _reload)
        else
          _OptionsView(onRetry: _reload),
      ],
    );
  }
}

class _DishesView extends ConsumerWidget {
  const _DishesView({required this.group, required this.onGroup, required this.onRetry});

  final DishGroup? group;
  final ValueChanged<DishGroup?> onGroup;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(menuEngineeringProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final text = context.textStyles;
    final palette = context.palette;

    return AsyncValueView<MenuEngineering?>(
      value: async,
      onRetry: onRetry,
      loading: const SkeletonList(rows: 6),
      data: (m) {
        if (m == null) return const SizedBox.shrink();
        if (!m.enoughData) {
          return EmptyState(
            icon: Icons.restaurant_menu_rounded,
            title: 'Not enough dishes sold',
            message: engineeringTooLittleText(m),
          );
        }
        final s = m.summary;
        final shown = dishesInGroup(m.items, group);
        Widget tile(DishGroup g, int count) => _GroupTile(
              group: g,
              count: count,
              selected: group == g,
              onTap: () => onGroup(group == g ? null : g),
            );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GlassPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${plural(s.dishes, 'dish', 'dishes')} sold', style: text.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    '${plural(s.units, 'unit')} and ${money(s.revenue)}. The average price is ${money(s.averagePrice)}.',
                    style: text.bodySmall?.copyWith(color: palette.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Sp.lg),
            Row(
              children: [
                Expanded(child: tile(DishGroup.star, s.star)),
                const SizedBox(width: Sp.md),
                Expanded(child: tile(DishGroup.workhorse, s.workhorse)),
              ],
            ),
            const SizedBox(height: Sp.md),
            Row(
              children: [
                Expanded(child: tile(DishGroup.puzzle, s.puzzle)),
                const SizedBox(width: Sp.md),
                Expanded(child: tile(DishGroup.dog, s.dog)),
              ],
            ),
            const SizedBox(height: Sp.md),
            InsightNote('${popularityRuleText(s)} Tap a group to filter the list. $engineeringCaveat'),
            const SizedBox(height: Sp.lg),
            if (group != null) ...[
              ReportCard(
                title: dishGroupPlural(group!),
                subtitle: dishGroupMeaning(group!),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lightbulb_outline_rounded, size: 18, color: palette.accent),
                    const SizedBox(width: Sp.sm),
                    Expanded(child: Text(dishGroupAdvice(group!), style: text.bodySmall)),
                  ],
                ),
              ),
              const SizedBox(height: Sp.lg),
            ],
            ListGroup(
              title: group == null ? 'All dishes' : dishGroupPlural(group!),
              children: [
                if (shown.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(Sp.lg),
                    child: InsightNote('No dishes in this group for the period.'),
                  ),
                for (final i in shown.take(_listCap))
                  ListRow(
                    title: i.name,
                    subtitle: '${i.category}, ${plural(i.units, 'unit')}, ${percentValueText(i.unitsShare)} of units',
                    dense: true,
                    trailing: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(money(i.revenue), style: text.titleSmall),
                        const SizedBox(height: 2),
                        StatusPill(dishGroupLabel(i.group), tone: _tone(i.group)),
                      ],
                    ),
                  ),
              ],
            ),
            if (shown.length > _listCap)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.lg),
                child: InsightNote('Showing the first $_listCap of ${shown.length} dishes, best revenue first.'),
              ),
            if (m.unsoldCount > 0)
              ListGroup(
                title: 'Not sold in this period',
                children: [
                  Padding(
                    padding: const EdgeInsets.all(Sp.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${plural(m.unsoldCount, 'active dish', 'active dishes')} had no orders. Promote them, put them in a combo or hide them.',
                          style: text.bodyMedium,
                        ),
                        const SizedBox(height: Sp.md),
                        Wrap(
                          spacing: Sp.sm,
                          runSpacing: Sp.sm,
                          children: [for (final d in m.unsold) StatusPill(d.name)],
                        ),
                        if (m.unsoldCount > m.unsold.length) ...[
                          const SizedBox(height: Sp.sm),
                          Text(
                            'and ${m.unsoldCount - m.unsold.length} more',
                            style: text.bodySmall?.copyWith(color: palette.muted),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.group, required this.count, required this.selected, required this.onTap});

  final DishGroup group;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = context.colors;
    final text = context.textStyles;
    return Semantics(
      button: true,
      selected: selected,
      label: '${dishGroupPlural(group)}, $count',
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.panel),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(Sp.lg),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : scheme.surface,
            borderRadius: BorderRadius.circular(Rad.panel),
            border: Border.all(color: selected ? scheme.primary : palette.line, width: selected ? 1.5 : 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$count', style: text.headlineSmall),
              const SizedBox(height: 2),
              Text(dishGroupPlural(group), style: text.titleSmall),
              const SizedBox(height: 2),
              Text(
                dishGroupMeaning(group),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: palette.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionsView extends ConsumerWidget {
  const _OptionsView({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(variantPopularityProvider);
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final text = context.textStyles;
    final palette = context.palette;

    return AsyncValueView<VariantPopularity?>(
      value: async,
      onRetry: onRetry,
      loading: const SkeletonList(rows: 5),
      data: (v) {
        if (v == null) return const SizedBox.shrink();
        if (v.groups.isEmpty) {
          return const EmptyState(
            icon: Icons.tune_rounded,
            title: 'No options chosen yet',
            message: 'When guests pick sizes, spice levels or add-ons, you see which ones are chosen most.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GlassPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${plural(v.totalChoices, 'option choice')} in the period', style: text.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Shown for the ${plural(v.groups.length, 'option group')} chosen most.',
                    style: text.bodySmall?.copyWith(color: palette.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Sp.lg),
            for (final g in v.groups) ...[
              ReportCard(
                title: variantGroupTitle(g),
                subtitle: plural(g.totalChosen, 'choice'),
                child: ShareBars(
                  rows: shareRows<VariantOption>(
                    g.options,
                    label: (o) => o.name,
                    amount: (o) => o.chosen.toDouble(),
                    value: (o) => '${o.chosen} sold',
                    detail: (o) => '${percentValueText(o.sharePct)} of choices${o.extraRevenue > 0 ? ', added ${money(o.extraRevenue)}' : ''}',
                  ),
                ),
              ),
              const SizedBox(height: Sp.lg),
            ],
            const InsightNote('Added revenue counts only options that add to the price. Options that replace the dish price are not counted.'),
          ],
        );
      },
    );
  }
}
