import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/live/live_refresh.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'delivery_logic.dart';
import 'delivery_models.dart';
import 'delivery_repository.dart';

/// The delivery board of the branch on screen. It reads again when an order of
/// the branch changes, and every half minute as a safety net.
final deliveryBoardProvider = FutureProvider.autoDispose<DeliveryBoard?>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  keepFresh(
    ref,
    ref.watch(supabaseClientProvider),
    channelName: 'delivery-${branch.id}',
    tables: [LiveTable('orders', column: 'branch_id', value: branch.id)],
    every: const Duration(seconds: 30),
  );
  return ref.watch(deliveryRepositoryProvider).board(branch.id);
});

/// Delivery orders that need someone to act (ready, or cooking without a rider).
final deliveryAttentionProvider = Provider<int>((ref) {
  final board = ref.watch(deliveryBoardProvider).valueOrNull;
  return board == null ? 0 : boardAttention(board.orders);
});

class DeliveryRangeNotifier extends AutoDisposeNotifier<DeliveryRange> {
  @override
  DeliveryRange build() => DeliveryRange.week;

  void pick(DeliveryRange range) => state = range;
}

final deliveryRangeProvider = NotifierProvider.autoDispose<DeliveryRangeNotifier, DeliveryRange>(
  DeliveryRangeNotifier.new,
);

final deliveryStatsProvider = FutureProvider.autoDispose<DeliveryStats?>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  final branch = ref.watch(selectedBranchProvider);
  final range = ref.watch(deliveryRangeProvider);
  if (businessId == null) return null;
  final now = DateTime.now();
  return ref.watch(deliveryRepositoryProvider).stats(
        businessId,
        branchId: branch?.id,
        from: rangeStart(range, now),
        to: now.add(const Duration(minutes: 1)),
      );
});

/// The riders of the business, for the riders screen.
final ridersListProvider = FutureProvider.autoDispose<List<Rider>>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return const <Rider>[];
  return ref.watch(deliveryRepositoryProvider).riders(businessId);
});
