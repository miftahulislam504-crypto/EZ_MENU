import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/models.dart';
import '../../core/session/session_providers.dart';
import '../../core/widgets/widgets.dart';
import '../loyalty/loyalty_models.dart';
import '../loyalty/loyalty_repository.dart';
import 'segment_edit_screen.dart';
import 'segment_logic.dart';
import 'segment_models.dart';
import 'segment_providers.dart';
import 'segment_widgets.dart';

/// Customer segments: the ready-made groups and RFM groups with their sizes, and the
/// segments the restaurant saved to send offers to.
class SegmentsScreen extends ConsumerStatefulWidget {
  const SegmentsScreen({super.key});

  @override
  ConsumerState<SegmentsScreen> createState() => _SegmentsScreenState();
}

class _SegmentsScreenState extends ConsumerState<SegmentsScreen> {
  Future<void> _reload() async {
    ref.invalidate(segmentOverviewProvider);
    ref.invalidate(segmentListProvider);
    try {
      await Future.wait([
        ref.read(segmentOverviewProvider.future),
        ref.read(segmentListProvider.future),
      ]);
    } catch (_) {
      // The views show the error.
    }
  }

  Future<void> _edit({String? segmentId, String? presetKey}) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SegmentEditScreen(segmentId: segmentId, initialPreset: presetKey),
      ),
    );
    if (changed == true) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    if (!access.has(Perm.discountApprove)) {
      return const AppPage(
        title: 'Customer segments',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot work with customer segments',
          message: 'Ask the owner to give you the permission to approve discounts.',
        ),
      );
    }
    final overview = ref.watch(segmentOverviewProvider);
    final list = ref.watch(segmentListProvider);
    final tiers = ref.watch(growthConfigProvider).valueOrNull?.tiers ?? const <LoyaltyTier>[];
    final branches = ref.watch(branchesProvider).valueOrNull ?? const <Branch>[];
    final tierNames = <String, String>{for (final t in tiers) if (t.id != null) t.id!: t.name};
    final branchNames = {for (final b in branches) b.id: b.name};

    return AppPage(
      title: 'Customer segments',
      subtitle: 'Group customers by what they order, and send each group the right offer',
      onRefresh: _reload,
      actions: [
        IconButton(
          tooltip: 'New segment',
          icon: const Icon(Icons.add_rounded),
          onPressed: () => _edit(),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AsyncValueView<SegmentOverview?>(
            value: overview,
            onRetry: _reload,
            loading: const SkeletonBox(height: 96, radius: 16),
            data: (data) => data == null ? const SizedBox.shrink() : _OverviewCard(overview: data),
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<SegmentList?>(
            value: list,
            onRetry: _reload,
            loading: const SkeletonBox(height: 120, radius: 16),
            data: (data) {
              final segments = data?.segments ?? const <Segment>[];
              return ListGroup(
                title: 'Your segments',
                trailing: TextButton.icon(
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('New segment'),
                ),
                children: [
                  if (segments.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(Sp.lg),
                      child: SegmentNote('You have not saved a segment yet. Start from a group below, or add your own rules.'),
                    ),
                  for (final s in segments)
                    ListRow(
                      leading: const IconBadge(Icons.filter_alt_outlined),
                      title: s.name,
                      subtitle: '${segmentSummary(s, tierNames: tierNames, branchNames: branchNames)}\n${audienceText(s.members, s.consented)}',
                      trailing: s.isActive ? null : const StatusPill('Off'),
                      showChevron: s.isActive,
                      onTap: () => _edit(segmentId: s.id),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<SegmentOverview?>(
            value: overview,
            onRetry: _reload,
            loading: const SizedBox.shrink(),
            data: (data) {
              if (data == null) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _GroupList(
                    title: 'Ready-made groups',
                    groups: presetGroups,
                    counts: data.presets,
                    onOpen: _openGroup,
                    onSave: (g) => _edit(presetKey: g.presetKey),
                  ),
                  const SizedBox(height: Sp.lg),
                  _GroupList(
                    title: 'RFM groups',
                    note: 'RFM scores each customer on how recently, how often and how much they order.',
                    groups: rfmGroups,
                    counts: data.rfm,
                    onOpen: _openGroup,
                    onSave: (g) => _edit(presetKey: g.presetKey),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  void _openGroup(CustomerGroup group) {
    showSegmentMembersSheet(context, title: group.label, rules: const SegmentRules(), presetKey: group.presetKey);
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.overview});

  final SegmentOverview overview;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final share = consentPercent(overview.total, overview.consented);
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: Sp.xl,
            runSpacing: Sp.md,
            children: [
              SegmentFigure(value: '${overview.total}', label: 'Customers'),
              SegmentFigure(value: '${overview.withOrders}', label: 'Have ordered'),
              SegmentFigure(value: '${overview.consented}', label: 'Can receive offers'),
            ],
          ),
          const SizedBox(height: Sp.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: share / 100, minHeight: 6),
          ),
          const SizedBox(height: Sp.xs),
          Text(
            overview.total == 0
                ? 'Customers appear here after their first order.'
                : '$share% of customers agreed to receive offers. Only they are ever messaged.',
            style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
          ),
        ],
      ),
    );
  }
}

class _GroupList extends StatelessWidget {
  const _GroupList({
    required this.title,
    required this.groups,
    required this.counts,
    required this.onOpen,
    required this.onSave,
    this.note,
  });

  final String title;
  final String? note;
  final List<CustomerGroup> groups;
  final List<GroupCount> counts;
  final void Function(CustomerGroup group) onOpen;
  final void Function(CustomerGroup group) onSave;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    GroupCount? countOf(CustomerGroup g) {
      for (final c in counts) {
        if (c.key == g.key) return c;
      }
      return null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListGroup(
          title: title,
          children: [
            for (final g in groups)
              ListRow(
                leading: IconBadge(groupIcon(g.key)),
                title: g.label,
                subtitle: '${g.description}\n${audienceText(countOf(g)?.count ?? 0, countOf(g)?.consented ?? 0)}',
                trailing: IconButton(
                  tooltip: 'Save as a segment',
                  icon: const Icon(Icons.bookmark_add_outlined),
                  onPressed: () => onSave(g),
                ),
                onTap: () => onOpen(g),
              ),
          ],
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: Sp.xs, left: 2),
            child: Text(note!, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
          ),
      ],
    );
  }
}
