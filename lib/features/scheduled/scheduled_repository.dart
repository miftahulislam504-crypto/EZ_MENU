import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'scheduled_models.dart';

/// Reads the bookings of a branch (`get_scheduled_orders`). Moving a booking is
/// done with `StaffOrderRepository.reschedule`.
class ScheduledRepository {
  ScheduledRepository(this._client);

  final SupabaseClient _client;

  Future<ScheduledBoard> board(String branchId, {DateTime? from, DateTime? to}) async {
    final data = await _client.rpc('get_scheduled_orders', params: {
      'p_branch_id': branchId,
      'p_from': from?.toUtc().toIso8601String(),
      'p_to': to?.toUtc().toIso8601String(),
    });
    final board = ScheduledBoard.tryParse(data);
    if (board == null) throw const AppException('You do not have access to the scheduled orders of this branch.');
    return board;
  }
}

final scheduledRepositoryProvider = Provider<ScheduledRepository>(
  (ref) => ScheduledRepository(ref.watch(supabaseClientProvider)),
);
