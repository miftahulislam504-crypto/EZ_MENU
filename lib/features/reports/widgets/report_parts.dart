import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logic/access.dart';
import '../../../core/session/session_providers.dart';
import '../../../core/widgets/widgets.dart';
import '../../growth/growth_format.dart';
import '../report_logic.dart';
import '../reports_repository.dart';

/// The period chips and the branch choice shared by every report.
class ReportFilterBar extends ConsumerWidget {
  const ReportFilterBar({super.key, this.showRange = true, this.showBranch = true});

  final bool showRange;
  final bool showBranch;

  Future<void> _pickDates(BuildContext context, WidgetRef ref) async {
    final f = ref.read(reportFilterProvider);
    final now = DateTime.now();
    final current = f.period;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
      initialDateRange: DateTimeRange(
        start: current.from,
        end: current.to.subtract(const Duration(days: 1)).isAfter(now) ? now : current.to.subtract(const Duration(days: 1)),
      ),
    );
    if (picked != null) ref.read(reportFilterProvider.notifier).setCustom(picked.start, picked.end);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(reportFilterProvider);
    final branches = ref.watch(accessibleBranchesProvider).valueOrNull ?? const [];
    final palette = context.palette;
    final text = context.textStyles;
    final p = filter.period;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showRange) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final r in ReportRange.values)
                  Padding(
                    padding: const EdgeInsets.only(right: Sp.sm),
                    child: ChoiceChip(
                      label: Text(reportRangeLabel(r)),
                      selected: filter.range == r,
                      onSelected: (_) {
                        if (r == ReportRange.custom) {
                          _pickDates(context, ref);
                        } else {
                          ref.read(reportFilterProvider.notifier).setRange(r);
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Sp.sm),
          Text(periodText(p.from, p.to), style: text.bodySmall?.copyWith(color: palette.muted)),
        ],
        if (showBranch && branches.length > 1) ...[
          const SizedBox(height: Sp.md),
          SelectField<String>(
            label: 'Branch',
            value: filter.branchId ?? '',
            options: [
              const SelectOption(value: '', label: 'All branches'),
              for (final b in branches) SelectOption(value: b.id, label: b.name),
            ],
            onChanged: (v) => ref.read(reportFilterProvider.notifier).setBranch(v == null || v.isEmpty ? null : v),
          ),
        ],
      ],
    );
  }
}

/// A headline figure with how it moved against the period before.
class KpiCard extends StatelessWidget {
  const KpiCard({super.key, required this.label, required this.value, this.note, this.trend = Trend.flat});

  final String label;
  final String value;
  final String? note;
  final Trend trend;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    final noteColor = switch (trend) {
      Trend.good => palette.success,
      Trend.bad => palette.danger,
      Trend.flat => palette.muted,
    };
    final icon = switch (trend) {
      Trend.good => Icons.trending_up_rounded,
      Trend.bad => Icons.trending_down_rounded,
      Trend.flat => Icons.trending_flat_rounded,
    };
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: text.bodySmall?.copyWith(color: palette.muted)),
          const SizedBox(height: Sp.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: text.headlineSmall),
          ),
          if (note != null) ...[
            const SizedBox(height: Sp.xs),
            Row(
              children: [
                Icon(icon, size: 16, color: noteColor),
                const SizedBox(width: 4),
                Expanded(child: Text(note!, style: text.bodySmall?.copyWith(color: noteColor), maxLines: 2, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Lays cards out two by two on a phone and more on a wide screen.
class KpiGrid extends StatelessWidget {
  const KpiGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 720 ? 3 : 2;
        const gap = Sp.md;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final c in children) SizedBox(width: width, child: c)],
        );
      },
    );
  }
}

/// A titled block of a report.
class ReportCard extends StatelessWidget {
  const ReportCard({super.key, required this.title, required this.child, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: text.titleMedium),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle!, style: text.bodySmall?.copyWith(color: palette.muted)),
          ],
          const SizedBox(height: Sp.md),
          child,
        ],
      ),
    );
  }
}

/// A label and a figure on one line.
class FigureRow extends StatelessWidget {
  const FigureRow(this.label, this.value, {super.key, this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final text = context.textStyles;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.bodyMedium)),
          Text(value, style: bold ? text.titleSmall : text.bodyMedium),
        ],
      ),
    );
  }
}

/// Title text for a count: "3 orders".
String ordersText(int n) => plural(n, 'order');

/// The page every report screen sits in: the permission check, the period and
/// branch bar, pull to refresh and an optional download button.
class ReportScaffold extends ConsumerWidget {
  const ReportScaffold({
    super.key,
    required this.title,
    required this.children,
    required this.onRefresh,
    this.subtitle,
    this.onExport,
    this.showRange = true,
    this.showBranch = true,
    this.header = const [],
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final Future<void> Function() onRefresh;
  final VoidCallback? onExport;
  final bool showRange;
  final bool showBranch;

  /// Extra controls between the filter bar and the content.
  final List<Widget> header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canView = ref.watch(accessProfileProvider).has(Perm.reportsView);
    if (!canView) {
      return AppPage(
        title: title,
        body: const EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot see reports',
          message: 'Ask the owner to give you the reports permission.',
        ),
      );
    }
    return AppPage(
      title: title,
      subtitle: subtitle,
      onRefresh: onRefresh,
      maxWidth: 1000,
      actions: [
        if (onExport != null)
          IconButton(tooltip: 'Download as CSV', icon: const Icon(Icons.download_rounded), onPressed: onExport),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReportFilterBar(showRange: showRange, showBranch: showBranch),
          for (final h in header) ...[const SizedBox(height: Sp.md), h],
          const SizedBox(height: Sp.lg),
          for (final c in children) ...[c, const SizedBox(height: Sp.lg)],
        ],
      ),
    );
  }
}
