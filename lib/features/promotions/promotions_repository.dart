import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'combo_models.dart';
import 'promotion_models.dart';

/// Offers, promo codes and combos. The database checks the permission:
/// `discount.approve` for offers and `operations.manage` for combos.
class PromotionsRepository {
  PromotionsRepository(this._client);

  final SupabaseClient _client;

  Future<List<Promotion>> promotions(String businessId) async {
    final data = await _client.rpc('list_promotions', params: {'p_business_id': businessId});
    return Promotion.listFrom(data);
  }

  Future<Promotion> promotion(String id) async {
    final data = await _client.rpc('get_promotion', params: {'p_id': id});
    if (data is! Map || data['error'] != null) throw const AppException('This offer could not be found.');
    return Promotion.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Promotion> savePromotion(String businessId, String? id, Map<String, dynamic> data) async {
    final out = await _client.rpc('save_promotion', params: {'p_business_id': businessId, 'p_id': id, 'p_data': data});
    if (out is! Map) throw const AppException('The offer could not be saved.');
    return Promotion.fromJson(Map<String, dynamic>.from(out));
  }

  Future<void> setPromotionActive(String id, bool active) async {
    await _client.rpc('set_promotion_active', params: {'p_id': id, 'p_active': active});
  }

  Future<void> deletePromotion(String id) async {
    await _client.rpc('delete_promotion', params: {'p_id': id});
  }

  Future<List<Combo>> combos(String businessId) async {
    final data = await _client.rpc('list_combos', params: {'p_business_id': businessId});
    return Combo.listFrom(data);
  }

  Future<Combo> saveCombo(String businessId, String? id, Map<String, dynamic> data) async {
    final out = await _client.rpc('save_combo', params: {'p_business_id': businessId, 'p_id': id, 'p_data': data});
    if (out is! Map) throw const AppException('The combo could not be saved.');
    return Combo.fromJson(Map<String, dynamic>.from(out));
  }

  Future<void> setComboActive(String id, bool active) async {
    await _client.rpc('set_combo_active', params: {'p_id': id, 'p_active': active});
  }

  Future<void> deleteCombo(String id) async {
    await _client.rpc('delete_combo', params: {'p_id': id});
  }
}

final promotionsRepositoryProvider = Provider<PromotionsRepository>(
  (ref) => PromotionsRepository(ref.watch(supabaseClientProvider)),
);

final promotionsProvider = FutureProvider.autoDispose<List<Promotion>>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return const <Promotion>[];
  return ref.watch(promotionsRepositoryProvider).promotions(businessId);
});

final combosProvider = FutureProvider.autoDispose<List<Combo>>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return const <Combo>[];
  return ref.watch(promotionsRepositoryProvider).combos(businessId);
});
