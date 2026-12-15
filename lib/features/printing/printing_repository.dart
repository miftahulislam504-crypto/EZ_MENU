import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'printing_logic.dart';
import 'printing_models.dart';

/// What the printer screens, the print queue and the print agent read and
/// change. Every call goes through a database function that checks the
/// person's role and branch.
///
/// Every method throws on failure; screens show the message with
/// `friendlyError`.
class PrintingRepository {
  PrintingRepository(this._client);

  final SupabaseClient _client;

  /// The code of an answer such as `{error: not_allowed}`, or null.
  static String? _errorCode(Object? raw) {
    if (raw is! Map) return null;
    final error = raw['error'];
    return error is String && error.isNotEmpty ? error : null;
  }

  static AppException _denied(Object? raw) {
    final code = _errorCode(raw);
    if (code == 'not_allowed') {
      return const AppException('You do not have access to printing for this branch.');
    }
    return const AppException('Printing could not be loaded. Try again.');
  }

  // ---- printers ---------------------------------------------------------------------------

  Future<PrintersView> printers(String branchId) async {
    final data = await _client.rpc('list_printers', params: {'p_branch_id': branchId});
    final view = PrintersView.tryParse(data);
    if (view == null) throw _denied(data);
    return view;
  }

  /// Adds a printer, or changes it when the draft has an id. Returns it.
  Future<Printer?> savePrinter(String branchId, PrinterDraft draft) async {
    final data = await _client.rpc('save_printer', params: draft.rpcParams(branchId));
    return Printer.tryParse(data);
  }

  Future<void> deletePrinter(String printerId) async {
    await _client.rpc('delete_printer', params: {'p_printer_id': printerId});
  }

  Future<void> setPrinterActive(String printerId, bool active) async {
    await _client.rpc('set_printer_active', params: {'p_printer_id': printerId, 'p_active': active});
  }

  /// Tells the server whether a connection test reached the printer.
  Future<void> reportPrinterCheck(String printerId, bool ok, {String? error}) async {
    await _client.rpc('report_printer_check', params: {
      'p_printer_id': printerId,
      'p_ok': ok,
      'p_error': error,
    });
  }

  // ---- jobs -------------------------------------------------------------------------------

  /// Puts a kitchen ticket or a receipt of an order in the queue of a printer.
  /// [kind] is `kitchen_ticket` or `receipt`.
  Future<PrintJob?> enqueuePrint(String orderId, String printerId, String kind) async {
    final data = await _client.rpc('enqueue_print', params: {
      'p_order_id': orderId,
      'p_printer_id': printerId,
      'p_kind': kind,
    });
    return PrintJob.tryParse(data);
  }

  Future<PrintJob?> enqueueTestPrint(String printerId) async {
    final data = await _client.rpc('enqueue_test_print', params: {'p_printer_id': printerId});
    return PrintJob.tryParse(data);
  }

  /// Recent jobs of a branch, optionally of one status.
  Future<PrintJobsView> jobs(String branchId, {String? status, int limit = 50}) async {
    final data = await _client.rpc('list_print_jobs', params: {
      'p_branch_id': branchId,
      'p_status': status,
      'p_limit': limit,
    });
    final view = PrintJobsView.tryParse(data);
    if (view == null) throw _denied(data);
    return view;
  }

  Future<void> retryJob(String jobId) async {
    await _client.rpc('retry_print_job', params: {'p_job_id': jobId});
  }

  Future<void> cancelJob(String jobId) async {
    await _client.rpc('cancel_print_job', params: {'p_job_id': jobId});
  }

  // ---- the print agent --------------------------------------------------------------------

  /// Takes up to [limit] waiting jobs for this device to print.
  Future<List<ClaimedJob>> claim(String branchId, int limit, List<String> connections) async {
    final data = await _client.rpc('claim_print_jobs', params: {
      'p_branch_id': branchId,
      'p_limit': limit,
      'p_connections': connections,
    });
    if (_errorCode(data) != null) throw _denied(data);
    return ClaimedJob.parseAll(data);
  }

  /// Reports the result of a job taken with [claim].
  Future<void> complete(String jobId, bool ok, String? error) async {
    await _client.rpc('complete_print_job', params: {
      'p_job_id': jobId,
      'p_ok': ok,
      'p_error': error == null ? null : describePrintError(error),
    });
  }
}

final printingRepositoryProvider = Provider<PrintingRepository>(
  (ref) => PrintingRepository(ref.watch(supabaseClientProvider)),
);
