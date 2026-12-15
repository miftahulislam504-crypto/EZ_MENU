import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import 'printing_logic.dart';
import 'printing_models.dart';
import 'printing_providers.dart';
import 'printing_repository.dart';
import 'printing_widgets.dart';

const List<String> _operatePerms = [Perm.kitchenOperate, Perm.ordersOperate, Perm.operationsManage];

const List<(String?, String)> _filters = [
  (null, 'All'),
  ('pending', 'Waiting'),
  ('printing', 'Printing'),
  ('failed', 'Failed'),
  ('done', 'Printed'),
  ('cancelled', 'Cancelled'),
];

/// The print queue of the branch: what is waiting, what printed and what
/// failed, with a way to try a failed job again or stop one that waits.
class PrintQueueScreen extends ConsumerStatefulWidget {
  const PrintQueueScreen({super.key});

  @override
  ConsumerState<PrintQueueScreen> createState() => _PrintQueueScreenState();
}

class _PrintQueueScreenState extends ConsumerState<PrintQueueScreen> {
  String? _status;
  final Set<String> _busy = {};

  Future<void> _reload() async {
    ref.invalidate(printJobsProvider);
    try {
      await ref.read(printJobsProvider(_status).future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _act(PrintJob job, Future<void> Function() action, String done) async {
    setState(() => _busy.add(job.id));
    final ok = await runWithToast(context, action, onError: friendlyError, successMessage: done);
    if (!mounted) return;
    setState(() => _busy.remove(job.id));
    if (ok) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    if (!access.hasAny(_operatePerms)) {
      return const AppPage(
        title: 'Print queue',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot see the print queue',
          message: 'Ask the owner to give you the kitchen or orders permission.',
        ),
      );
    }
    final branch = ref.watch(selectedBranchProvider);
    final async = ref.watch(printJobsProvider(_status));
    final repo = ref.read(printingRepositoryProvider);
    return AppPage(
      title: 'Print queue',
      subtitle: branch == null ? null : (branch.nameEn ?? branch.nameBn),
      scroll: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.xs),
              itemCount: _filters.length,
              separatorBuilder: (_, __) => const SizedBox(width: Sp.sm),
              itemBuilder: (context, index) {
                final (value, label) = _filters[index];
                final count = value == null ? null : async.valueOrNull?.counts[value];
                return ChoiceChip(
                  label: Text(count == null || count == 0 ? label : '$label ($count)'),
                  selected: _status == value,
                  onSelected: (_) => setState(() => _status = value),
                );
              },
            ),
          ),
          Expanded(
            child: AsyncValueView<PrintJobsView?>(
              value: async,
              onRetry: _reload,
              loading: const SkeletonList(rows: 5),
              data: (view) {
                if (branch == null || view == null) {
                  return const EmptyState(
                    icon: Icons.storefront_outlined,
                    title: 'No branch to show',
                    message: 'The print queue belongs to a branch.',
                  );
                }
                if (view.jobs.isEmpty) {
                  return EmptyState(
                    icon: Icons.print_outlined,
                    title: _status == null ? 'Nothing in the queue' : 'No jobs with this status',
                    message: 'Kitchen tickets and receipts that are sent to a printer show up here.',
                  );
                }
                final now = DateTime.now();
                return RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
                    children: [
                      ListGroup(
                        children: [
                          for (final job in view.jobs)
                            ListRow(
                              leading: IconBadge(job.kind == 'receipt' ? Icons.receipt_long_outlined : Icons.print_outlined),
                              title: jobTitle(job),
                              subtitle: [jobSubtitle(job), jobProgressText(job, now)].where((s) => s.isNotEmpty).join('. '),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  StatusPill(jobStatusLabel(job.status), tone: pillToneOf(jobStatusTone(job.status))),
                                  if (job.canRetry)
                                    IconButton(
                                      tooltip: 'Try again',
                                      icon: const Icon(Icons.refresh_rounded),
                                      onPressed: _busy.contains(job.id)
                                          ? null
                                          : () => _act(job, () => repo.retryJob(job.id), 'Job queued again.'),
                                    ),
                                  if (job.canCancel)
                                    IconButton(
                                      tooltip: 'Cancel',
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: _busy.contains(job.id)
                                          ? null
                                          : () => _act(job, () => repo.cancelJob(job.id), 'Job cancelled.'),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
