import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_providers.dart';
import 'account_models.dart';

/// Customer sign in and the account pages. Every call carries the customer's own
/// token; the server never trusts a customer id from the app.
class AccountRepository {
  AccountRepository(this._client);

  final SupabaseClient _client;

  Future<CodeRequestResult> requestCode(String businessId, String phone, {required String language}) async {
    final data = await _client.rpc('request_customer_code', params: {
      'p_business_id': businessId,
      'p_phone': phone,
      'p_language': language,
    });
    return CodeRequestResult.parse(data);
  }

  Future<SignInResult> verifyCode(
    String businessId,
    String phone,
    String code, {
    String? name,
    bool? marketingConsent,
  }) async {
    final data = await _client.rpc('verify_customer_code', params: {
      'p_business_id': businessId,
      'p_phone': phone,
      'p_code': code,
      'p_name': name,
      'p_marketing_consent': marketingConsent,
    });
    return SignInResult.parse(data);
  }

  Future<void> signOut(String businessId, String token) async {
    await _client.rpc('customer_sign_out', params: {'p_business_id': businessId, 'p_token': token});
  }

  /// Null when the token is not valid any more (the customer must sign in again).
  Future<CustomerAccount?> account(String businessId, String token) async {
    final data = await _client.rpc('get_customer_account', params: {'p_business_id': businessId, 'p_token': token});
    return CustomerAccount.tryParse(data);
  }

  /// Null on success, otherwise the reason code.
  Future<String?> updateProfile(String businessId, String token, Map<String, dynamic> data) async {
    final out = await _client.rpc('update_customer_profile', params: {
      'p_business_id': businessId,
      'p_token': token,
      'p_data': data,
    });
    return _errorOf(out);
  }

  Future<String?> saveAddress(String businessId, String token, SavedAddress address, {bool isNew = false}) async {
    final out = await _client.rpc('save_customer_address', params: {
      'p_business_id': businessId,
      'p_token': token,
      'p_id': isNew ? null : address.id,
      'p_data': address.toRpc(),
    });
    return _errorOf(out);
  }

  Future<String?> deleteAddress(String businessId, String token, String id) async {
    final out = await _client.rpc('delete_customer_address', params: {
      'p_business_id': businessId,
      'p_token': token,
      'p_id': id,
    });
    return _errorOf(out);
  }

  /// True when the dish is a favourite now. Null when the call was refused.
  Future<bool?> toggleFavourite(String businessId, String token, String itemId) async {
    final out = await _client.rpc('toggle_favourite', params: {
      'p_business_id': businessId,
      'p_token': token,
      'p_item_id': itemId,
    });
    if (out is Map && out['favourite'] is bool) return out['favourite'] as bool;
    return null;
  }

  Future<List<CustomerOrderSummary>> orders(String businessId, String token, {int limit = 20}) async {
    final out = await _client.rpc('list_customer_orders', params: {
      'p_business_id': businessId,
      'p_token': token,
      'p_limit': limit,
    });
    return CustomerOrderSummary.listFrom(out);
  }

  Future<ReorderPlan?> reorder(String businessId, String token, String orderToken) async {
    final out = await _client.rpc('get_customer_reorder', params: {
      'p_business_id': businessId,
      'p_token': token,
      'p_order_token': orderToken,
    });
    return ReorderPlan.tryParse(out);
  }
}

/// Null when the answer says it worked, otherwise the error code.
String? _errorOf(Object? data) {
  if (data is Map) {
    final e = data['error'];
    if (e is String && e.isNotEmpty) return e;
    return null;
  }
  return 'unknown';
}

final accountRepositoryProvider = Provider<AccountRepository>(
  (ref) => AccountRepository(ref.watch(supabaseClientProvider)),
);
