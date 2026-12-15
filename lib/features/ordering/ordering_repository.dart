import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'order_labels.dart';
import 'order_models.dart';

/// Everything needed to place an order.
class PlaceRequest {
  const PlaceRequest({
    required this.branchId,
    required this.orderType,
    required this.lines,
    required this.paymentMethod,
    required this.language,
    required this.clientRequestId,
    this.name,
    this.phone,
    this.email,
    this.qrToken,
    this.note,
    this.zoneId,
    this.district,
    this.thana,
    this.area,
    this.address,
    this.instructions,
    this.scheduledFor,
    this.promoCode,
    this.customerToken,
    this.redeemPoints = 0,
  });

  final String branchId;
  final OrderType orderType;
  final List<Map<String, dynamic>> lines;
  final String paymentMethod;
  final String language;
  final String clientRequestId;
  final String? name;
  final String? phone;
  final String? email;
  final String? qrToken;
  final String? note;
  final String? zoneId;
  final String? district;
  final String? thana;
  final String? area;
  final String? address;
  final String? instructions;
  final DateTime? scheduledFor;

  /// A promo code typed by the customer, the sign in token of a signed in
  /// customer, and the points they chose to spend.
  final String? promoCode;
  final String? customerToken;
  final int redeemPoints;
}

/// The customer side of ordering: what the branch offers, price a cart, place
/// the order, follow it and cancel it. Every call is a database function; the
/// server decides prices and what is allowed.
class OrderingRepository {
  OrderingRepository(this._client);

  final SupabaseClient _client;

  Future<OrderOptions> options(String branchId) async {
    final data = await _client.rpc('get_order_options', params: {'p_branch_id': branchId});
    return OrderOptions.fromJson(_asMap(data));
  }

  /// Quarter-hour slots when a later order can be placed (device-local times).
  Future<List<DateTime>> slots(String branchId) async {
    final data = await _client.rpc('get_order_slots', params: {'p_branch_id': branchId});
    if (data is! List) return const <DateTime>[];
    return [
      for (final raw in data)
        if (raw is String && DateTime.tryParse(raw) != null) DateTime.parse(raw).toLocal(),
    ];
  }

  Future<OrderQuote> quote({
    required String branchId,
    required OrderType orderType,
    required List<Map<String, dynamic>> lines,
    String? zoneId,
    DateTime? scheduledFor,
    String? promoCode,
    String? customerToken,
    int redeemPoints = 0,
    String? phone,
  }) async {
    final code = promoCode?.trim();
    final data = await _client.rpc('quote_order', params: {
      'p_branch_id': branchId,
      'p_order_type': orderType.wire,
      'p_lines': lines,
      'p_zone_id': zoneId,
      'p_scheduled_for': scheduledFor?.toUtc().toIso8601String(),
      'p_promo_code': code == null || code.isEmpty ? null : code,
      'p_customer_token': customerToken,
      'p_redeem_points': redeemPoints,
      'p_phone': phone,
    });
    return OrderQuote.fromJson(_asMap(data));
  }

  Future<PlaceResult> place(PlaceRequest request) async {
    final data = await _client.rpc('place_order', params: {
      'p_branch_id': request.branchId,
      'p_order_type': request.orderType.wire,
      'p_lines': request.lines,
      'p_customer_name': request.name,
      'p_customer_phone': request.phone,
      'p_customer_email': request.email,
      'p_qr_token': request.qrToken,
      'p_note': request.note,
      'p_zone_id': request.zoneId,
      'p_district': request.district,
      'p_thana': request.thana,
      'p_area': request.area,
      'p_address': request.address,
      'p_delivery_instructions': request.instructions,
      'p_scheduled_for': request.scheduledFor?.toUtc().toIso8601String(),
      'p_payment_method': request.paymentMethod,
      'p_language': request.language,
      'p_client_request_id': request.clientRequestId,
      'p_promo_code': _cleanCode(request.promoCode),
      'p_customer_token': request.customerToken,
      'p_redeem_points': request.redeemPoints,
    });
    return PlaceResult.fromJson(_asMap(data));
  }

  /// The order behind a tracking token, or null when there is none.
  Future<OrderView?> tracking(String token) async {
    final data = await _client.rpc('get_order_tracking', params: {'p_token': token});
    return OrderView.tryParse(data);
  }

  /// Null on success, otherwise the reason code (`already_accepted`, `paid`...).
  Future<String?> cancel(String token, {String? reason}) async {
    final data = await _client.rpc('cancel_order_customer', params: {
      'p_token': token,
      'p_reason': reason,
    });
    final map = _asMap(data);
    if (map['ok'] == true) return null;
    return map['error']?.toString() ?? 'failed';
  }

  /// Calls the waiter or asks for the bill from the order page of a dine-in
  /// order. [kind] is `call_waiter` or `request_bill`. Null on success (also
  /// when the same request was already open), otherwise the reason code.
  Future<String?> serviceRequest(String token, {required String kind}) async {
    final data = await _client.rpc('create_service_request', params: {
      'p_kind': kind,
      'p_order_token': token,
    });
    final map = _asMap(data);
    if (map['ok'] == true) return null;
    return map['error']?.toString() ?? 'failed';
  }

  /// Moves a scheduled order to another time. Null on success, otherwise the
  /// reason code (`too_late`, `slot_full`, `limit`...).
  Future<String?> reschedule(String token, DateTime to) async {
    final data = await _client.rpc('reschedule_order_customer', params: {
      'p_token': token,
      'p_new_time': to.toUtc().toIso8601String(),
    });
    final map = _asMap(data);
    if (map['ok'] == true) return null;
    return map['error']?.toString() ?? 'failed';
  }

  /// Asks the `payments-init` function for the payment page of the gateway.
  /// [choice] is `full` or `advance`. Returns the address to open.
  Future<String> startOnlinePayment(String token, {required String choice}) async {
    Object? data;
    try {
      final response = await _client.functions.invoke(
        'payments-init',
        body: <String, dynamic>{'token': token, 'choice': choice},
      );
      data = response.data;
    } on FunctionException catch (e) {
      data = e.details;
    }
    final map = _asMap(data);
    final url = map['url'];
    if (map['ok'] == true && url is String && url.isNotEmpty) return url;
    throw PaymentStartException(map['error']?.toString() ?? 'server_error');
  }

  static Map<String, dynamic> _asMap(Object? data) {
    if (data is Map) return Map<String, dynamic>.from(data);
    return <String, dynamic>{};
  }
}

/// The payment page could not be opened; [code] says why.
class PaymentStartException implements Exception {
  const PaymentStartException(this.code);

  final String code;

  @override
  String toString() => 'PaymentStartException($code)';
}

String payStartErrorText(Object error, {required bool bangla}) {
  final code = error is PaymentStartException ? error.code : '';
  switch (code) {
    case 'not_found':
      return pick(bangla, 'We could not find this order.', 'অর্ডারটি খুঁজে পাওয়া যায়নি।');
    case 'order_closed':
      return pick(bangla, 'This order is closed, so it cannot be paid now.',
          'অর্ডারটি বন্ধ হয়ে গেছে, তাই এখন পেমেন্ট করা যাবে না।');
    case 'online_disabled':
    case 'gateway_not_ready':
      return pick(bangla, 'Online payment is not available right now.',
          'অনলাইন পেমেন্ট এখন চালু নেই।');
    case 'nothing_due':
      return pick(bangla, 'Nothing is left to pay on this order.', 'এই অর্ডারে আর কিছু পরিশোধ করার নেই।');
    case 'advance_unavailable':
      return pick(bangla, 'Advance payment is not available for this order.',
          'এই অর্ডারে অগ্রিম পেমেন্ট করা যাবে না।');
    case 'gateway_unavailable':
    case 'gateway_rejected':
      return pick(bangla, 'The payment service did not respond. Please try again in a moment.',
          'পেমেন্ট সার্ভিস সাড়া দেয়নি। একটু পরে আবার চেষ্টা করুন।');
  }
  return customerErrorText(error, bangla: bangla);
}

/// A short, bilingual line for a failed request (network trouble or anything else).
String customerErrorText(Object error, {required bool bangla}) {
  final text = friendlyError(error);
  if (text.startsWith('No internet')) {
    return pick(bangla, 'No internet connection. Check it and try again.',
        'ইন্টারনেট সংযোগ নেই। সংযোগ দেখে আবার চেষ্টা করুন।');
  }
  if (text.startsWith('The request took too long')) {
    return pick(bangla, 'This is taking too long. Check your connection and try again.',
        'অনেক সময় লাগছে। সংযোগ দেখে আবার চেষ্টা করুন।');
  }
  return pick(bangla, 'Something went wrong. Please try again.',
      'কিছু একটা সমস্যা হয়েছে। আবার চেষ্টা করুন।');
}

String? _cleanCode(String? code) {
  final c = code?.trim();
  return c == null || c.isEmpty ? null : c;
}

final orderingRepositoryProvider = Provider<OrderingRepository>(
  (ref) => OrderingRepository(ref.watch(supabaseClientProvider)),
);

/// What a branch offers for ordering. Loaded with the menu and not cached
/// beyond the page, so a change in settings shows on the next visit.
final orderOptionsProvider = FutureProvider.autoDispose.family<OrderOptions, String>(
  (ref, branchId) => ref.watch(orderingRepositoryProvider).options(branchId),
);
