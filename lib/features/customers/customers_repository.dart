import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'customer_models.dart';

/// What the staff customer screens read and change. The database checks the
/// `customers.contact` permission (and `discount.approve` for points).
class CustomersRepository {
  CustomersRepository(this._client);

  final SupabaseClient _client;

  Future<CustomerPage> list(
    String businessId, {
    String? search,
    String sort = 'recent',
    bool consentOnly = false,
    int limit = 50,
    int offset = 0,
  }) async {
    final data = await _client.rpc('list_customers', params: {
      'p_business_id': businessId,
      'p_search': search,
      'p_sort': sort,
      'p_consent_only': consentOnly,
      'p_limit': limit,
      'p_offset': offset,
    });
    return CustomerPage.parse(data);
  }

  Future<CustomerProfile> profile(String customerId) async {
    final data = await _client.rpc('get_customer_profile', params: {'p_customer_id': customerId});
    final profile = CustomerProfile.tryParse(data);
    if (profile == null) throw const AppException('This customer could not be found.');
    return profile;
  }

  Future<void> saveNote(String customerId, String notes) async {
    await _client.rpc('update_customer_note', params: {'p_customer_id': customerId, 'p_notes': notes});
  }

  /// Adds or takes off points. Returns the balance afterwards.
  Future<int> adjustPoints(String customerId, int points, String note) async {
    final data = await _client.rpc('adjust_loyalty_points', params: {
      'p_customer_id': customerId,
      'p_points': points,
      'p_note': note,
    });
    if (data is Map && data['balance'] is num) return (data['balance'] as num).toInt();
    return 0;
  }
}

final customersRepositoryProvider = Provider<CustomersRepository>(
  (ref) => CustomersRepository(ref.watch(supabaseClientProvider)),
);
