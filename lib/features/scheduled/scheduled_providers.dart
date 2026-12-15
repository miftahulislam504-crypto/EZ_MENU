import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/live/live_refresh.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'scheduled_models.dart';
import 'scheduled_repository.dart';

/// Bookings of the branch on screen, from two hours ago to two weeks ahead.
/// It reads again when an order changes.
final scheduledBoardProvider = FutureProvider.autoDispose<ScheduledBoard?>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  keepFresh(
    ref,
    ref.watch(supabaseClientProvider),
    channelName: 'scheduled-${branch.id}',
    tables: [LiveTable('orders', column: 'branch_id', value: branch.id)],
    every: const Duration(seconds: 30),
  );
  return ref.watch(scheduledRepositoryProvider).board(branch.id);
});

/// How many bookings are coming in the next two hours (a number for the Orders
/// screen shortcut).
final scheduledSoonCountProvider = Provider<int>((ref) {
  final board = ref.watch(scheduledBoardProvider).valueOrNull;
  if (board == null) return 0;
  final now = DateTime.now();
  return board.orders.where((o) {
    final minutes = o.scheduledFor.difference(now).inMinutes;
    return minutes <= 120;
  }).length;
});
