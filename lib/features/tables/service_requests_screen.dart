import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../kitchen/kitchen_logic.dart';
import '../orders/widgets/order_bits.dart';
import 'table_models.dart';
import 'tables_providers.dart';
import 'tables_repository.dart';

/// A guest pressed "Call waiter" or "Request bill": who is waiting and for how
/// long, with a one-tap way to say it was seen or done.
class ServiceRequestsScreen extends ConsumerStatefulWidget {
  const ServiceRequestsScreen({super.key});

  @override
  ConsumerState<ServiceRequestsScreen> createState() => _ServiceRequestsScreenState();
}

class _ServiceRequestsScreenState extends ConsumerState<ServiceRequestsScreen> {
  String? _busyId;

  Future<void> _refresh() async {
    try {
      await ref.refresh(serviceRequestsProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _set(ServiceRequestInfo request, String status) async {
    if (_busyId != null) return;
    setState(() => _busyId = request.id);
    await runWithToast(
      context,
      () async {
        await ref.read(tablesRepositoryProvider).updateRequest(request.id, status);
        ref.invalidate(tableBoardProvider);
        await _refresh();
      },
      onError: friendlyError,
    );
    if (mounted) setState(() => _busyId = null);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(serviceRequestsProvider);
    final canOperate = ref.watch(accessProfileProvider).has(Perm.tablesOperate);

    return AppPage(
      title: 'Calls and bill requests',
      scroll: false,
      actions: [
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
      ],
      body: AsyncValueView<List<ServiceRequestInfo>>(
        value: async,
        onRetry: _refresh,
        loading: const SkeletonList(),
        data: (requests) {
          if (requests.isEmpty) {
            return const EmptyState(
              icon: Icons.notifications_none_rounded,
              title: 'No one is waiting',
              message: 'Calls and bill requests from guests appear here as they come in.',
            );
          }
          return NowBuilder(
            builder: (context, now) => RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xxl),
                children: [
                  ListGroup(
                    children: [
                      for (final r in requests)
                        _row(context, r, now, canOperate),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _row(BuildContext context, ServiceRequestInfo r, DateTime now, bool canOperate) {
    final palette = context.palette;
    final waited = minutesSince(r.createdAt, now);
    final late = !r.acknowledged && waited >= 5;
    final busy = _busyId == r.id;
    final sessionId = r.sessionId;
    final table = r.tableName ?? 'Table';

    return ListRow(
      leading: IconBadge(
        r.isBill ? Icons.receipt_long_rounded : Icons.notifications_active_rounded,
        color: late ? palette.danger : palette.warning,
        background: late ? palette.dangerSoft : palette.warningSoft,
      ),
      title: '$table - ${RequestKind.label(r.kind)}',
      subtitle: r.acknowledged
          ? 'Seen, waiting ${elapsedText(waited)}'
          : 'Waiting ${elapsedText(waited)}${r.note == null ? '' : ' - ${r.note}'}',
      onTap: sessionId == null ? null : () => context.push(AppRoutes.tableSession(sessionId)),
      trailing: !canOperate
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!r.acknowledged)
                  TextButton(
                    onPressed: busy ? null : () => _set(r, 'acknowledged'),
                    child: const Text('Acknowledge'),
                  ),
                TextButton(
                  onPressed: busy ? null : () => _set(r, 'done'),
                  child: const Text('Done'),
                ),
              ],
            ),
    );
  }
}
