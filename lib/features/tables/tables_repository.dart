import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'table_models.dart';

/// What the table and waiter screens read and change. Every call goes through
/// a database function that checks the person's role and branch.
///
/// Every method throws on failure; screens show the message with
/// `friendlyError`.
class TablesRepository {
  TablesRepository(this._client);

  final SupabaseClient _client;

  SessionView _asSession(Object? data) {
    final view = SessionView.tryParse(data);
    if (view == null) throw const AppException('This table could not be found.');
    return view;
  }

  TableBoard _asBoard(Object? data) {
    final board = TableBoard.tryParse(data);
    if (board == null) throw const AppException('You do not have access to the tables of this branch.');
    return board;
  }

  // ---- the board ---------------------------------------------------------------------------

  Future<TableBoard> board(String branchId) async =>
      _asBoard(await _client.rpc('get_table_board', params: {'p_branch_id': branchId}));

  /// Marks a free table available, cleaning or reserved.
  Future<TableBoard> setTableStatus(
    String tableId,
    String status, {
    String? note,
    DateTime? reservedFor,
  }) async {
    final data = await _client.rpc('set_table_status', params: {
      'p_table_id': tableId,
      'p_status': status,
      'p_note': note,
      'p_reserved_for': reservedFor?.toUtc().toIso8601String(),
    });
    return _asBoard(data);
  }

  /// Puts a waiter in charge of a table by default. Null clears it.
  Future<void> assignTableWaiter(String tableId, String? userId) async {
    await _client.rpc('assign_table_waiter', params: {'p_table_id': tableId, 'p_user_id': userId});
  }

  Future<TableBoard> saveFloorLayout(String branchId, List<Map<String, dynamic>> positions) async {
    final data = await _client.rpc('save_floor_layout', params: {
      'p_branch_id': branchId,
      'p_positions': positions,
    });
    return _asBoard(data);
  }

  // ---- floors ------------------------------------------------------------------------------

  Future<void> saveFloor({
    String? id,
    required String branchId,
    String? nameEn,
    String? nameBn,
    required int gridCols,
    required int gridRows,
    int sortOrder = 0,
  }) async {
    final values = <String, dynamic>{
      'name_en': _blankToNull(nameEn),
      'name_bn': _blankToNull(nameBn),
      'grid_cols': gridCols,
      'grid_rows': gridRows,
      'sort_order': sortOrder,
    };
    if (id == null) {
      await _client.from('floors').insert({'branch_id': branchId, ...values});
    } else {
      await _client.from('floors').update(values).eq('id', id);
    }
  }

  /// Takes a floor away. Its tables stay and become tables without a floor.
  Future<void> deleteFloor(String id) async {
    await _client.from('floors').delete().eq('id', id);
  }

  // ---- a sitting ---------------------------------------------------------------------------

  Future<SessionView> session(String sessionId) async =>
      _asSession(await _client.rpc('get_table_session', params: {'p_session_id': sessionId}));

  /// Seats guests at a free table.
  Future<SessionView> openSession(String tableId, {int? guests, String? waiterId}) async {
    final data = await _client.rpc('open_table_session', params: {
      'p_table_id': tableId,
      'p_guests': guests,
      'p_waiter_id': waiterId,
    });
    return _asSession(data);
  }

  Future<SessionView> updateSession(
    String sessionId, {
    int? guests,
    String? waiterId,
    bool clearWaiter = false,
    String? note,
  }) async {
    final data = await _client.rpc('update_table_session', params: {
      'p_session_id': sessionId,
      'p_guests': guests,
      'p_waiter_id': waiterId,
      'p_note': note,
      'p_clear_waiter': clearWaiter,
    });
    return _asSession(data);
  }

  Future<SessionView> closeSession(String sessionId, {String? reason}) async {
    final data = await _client.rpc('close_table_session', params: {
      'p_session_id': sessionId,
      'p_reason': reason,
    });
    return _asSession(data);
  }

  Future<SessionView> mergeTable(String sessionId, String tableId) async {
    final data = await _client.rpc('merge_table_into_session', params: {
      'p_session_id': sessionId,
      'p_table_id': tableId,
    });
    return _asSession(data);
  }

  Future<SessionView> releaseTable(String sessionId, String tableId) async {
    final data = await _client.rpc('release_session_table', params: {
      'p_session_id': sessionId,
      'p_table_id': tableId,
    });
    return _asSession(data);
  }

  Future<SessionView> transferTable(String sessionId, String fromTableId, String toTableId) async {
    final data = await _client.rpc('transfer_session_table', params: {
      'p_session_id': sessionId,
      'p_from_table_id': fromTableId,
      'p_to_table_id': toTableId,
    });
    return _asSession(data);
  }

  Future<SessionView> setBillRequested(String sessionId, bool requested) async {
    final data = await _client.rpc('set_bill_requested', params: {
      'p_session_id': sessionId,
      'p_requested': requested,
    });
    return _asSession(data);
  }

  // ---- paying ------------------------------------------------------------------------------

  /// Takes a payment against the whole bill; it is spread over the orders,
  /// oldest first.
  Future<SessionView> payBill(
    String sessionId, {
    required String method,
    required double amount,
    String? reference,
    double? tendered,
    String? note,
  }) async {
    final data = await _client.rpc('record_session_payment', params: {
      'p_session_id': sessionId,
      'p_method': method,
      'p_amount': amount,
      'p_reference': reference,
      'p_tendered': tendered,
      'p_note': note,
    });
    return _asSession(data);
  }

  /// What a guest owes for the chosen dishes.
  Future<ItemsQuote> quoteItems(String sessionId, List<String> lineIds) async {
    if (lineIds.isEmpty) return const ItemsQuote();
    final data = await _client.rpc('quote_items_payment', params: {
      'p_session_id': sessionId,
      'p_line_ids': lineIds,
    });
    return ItemsQuote.parse(data);
  }

  Future<SessionView> payItems(
    String sessionId,
    List<String> lineIds, {
    required String method,
    String? reference,
    double? tendered,
    String? note,
  }) async {
    final data = await _client.rpc('record_items_payment', params: {
      'p_session_id': sessionId,
      'p_line_ids': lineIds,
      'p_method': method,
      'p_reference': reference,
      'p_tendered': tendered,
      'p_note': note,
    });
    return _asSession(data);
  }

  // ---- requests and waiter ---------------------------------------------------------------------

  Future<void> updateRequest(String id, String status) async {
    await _client.rpc('update_service_request', params: {'p_id': id, 'p_status': status});
  }

  Future<List<ServiceRequestInfo>> requests(String branchId) async {
    final data = await _client.rpc('list_service_requests', params: {'p_branch_id': branchId});
    if (data is! List) return const <ServiceRequestInfo>[];
    return [
      for (final row in data.whereType<Map>())
        ServiceRequestInfo.fromJson(Map<String, dynamic>.from(row)),
    ];
  }

  Future<WaiterBoard> waiterBoard(String branchId) async {
    final data = await _client.rpc('get_waiter_board', params: {'p_branch_id': branchId});
    final board = WaiterBoard.tryParse(data);
    if (board == null) throw const AppException('You do not have access to the waiter board.');
    return board;
  }

  Future<List<WaiterRow>> waiterPerformance(
    String businessId, {
    String? branchId,
    required DateTime from,
    required DateTime to,
  }) async {
    final data = await _client.rpc('get_waiter_performance', params: {
      'p_business_id': businessId,
      'p_branch_id': branchId,
      'p_from': from.toUtc().toIso8601String(),
      'p_to': to.toUtc().toIso8601String(),
    });
    final rows = WaiterRow.tryParseList(data);
    if (rows == null) throw const AppException('You do not have access to waiter numbers.');
    return rows;
  }

  static String? _blankToNull(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

final tablesRepositoryProvider = Provider<TablesRepository>(
  (ref) => TablesRepository(ref.watch(supabaseClientProvider)),
);
