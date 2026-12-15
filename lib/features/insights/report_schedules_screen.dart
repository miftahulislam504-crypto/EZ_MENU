import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import 'insight_logic.dart';
import 'insight_models.dart';
import 'insight_providers.dart';
import 'insight_repository.dart';
import 'report_schedule_edit_screen.dart';
import 'widgets/insight_widgets.dart';

/// Reports that are emailed on a schedule: daily, weekly or monthly, to up to five people.
class ReportSchedulesScreen extends ConsumerStatefulWidget {
  const ReportSchedulesScreen({super.key});

  @override
  ConsumerState<ReportSchedulesScreen> createState() => _ReportSchedulesScreenState();
}

class _ReportSchedulesScreenState extends ConsumerState<ReportSchedulesScreen> {
  Future<void> _reload() async {
    ref.invalidate(reportSchedulesProvider);
    try {
      await ref.read(reportSchedulesProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _edit(ReportSchedule? schedule) async {
    if (schedule == null) {
      final count = ref.read(reportSchedulesProvider).valueOrNull?.length ?? 0;
      if (count >= maxSchedulesPerBusiness) {
        showToast(context, 'A business can have up to $maxSchedulesPerBusiness report schedules.', isError: true);
        return;
      }
    }
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => ReportScheduleEditScreen(schedule: schedule)),
    );
    if (changed == true) await _reload();
  }

  Future<void> _toggle(ReportSchedule s, bool active) async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final ok = await runWithToast(
      context,
      () async {
        await ref.read(insightRepositoryProvider).setScheduleActive(businessId, s.id, active);
      },
      onError: friendlyError,
      successMessage: active ? 'Schedule turned on.' : 'Schedule paused.',
    );
    if (ok) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    if (!access.has(Perm.reportsView)) {
      return const AppPage(
        title: 'Scheduled reports',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot see reports',
          message: 'Ask the owner to give you the reports permission.',
        ),
      );
    }
    final async = ref.watch(reportSchedulesProvider);
    return AppPage(
      title: 'Scheduled reports',
      subtitle: 'Email a summary of your numbers on a schedule',
      onRefresh: _reload,
      actions: [
        IconButton(tooltip: 'New schedule', icon: const Icon(Icons.add_rounded), onPressed: () => _edit(null)),
      ],
      body: AsyncValueView<List<ReportSchedule>?>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonList(rows: 3),
        data: (list) {
          final schedules = list ?? const <ReportSchedule>[];
          if (schedules.isEmpty) {
            return EmptyState(
              icon: Icons.mark_email_unread_outlined,
              title: 'No scheduled reports',
              message: 'Choose what to include and who gets it. The report is emailed by itself, so you do not have to open the app.',
              actionLabel: 'New schedule',
              onAction: () => _edit(null),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const InsightNote('Times use your business time zone. If the app was closed at the time, the report is still sent once.'),
              const SizedBox(height: Sp.lg),
              ListGroup(
                children: [
                  for (final s in schedules)
                    ListRow(
                      title: s.name,
                      subtitle: '${scheduleTiming(s)}\n${s.branchLabel}: ${scheduleIncludeText(s.include)}\n'
                          '${scheduleNextText(s)}. ${scheduleLastText(s)}.',
                      leading: IconBadge(s.isActive ? Icons.mark_email_read_outlined : Icons.pause_circle_outline_rounded),
                      trailing: Switch(value: s.isActive, onChanged: (v) => _toggle(s, v)),
                      onTap: () => _edit(s),
                    ),
                ],
              ),
              Text(
                '${plural(schedules.length, 'schedule')} of $maxSchedulesPerBusiness allowed.',
                style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
              ),
            ],
          );
        },
      ),
    );
  }
}
