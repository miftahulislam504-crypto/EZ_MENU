import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/widgets/widgets.dart';
import '../order_settings/widgets/settings_fields.dart' show SettingsLocked;
import '../ordering/order_labels.dart';
import '../orders/order_board_controller.dart';
import 'staff_logic.dart';
import 'staff_models.dart';
import 'staff_providers.dart';
import 'team.dart';

/// What people did lately: changes to the team and settings, and what staff did
/// to orders. Newest first, for the last day, week or month.
class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const title = 'Activity log';
    final permissions = ref.watch(orderPermissionsProvider);
    if (!permissions.known) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!(permissions.canManageStaff || permissions.canViewReports)) {
      return const SettingsLocked(
        title: title,
        heading: 'Only managers can open the activity log',
        message: 'Ask the owner or an admin who did what.',
      );
    }
    final filter = ref.watch(activityFilterProvider);
    final async = ref.watch(activityProvider);
    final team = ref.watch(teamProvider).valueOrNull ?? const <TeamMember>[];
    final notifier = ref.read(activityFilterProvider.notifier);

    return AppPage(
      title: title,
      subtitle: 'Who did what',
      onRefresh: () async {
        ref.invalidate(activityProvider);
        try {
          await ref.read(activityProvider.future);
        } catch (_) {
          // The view shows the error.
        }
      },
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedChoice<int>(
            value: filter.days,
            onChanged: (days) => notifier.set(filter.copyWith(days: days)),
            options: const [
              ChoiceOption(value: 1, label: 'Today'),
              ChoiceOption(value: 7, label: '7 days'),
              ChoiceOption(value: 30, label: '30 days'),
            ],
          ),
          const SizedBox(height: Sp.md),
          SelectField<String?>(
            label: 'Person',
            value: filter.actorId,
            options: [
              const SelectOption<String?>(value: null, label: 'Everyone'),
              for (final m in team) SelectOption<String?>(value: m.userId, label: m.name),
            ],
            onChanged: (id) => notifier.set(filter.copyWith(actorId: id, clearActor: id == null)),
          ),
          const SizedBox(height: Sp.lg),
          AsyncValueView<List<ActivityRow>>(
            value: async,
            onRetry: () => ref.invalidate(activityProvider),
            loading: const Padding(padding: EdgeInsets.only(top: Sp.xxl), child: LoadingView()),
            data: (rows) {
              if (rows.isEmpty) {
                return const SizedBox(
                  height: 320,
                  child: EmptyState(
                    icon: Icons.history_rounded,
                    title: 'Nothing in this period',
                    message: 'Team changes and what staff do to orders will be listed here.',
                  ),
                );
              }
              final days = groupActivityByDay(rows);
              final now = DateTime.now();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in days.entries) ...[
                    SectionTitle(_dayText(entry.key, now)),
                    ListGroup(
                      children: [
                        for (final row in entry.value) _ActivityTile(row: row),
                      ],
                    ),
                    const SizedBox(height: Sp.lg),
                  ],
                  if (rows.length >= 100)
                    Text(
                      'Showing the newest 100 lines. Pick a person or a shorter period to see fewer.',
                      style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  static String _dayText(DateTime day, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return formatDay(day);
  }
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({required this.row});

  final ActivityRow row;

  @override
  Widget build(BuildContext context) {
    final kind = activityKind(row);
    final icon = switch (kind) {
      ActivityKind.order => Icons.receipt_long_outlined,
      ActivityKind.team => Icons.groups_2_outlined,
      ActivityKind.other => Icons.bolt_outlined,
    };
    final who = row.actorName ?? 'Someone';
    return ListRow(
      leading: IconBadge(icon),
      title: activityTitle(row),
      subtitle: [
        who,
        if (row.orderNo != null) 'Order ${row.orderNo}',
        formatClock(row.at),
      ].join(', '),
      showChevron: row.orderId != null,
      onTap: row.orderId == null ? null : () => context.push(AppRoutes.orderDetail(row.orderId!)),
    );
  }
}
