import 'package:shared_preferences/shared_preferences.dart';

/// The name and phone a guest used last, and the bookings made on this
/// device, so the form fills itself and the bookings can be found again.
class BookingMemory {
  const BookingMemory({this.name = '', this.phone = '', this.tokens = const []});

  final String name;
  final String phone;

  /// Tokens of bookings made here, newest first.
  final List<String> tokens;

  static String _key(String businessId, String field) => 'ez_menu.booking.$businessId.$field';

  static Future<BookingMemory> read(String businessId) async {
    try {
      final p = await SharedPreferences.getInstance();
      return BookingMemory(
        name: p.getString(_key(businessId, 'name')) ?? '',
        phone: p.getString(_key(businessId, 'phone')) ?? '',
        tokens: p.getStringList(_key(businessId, 'tokens')) ?? const [],
      );
    } catch (_) {
      return const BookingMemory();
    }
  }

  static Future<void> remember(String businessId, {required String name, required String phone, String? token}) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key(businessId, 'name'), name);
      await p.setString(_key(businessId, 'phone'), phone);
      if (token != null) {
        final list = [token, ...(p.getStringList(_key(businessId, 'tokens')) ?? const []).where((t) => t != token)];
        await p.setStringList(_key(businessId, 'tokens'), list.take(10).toList());
      }
    } catch (_) {
      // The form simply starts empty next time.
    }
  }
}
