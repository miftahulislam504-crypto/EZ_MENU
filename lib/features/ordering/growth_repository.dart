import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_providers.dart';
import 'growth_models.dart';
import 'order_models.dart';

/// What the customer can do beyond the plain menu: combos, the offers list,
/// reviews and complaints. Each call is a database function.
class GrowthRepository {
  GrowthRepository(this._client);

  final SupabaseClient _client;

  Future<List<PublicCombo>> combos(String branchId, {OrderType? orderType}) async {
    final data = await _client.rpc('get_combos', params: {
      'p_branch_id': branchId,
      'p_order_type': orderType?.wire,
    });
    return PublicCombo.listFrom(data);
  }

  Future<GrowthOptions> options(String branchId) async {
    final data = await _client.rpc('get_growth_options', params: {'p_branch_id': branchId});
    return GrowthOptions.tryParse(data);
  }

  /// Null on success, otherwise the reason code (`already_reviewed`, `too_early`...).
  Future<String?> submitReview(
    String orderToken, {
    required int rating,
    int? foodRating,
    int? serviceRating,
    String? comment,
  }) async {
    final data = await _client.rpc('submit_review', params: {
      'p_order_token': orderToken,
      'p_rating': rating,
      'p_comment': comment,
      'p_food_rating': foodRating,
      'p_service_rating': serviceRating,
    });
    return _errorOf(data);
  }

  /// [kind] is `complaint` or `support`. Null on success, otherwise the reason code.
  Future<String?> submitComplaint(String orderToken, {required String kind, required String comment}) async {
    final data = await _client.rpc('submit_complaint', params: {
      'p_order_token': orderToken,
      'p_kind': kind,
      'p_comment': comment,
    });
    return _errorOf(data);
  }
}

String? _errorOf(Object? data) {
  if (data is Map) {
    if (data['ok'] == true) return null;
    final e = data['error'];
    return e is String && e.isNotEmpty ? e : 'unknown';
  }
  return 'unknown';
}

final growthRepositoryProvider = Provider<GrowthRepository>(
  (ref) => GrowthRepository(ref.watch(supabaseClientProvider)),
);

/// What a branch has switched on for customers. Never cached beyond the page.
final growthOptionsProvider = FutureProvider.autoDispose.family<GrowthOptions, String>(
  (ref, branchId) => ref.watch(growthRepositoryProvider).options(branchId),
);

/// The combos a branch sells, for the customer menu. A branch whose combos
/// cannot be loaded simply shows none.
final publicCombosProvider = FutureProvider.autoDispose.family<List<PublicCombo>, String>(
  (ref, branchId) => ref.watch(growthRepositoryProvider).combos(branchId),
);
