import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_providers.dart';
import '../ordering/order_models.dart';
import 'order_stats.dart';
import 'order_summary.dart';

/// What the dashboard reads and does with orders. Lists come straight from the
/// `orders` table (row level security shows members only their business); every
/// change goes through a database function that checks the person's role and
/// the order's state, then returns the whole order again.
///
/// Every method throws on failure; screens show the message with
/// `friendlyError`.
class OrdersRepository {
  OrdersRepository(this._client);

  final SupabaseClient _client;

  // ---- lists ----------------------------------------------------------------------------

  /// Orders of one branch that still need work, oldest first.
  Future<List<OrderSummary>> active(String branchId, {int limit = 300}) async {
    final rows = await _client
        .from('orders')
        .select(OrderSummary.selectColumns)
        .eq('branch_id', branchId)
        .inFilter('status', liveStatuses)
        .order('placed_at', ascending: true)
        .limit(limit);
    return sortOldestFirst([for (final row in rows) OrderSummary.fromRow(row)]);
  }

  /// Finished orders (completed, cancelled, rejected) placed in
  /// `[from, to)`, newest first. [search] is an order number, a phone number,
  /// a name or a table.
  Future<List<OrderSummary>> history({
    required String branchId,
    required DateTime from,
    required DateTime to,
    String search = '',
    int offset = 0,
    int limit = 50,
  }) async {
    var query = _client
        .from('orders')
        .select(OrderSummary.selectColumns)
        .eq('branch_id', branchId)
        .inFilter('status', finishedStatuses)
        .gte('placed_at', from.toUtc().toIso8601String())
        .lt('placed_at', to.toUtc().toIso8601String());
    final filter = historySearchFilter(search);
    if (filter != null) query = query.or(filter);
    final rows = await query
        .order('placed_at', ascending: false)
        .range(offset, offset + limit - 1);
    return [for (final row in rows) OrderSummary.fromRow(row)];
  }

  // ---- one order -------------------------------------------------------------------------

  /// The whole order, or null when it does not exist or is not yours.
  Future<OrderView?> view(String orderId) async {
    final data = await _client.rpc('get_order_view', params: {'p_order_id': orderId});
    return OrderView.tryParse(data);
  }

  /// The address part of the customer's tracking link. Staff views do not carry
  /// it, so it is read from the order itself (members may read their orders).
  Future<String?> publicToken(String orderId) async {
    final row = await _client
        .from('orders')
        .select('public_token')
        .eq('id', orderId)
        .maybeSingle();
    final token = row?['public_token'];
    return token is String && token.isNotEmpty ? token : null;
  }

  // ---- changes (each returns the order as it is now) --------------------------------------

  Future<OrderView> setStatus(String orderId, String to, {String? reason}) async {
    final data = await _client.rpc('set_order_status', params: {
      'p_order_id': orderId,
      'p_to': to,
      'p_reason': reason,
    });
    return _asView(data);
  }

  Future<OrderView> recordPayment(
    String orderId, {
    required String method,
    required double amount,
    String? reference,
    double? tendered,
    String? note,
  }) async {
    final data = await _client.rpc('record_payment', params: {
      'p_order_id': orderId,
      'p_method': method,
      'p_amount': amount,
      'p_reference': _blankToNull(reference),
      'p_tendered': tendered,
      'p_note': _blankToNull(note),
    });
    return _asView(data);
  }

  Future<OrderView> recordRefund(
    String orderId, {
    required double amount,
    required String method,
    required String reason,
    String? reference,
  }) async {
    final data = await _client.rpc('record_refund', params: {
      'p_order_id': orderId,
      'p_amount': amount,
      'p_method': method,
      'p_reason': reason,
      'p_reference': _blankToNull(reference),
    });
    return _asView(data);
  }

  Future<OrderView> editItems(
    String orderId, {
    required List<Map<String, dynamic>> changes,
    required String reason,
  }) async {
    final data = await _client.rpc('edit_order_items', params: {
      'p_order_id': orderId,
      'p_changes': changes,
      'p_reason': reason,
    });
    return _asView(data);
  }

  /// Gives a discount of the restaurant's own on an order, or takes it off
  /// again (a value of 0). [type] is `percent` or `fixed`; a reason is needed
  /// whenever a discount is given. Needs the discount permission.
  Future<OrderView> setDiscount(
    String orderId, {
    required String type,
    required double value,
    String? reason,
  }) async {
    final data = await _client.rpc('set_order_discount', params: {
      'p_order_id': orderId,
      'p_type': type,
      'p_value': value,
      'p_reason': _blankToNull(reason),
    });
    return _asView(data);
  }

  // ---- home numbers -----------------------------------------------------------------------

  /// Today's numbers and what is open right now. [branchId] null means every
  /// branch of the business.
  Future<OrderStats?> stats(String businessId, {String? branchId}) async {
    final data = await _client.rpc('get_order_stats', params: {
      'p_business_id': businessId,
      'p_branch_id': branchId,
    });
    return OrderStats.tryParse(data);
  }

  // ---- who and how long -------------------------------------------------------------------

  /// The signed-in person's role in a business (null when not a member).
  Future<String?> memberRole(String businessId, String userId) async {
    final row = await _client
        .from('business_members')
        .select('role')
        .eq('business_id', businessId)
        .eq('user_id', userId)
        .eq('is_active', true)
        .maybeSingle();
    final role = row?['role'];
    return role is String ? role : null;
  }

  /// Minutes a new order may wait before it counts as overdue.
  Future<int> pendingAlertMinutes(String branchId) async {
    final row = await _client
        .from('order_settings')
        .select('pending_alert_min')
        .eq('branch_id', branchId)
        .maybeSingle();
    final value = row?['pending_alert_min'];
    return value is num && value >= 1 ? value.toInt() : 5;
  }

  // ---- realtime ---------------------------------------------------------------------------

  /// Calls [onChange] whenever an order of the branch is added or changed.
  /// The caller reads the lists again; the payload is not used, so a missed
  /// event can never leave the screen wrong for longer than the next refresh.
  RealtimeChannel subscribe(
    String branchId,
    void Function() onChange, {
    void Function(bool connected)? onStatus,
  }) {
    final channel = _client.channel('orders-$branchId');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'orders',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'branch_id',
            value: branchId,
          ),
          callback: (_) => onChange(),
        )
        .subscribe((status, _) {
      onStatus?.call(status == RealtimeSubscribeStatus.subscribed);
    });
    return channel;
  }

  Future<void> unsubscribe(RealtimeChannel channel) async {
    await _client.removeChannel(channel);
  }

  OrderView _asView(Object? data) {
    final view = OrderView.tryParse(data);
    if (view == null) throw Exception('This order could not be found.');
    return view;
  }

  static String? _blankToNull(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

final ordersRepositoryProvider = Provider<OrdersRepository>(
  (ref) => OrdersRepository(ref.watch(supabaseClientProvider)),
);
