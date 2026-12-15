import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'export_models.dart';

/// What the export centre reads from the database: the tax summary and the two ledgers. The other
/// datasets reuse the report and insight repositories. Every call goes through a database function that
/// checks `reports.view` and leaves out branches the person cannot see.
///
/// Every method throws on failure; screens show the message with `friendlyError`.
class ExportRepository {
  ExportRepository(this._client);

  final SupabaseClient _client;

  Map<String, dynamic> _period(String businessId, String? branchId, DateTime from, DateTime to) => {
        'p_business_id': businessId,
        'p_branch_id': branchId,
        'p_from': from.toUtc().toIso8601String(),
        'p_to': to.toUtc().toIso8601String(),
      };

  Never _unreadable() => throw const AppException('The numbers came back in a form the app could not read. Try again.');

  Future<TaxSummary> taxSummary(String businessId, String? branchId, DateTime from, DateTime to) async {
    final data = await _client.rpc('get_tax_summary', params: _period(businessId, branchId, from, to));
    return TaxSummary.tryParse(data) ?? _unreadable();
  }

  /// One page of orders. [offset] rows in, at most [limit] (1000 at most).
  Future<LedgerPage<OrderLedgerRow>> ordersPage(
    String businessId,
    String? branchId,
    DateTime from,
    DateTime to,
    int offset,
    int limit,
  ) async {
    final data = await _client.rpc(
      'get_orders_ledger',
      params: {..._period(businessId, branchId, from, to), 'p_limit': limit, 'p_offset': offset},
    );
    return LedgerPage.tryParse<OrderLedgerRow>(data, OrderLedgerRow.fromJson) ?? _unreadable();
  }

  /// One page of order lines.
  Future<LedgerPage<LineLedgerRow>> linesPage(
    String businessId,
    String? branchId,
    DateTime from,
    DateTime to,
    int offset,
    int limit,
  ) async {
    final data = await _client.rpc(
      'get_order_lines_ledger',
      params: {..._period(businessId, branchId, from, to), 'p_limit': limit, 'p_offset': offset},
    );
    return LedgerPage.tryParse<LineLedgerRow>(data, LineLedgerRow.fromJson) ?? _unreadable();
  }
}

final exportRepositoryProvider = Provider<ExportRepository>(
  (ref) => ExportRepository(ref.watch(supabaseClientProvider)),
);
