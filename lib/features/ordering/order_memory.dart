import 'package:shared_preferences/shared_preferences.dart';

import 'cart_logic.dart';

/// What the device remembers between orders: the customer's contact details and
/// the orders placed from here. Every call tolerates unavailable storage.
class OrderMemory {
  const OrderMemory._();

  static const String _profileKey = 'checkout_profile_v1';
  static const String _recentKey = 'recent_orders_v1';

  static Future<CheckoutProfile> loadProfile() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return decodeProfile(prefs.getString(_profileKey));
    } catch (_) {
      return const CheckoutProfile();
    }
  }

  static Future<void> saveProfile(CheckoutProfile profile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_profileKey, encodeProfile(profile));
    } catch (_) {}
  }

  static Future<List<RecentOrder>> loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return decodeRecentOrders(prefs.getString(_recentKey));
    } catch (_) {
      return const <RecentOrder>[];
    }
  }

  static Future<void> remember(RecentOrder order) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = decodeRecentOrders(prefs.getString(_recentKey));
      await prefs.setString(_recentKey, encodeRecentOrders(rememberOrder(current, order)));
    } catch (_) {}
  }

  static Future<void> forget(String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = decodeRecentOrders(prefs.getString(_recentKey));
      await prefs.setString(
        _recentKey,
        encodeRecentOrders([for (final o in current) if (o.token != token) o]),
      );
    } catch (_) {}
  }
}
