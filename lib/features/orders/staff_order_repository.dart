import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import '../ordering/cart_logic.dart';
import '../ordering/order_models.dart';
import 'staff_order_logic.dart';

/// What staff do to an order from their own device: take a new one, add dishes
/// to a running one, copy an old one, put someone in charge, move a booking.
///
/// Every call goes through a database function that checks the person's
/// permission and branch. Every method throws on failure; screens show the
/// message with `friendlyError`.
class StaffOrderRepository {
  StaffOrderRepository(this._client);

  final SupabaseClient _client;

  /// The price shown while dishes are added. It is the same calculation the
  /// order is saved with (`quote_staff_order`).
  Future<OrderQuote> quote({
    required String branchId,
    required StaffOrderDraft draft,
    required List<CartLine> lines,
  }) async {
    final data = await _client.rpc(
      'quote_staff_order',
      params: staffQuoteParams(branchId: branchId, draft: draft, lines: lines),
    );
    if (data is! Map) throw const AppException('The price could not be worked out.');
    return OrderQuote.fromJson(Map<String, dynamic>.from(data));
  }

  /// Prices dishes only, for adding to an order that is already running. The
  /// type is takeaway so no delivery or table rule can block the answer.
  Future<OrderQuote> quoteDishes({
    required String branchId,
    required List<CartLine> lines,
  }) =>
      quote(
        branchId: branchId,
        draft: const StaffOrderDraft(type: OrderType.takeaway),
        lines: lines,
      );

  Future<StaffCreateResult> create({
    required String branchId,
    required StaffOrderDraft draft,
    required List<CartLine> lines,
    required String clientRequestId,
  }) async {
    final data = await _client.rpc(
      'create_staff_order',
      params: staffCreateParams(
        branchId: branchId,
        draft: draft,
        lines: lines,
        clientRequestId: clientRequestId,
      ),
    );
    return StaffCreateResult.parse(data);
  }

  /// Adds dishes to an order the kitchen has not finished.
  Future<OrderView> addItems(String orderId, List<CartLine> lines, {String? note}) async {
    final data = await _client.rpc('add_order_items', params: {
      'p_order_id': orderId,
      'p_lines': cartToRpc(lines),
      'p_note': _blankToNull(note),
    });
    return _asView(data);
  }

  /// Puts a staff member in charge of an order. Null takes them off.
  Future<OrderView> assign(String orderId, String? userId) async {
    final data = await _client.rpc('assign_order', params: {
      'p_order_id': orderId,
      'p_user_id': userId,
    });
    return _asView(data);
  }

  /// The dishes of an earlier order, to start a new one from.
  Future<ReorderPlan> reorderPlan(String orderId) async {
    final data = await _client.rpc('get_reorder_lines', params: {'p_order_id': orderId});
    final plan = ReorderPlan.tryParse(data);
    if (plan == null) throw const AppException('This order could not be found.');
    return plan;
  }

  /// Moves the time of a scheduled order.
  Future<OrderView> reschedule(String orderId, DateTime to, {String? reason}) async {
    final data = await _client.rpc('reschedule_order_staff', params: {
      'p_order_id': orderId,
      'p_new_time': to.toUtc().toIso8601String(),
      'p_reason': _blankToNull(reason),
    });
    return _asView(data);
  }

  OrderView _asView(Object? data) {
    final view = OrderView.tryParse(data);
    if (view == null) throw const AppException('This order could not be found.');
    return view;
  }

  static String? _blankToNull(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

final staffOrderRepositoryProvider = Provider<StaffOrderRepository>(
  (ref) => StaffOrderRepository(ref.watch(supabaseClientProvider)),
);
