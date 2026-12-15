import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'loyalty_models.dart';

/// Reads and saves the customer account, feedback and loyalty settings.
class LoyaltyRepository {
  LoyaltyRepository(this._client);

  final SupabaseClient _client;

  Future<GrowthConfig> config(String businessId) async {
    final data = await _client.rpc('get_growth_settings', params: {'p_business_id': businessId});
    final config = GrowthConfig.tryParse(data);
    if (config == null) throw const AppException('These settings could not be loaded.');
    return config;
  }

  Future<GrowthConfig> saveSettings(String businessId, GrowthSettings settings) async {
    final data = await _client.rpc('save_growth_settings', params: {
      'p_business_id': businessId,
      'p_data': settings.toRpc(),
    });
    return GrowthConfig.tryParse(data) ?? await config(businessId);
  }

  Future<GrowthConfig> saveTiers(String businessId, List<LoyaltyTier> tiers) async {
    final data = await _client.rpc('save_loyalty_tiers', params: {
      'p_business_id': businessId,
      'p_tiers': [for (final t in tiers) t.toRpc()],
    });
    return GrowthConfig.tryParse(data) ?? await config(businessId);
  }
}

final loyaltyRepositoryProvider = Provider<LoyaltyRepository>(
  (ref) => LoyaltyRepository(ref.watch(supabaseClientProvider)),
);

final growthConfigProvider = FutureProvider.autoDispose<GrowthConfig>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return const GrowthConfig();
  return ref.watch(loyaltyRepositoryProvider).config(businessId);
});
