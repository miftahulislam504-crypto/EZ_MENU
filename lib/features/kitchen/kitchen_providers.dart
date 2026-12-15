import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/live/live_refresh.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import '../orders/order_board_controller.dart';
import 'kitchen_logic.dart';
import 'kitchen_models.dart';
import 'kitchen_repository.dart';

/// The live board of the branch being worked on. The argument is the station
/// the screen is filtered to (null for all dishes).
///
/// It reads again when an order or a dish changes and every 15 seconds, and
/// keeps the last board on screen while it does.
final kitchenBoardProvider =
    FutureProvider.autoDispose.family<KitchenBoard?, String?>((ref, stationId) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  keepFresh(
    ref,
    ref.watch(supabaseClientProvider),
    channelName: 'kitchen-${branch.id}-${stationId ?? 'all'}',
    tables: [
      LiveTable('orders', column: 'branch_id', value: branch.id),
      const LiveTable('order_items'),
    ],
    every: const Duration(seconds: 15),
  );
  return ref.watch(kitchenRepositoryProvider).board(branch.id, stationId: stationId);
});

/// Orders waiting for the kitchen, the number on the Kitchen tab. It follows
/// the order board that the app shell already keeps live.
final kitchenBadgeProvider = Provider<int>((ref) {
  final orders = ref.watch(orderBoardProvider.select((s) => s.orders));
  return kitchenQueueCount(
    [for (final o in orders) (status: o.status, scheduledFor: o.scheduledFor)],
    DateTime.now(),
  );
});

/// Dishes that can be marked sold out, for the branch being worked on.
final availabilityProvider = FutureProvider.autoDispose<List<AvailabilityItem>>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return const <AvailabilityItem>[];
  return ref.watch(kitchenRepositoryProvider).availability(branch.id);
});

/// Stations and categories for the setup screen.
final kitchenSetupProvider = FutureProvider.autoDispose<KitchenSetup>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return const KitchenSetup();
  return ref.watch(kitchenRepositoryProvider).setup(branch.id);
});

/// Which days the performance screen covers.
enum PerformanceRange { today, week, month }

class PerformanceRangeNotifier extends AutoDisposeNotifier<PerformanceRange> {
  @override
  PerformanceRange build() => PerformanceRange.week;

  void pick(PerformanceRange range) => state = range;
}

final performanceRangeProvider =
    NotifierProvider.autoDispose<PerformanceRangeNotifier, PerformanceRange>(
  PerformanceRangeNotifier.new,
);

final kitchenPerformanceProvider = FutureProvider.autoDispose<KitchenPerformance>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  final branch = ref.watch(selectedBranchProvider);
  final range = ref.watch(performanceRangeProvider);
  if (businessId == null) return const KitchenPerformance();
  final now = DateTime.now();
  final startOfToday = DateTime(now.year, now.month, now.day);
  final from = switch (range) {
    PerformanceRange.today => startOfToday,
    PerformanceRange.week => startOfToday.subtract(const Duration(days: 6)),
    PerformanceRange.month => startOfToday.subtract(const Duration(days: 29)),
  };
  return ref.watch(kitchenRepositoryProvider).performance(
        businessId,
        branchId: branch?.id,
        from: from,
        to: now.add(const Duration(minutes: 1)),
      );
});
