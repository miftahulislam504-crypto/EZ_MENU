import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_models.dart';
import 'account_repository.dart';
import 'customer_token.dart';

/// Where the sign in token of a customer is kept on the device, one key per
/// business. A failure to read or write the storage never blocks the menu: the
/// customer simply has to sign in again next time.
class CustomerTokenStore {
  const CustomerTokenStore._();

  static String _key(String businessId) => 'ez_menu.customer_token.$businessId';

  static Future<String?> read(String businessId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString(_key(businessId));
      return value == null || value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  /// A null or empty [token] removes the saved one.
  static Future<void> write(String businessId, String? token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (token == null || token.isEmpty) {
        await prefs.remove(_key(businessId));
      } else {
        await prefs.setString(_key(businessId), token);
      }
    } catch (_) {
      // Nothing to do: the token stays in memory for this visit.
    }
  }
}

/// Puts the token saved on the device into [customerTokenProvider] the first
/// time it is watched for a business, and gives the token (or null). Watch it
/// from the customer menu so the cart and checkout see a signed in customer
/// from the start.
final customerSessionProvider = FutureProvider.family<String?, String>((ref, businessId) async {
  final current = ref.read(customerTokenProvider(businessId));
  if (current != null) return current;
  final saved = await CustomerTokenStore.read(businessId);
  if (saved != null) {
    ref.read(customerTokenProvider(businessId).notifier).set(saved);
  }
  return saved;
});

/// The account of the signed in customer of a business, or null when nobody is
/// signed in or the token is no longer valid (the repository answers null; the
/// account screens then offer the sign in again).
final customerAccountProvider = FutureProvider.autoDispose.family<CustomerAccount?, String>((ref, businessId) async {
  await ref.watch(customerSessionProvider(businessId).future);
  final token = ref.watch(customerTokenProvider(businessId));
  if (token == null) return null;
  return ref.watch(accountRepositoryProvider).account(businessId, token);
});

/// The orders the signed in customer placed at this business, newest first.
final customerOrdersProvider =
    FutureProvider.autoDispose.family<List<CustomerOrderSummary>, String>((ref, businessId) async {
  await ref.watch(customerSessionProvider(businessId).future);
  final token = ref.watch(customerTokenProvider(businessId));
  if (token == null) return const <CustomerOrderSummary>[];
  return ref.watch(accountRepositoryProvider).orders(businessId, token);
});
