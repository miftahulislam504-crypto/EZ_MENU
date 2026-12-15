import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import 'segment_logic.dart';
import 'segment_models.dart';
import 'segment_providers.dart';

/// Small pieces the segment and campaign screens share.

/// The pill tone for a tone name (neutral, info, success, warning or danger).
PillTone pillToneFromName(String tone) {
  switch (tone) {
    case 'success':
      return PillTone.success;
    case 'warning':
      return PillTone.warning;
    case 'danger':
      return PillTone.danger;
    case 'info':
      return PillTone.info;
  }
  return PillTone.neutral;
}

/// The icon of a ready-made group.
IconData groupIcon(String key) {
  switch (key) {
    case 'new':
      return Icons.person_add_alt_outlined;
    case 'returning':
      return Icons.repeat_rounded;
    case 'loyal':
    case 'champions':
      return Icons.workspace_premium_outlined;
    case 'big_spenders':
      return Icons.payments_outlined;
    case 'at_risk':
      return Icons.trending_down_rounded;
    case 'lapsed':
    case 'lost':
      return Icons.person_off_outlined;
    case 'birthday_month':
      return Icons.cake_outlined;
    case 'never_ordered':
      return Icons.hourglass_empty_rounded;
    case 'detractors':
      return Icons.sentiment_dissatisfied_outlined;
    case 'potential_loyalists':
      return Icons.trending_up_rounded;
    case 'hibernating':
      return Icons.bedtime_outlined;
  }
  return Icons.groups_outlined;
}

/// A short note inside a form or a card.
class SegmentNote extends StatelessWidget {
  const SegmentNote(this.text, {super.key, this.icon = Icons.info_outline_rounded, this.warning = false});

  final String text;
  final IconData icon;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = warning ? palette.warning : palette.muted;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: Sp.sm),
        Expanded(child: Text(text, style: context.textStyles.bodySmall?.copyWith(color: color))),
      ],
    );
  }
}

/// A figure with a small label, for the cards on top of the screens.
class SegmentFigure extends StatelessWidget {
  const SegmentFigure({super.key, required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: context.textStyles.headlineSmall),
        const SizedBox(height: 2),
        Text(label, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
      ],
    );
  }
}

/// The customers of an audience, in a sheet. Phone numbers come masked from the database
/// unless the person may contact customers.
Future<void> showSegmentMembersSheet(
  BuildContext context, {
  required String title,
  required SegmentRules rules,
  required String? presetKey,
}) {
  return showAppSheet<void>(
    context,
    title: title,
    builder: (_) => _MembersBody(audience: (rules, presetKey)),
  );
}

class _MembersBody extends ConsumerWidget {
  const _MembersBody({required this.audience});

  final AudienceKey audience;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final async = ref.watch(segmentMembersProvider(audience));
    return async.when(
      loading: () => const Padding(padding: EdgeInsets.all(Sp.xl), child: SkeletonBox(height: 160)),
      error: (error, _) => Padding(
        padding: const EdgeInsets.all(Sp.lg),
        child: ErrorState(message: friendlyError(error), onRetry: () => ref.invalidate(segmentMembersProvider(audience))),
      ),
      data: (page) {
        if (page == null || page.members.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(Sp.lg),
            child: EmptyState(
              icon: Icons.groups_outlined,
              title: 'Nobody here yet',
              message: 'Customers show up as soon as they match.',
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (page.total > page.members.length)
                Padding(
                  padding: const EdgeInsets.only(bottom: Sp.sm),
                  child: Text(
                    'Showing the first ${page.members.length} of ${page.total} customers.',
                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                  ),
                ),
              ListGroup(
                children: [
                  for (final m in page.members)
                    ListRow(
                      title: memberName(m.name),
                      subtitle: [if (m.phone != null) m.phone!, memberOrdersText(m)].join('. '),
                      trailing: StatusPill(m.consent ? 'Offers on' : 'No offers', tone: m.consent ? PillTone.success : PillTone.neutral),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
