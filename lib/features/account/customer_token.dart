import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The sign in token of the customer for one business, or null when nobody is
/// signed in. The key is the business id. The account feature fills it (after a
/// phone code sign in, and again when the app starts from the device storage);
/// the cart, checkout and reservation screens only read it and pass it to the
/// database functions that accept `p_customer_token`.
class CustomerTokenNotifier extends FamilyNotifier<String?, String> {
  @override
  String? build(String arg) => null;

  void set(String? token) => state = token;
}

final customerTokenProvider =
    NotifierProvider.family<CustomerTokenNotifier, String?, String>(CustomerTokenNotifier.new);
