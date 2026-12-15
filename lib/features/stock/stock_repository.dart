import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'stock_models.dart';

/// What the stock screen reads and changes. Every call goes through a database function that checks
/// the person's permission and branch.
///
/// Every method throws on failure; screens show the message with `friendlyError`.
class StockRepository {
  StockRepository(this._client);

  final SupabaseClient _client;

  Future<StockBoard> board(String branchId) async {
    final data = await _client.rpc('get_stock_board', params: {'p_branch_id': branchId});
    final code = stockErrorCode(data);
    if (code != null) throw AppException(stockErrorText(code));
    return StockBoard.tryParse(data) ?? (throw AppException(stockErrorText('')));
  }

  /// Counts a dish. A null quantity stops counting it.
  Future<StockCountResult> setCount(String branchId, String itemId, double? quantity) async {
    final data = await _client.rpc('set_stock_level', params: {
      'p_branch_id': branchId,
      'p_item_id': itemId,
      'p_quantity': quantity,
    });
    return StockCountResult.tryParse(data);
  }

  /// Sets the level at which a dish counts as running low. A null level removes it.
  Future<void> setLowLevel(String branchId, String itemId, double? lowLevel) async {
    await _client.rpc('set_stock_low_level', params: {
      'p_branch_id': branchId,
      'p_item_id': itemId,
      'p_low_level': lowLevel,
    });
  }
}

final stockRepositoryProvider = Provider<StockRepository>(
  (ref) => StockRepository(ref.watch(supabaseClientProvider)),
);
