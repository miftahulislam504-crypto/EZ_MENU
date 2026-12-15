import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/live/live_refresh.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'table_logic.dart';
import 'table_models.dart';
import 'tables_repository.dart';

/// The live table board of the branch being worked on. It reads again when a
/// table, a sitting or a request changes, and every 15 seconds.
final tableBoardProvider = FutureProvider.autoDispose<TableBoard?>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  keepFresh(
    ref,
    ref.watch(supabaseClientProvider),
    channelName: 'tables-${branch.id}',
    tables: [
      LiveTable('restaurant_tables', column: 'branch_id', value: branch.id),
      LiveTable('table_sessions', column: 'branch_id', value: branch.id),
      LiveTable('service_requests', column: 'branch_id', value: branch.id),
      LiveTable('orders', column: 'branch_id', value: branch.id),
    ],
    every: const Duration(seconds: 15),
  );
  return ref.watch(tablesRepositoryProvider).board(branch.id);
});

/// One sitting with its whole bill. It follows changes to the sitting and its
/// orders.
final tableSessionProvider = FutureProvider.autoDispose.family<SessionView, String>((ref, id) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch != null) {
    keepFresh(
      ref,
      ref.watch(supabaseClientProvider),
      channelName: 'session-$id',
      tables: [
        LiveTable('table_sessions', column: 'id', value: id),
        LiveTable('orders', column: 'branch_id', value: branch.id),
      ],
      every: const Duration(seconds: 20),
    );
  }
  return ref.watch(tablesRepositoryProvider).session(id);
});

/// Open calls and bill requests of the branch, oldest first.
final serviceRequestsProvider = FutureProvider.autoDispose<List<ServiceRequestInfo>>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return const <ServiceRequestInfo>[];
  keepFresh(
    ref,
    ref.watch(supabaseClientProvider),
    channelName: 'requests-${branch.id}',
    tables: [LiveTable('service_requests', column: 'branch_id', value: branch.id)],
    every: const Duration(seconds: 15),
  );
  return ref.watch(tablesRepositoryProvider).requests(branch.id);
});

/// The waiter's view: my tables, dishes ready to serve, calls and bills.
final waiterBoardProvider = FutureProvider.autoDispose<WaiterBoard?>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  keepFresh(
    ref,
    ref.watch(supabaseClientProvider),
    channelName: 'waiter-${branch.id}',
    tables: [
      LiveTable('orders', column: 'branch_id', value: branch.id),
      LiveTable('service_requests', column: 'branch_id', value: branch.id),
      LiveTable('table_sessions', column: 'branch_id', value: branch.id),
    ],
    every: const Duration(seconds: 15),
  );
  return ref.watch(tablesRepositoryProvider).waiterBoard(branch.id);
});

/// The number on the Tables tab: tables that need someone now.
final tablesBadgeProvider = Provider<int>((ref) {
  final board = ref.watch(tableBoardProvider).valueOrNull;
  return board == null ? 0 : tablesAttention(board);
});

/// Which days the waiter numbers cover.
enum WaiterRange { today, week, month }

class WaiterRangeNotifier extends AutoDisposeNotifier<WaiterRange> {
  @override
  WaiterRange build() => WaiterRange.week;

  void pick(WaiterRange range) => state = range;
}

final waiterRangeProvider = NotifierProvider.autoDispose<WaiterRangeNotifier, WaiterRange>(
  WaiterRangeNotifier.new,
);

final waiterPerformanceProvider = FutureProvider.autoDispose<List<WaiterRow>>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  final branch = ref.watch(selectedBranchProvider);
  final range = ref.watch(waiterRangeProvider);
  if (businessId == null) return const <WaiterRow>[];
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final from = switch (range) {
    WaiterRange.today => today,
    WaiterRange.week => today.subtract(const Duration(days: 6)),
    WaiterRange.month => today.subtract(const Duration(days: 29)),
  };
  return ref.watch(tablesRepositoryProvider).waiterPerformance(
        businessId,
        branchId: branch?.id,
        from: from,
        to: now.add(const Duration(minutes: 1)),
      );
});
