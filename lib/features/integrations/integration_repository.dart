import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import 'integration_models.dart';
import 'integrations_logic.dart';

/// What the integration screens read and change. Every call goes through a database function that
/// checks the person's permission. Secrets are only ever written: no call here returns one, except
/// the inbound key, which is returned once when it is created.
///
/// Every method throws on failure; screens show the message with `friendlyError`.
class IntegrationRepository {
  IntegrationRepository(this._client);

  final SupabaseClient _client;

  Never _fail(Object? data) => throw AppException(integrationErrorText(integrationErrorCode(data) ?? ''));

  Future<IntegrationList> list(String businessId) async {
    final data = await _client.rpc('list_integrations', params: {'p_business_id': businessId});
    return IntegrationList.tryParse(data) ?? _fail(data);
  }

  Future<IntegrationDetail> get(String connectionId) async {
    final data = await _client.rpc('get_integration', params: {'p_connection_id': connectionId});
    return IntegrationDetail.tryParse(data) ?? _fail(data);
  }

  /// Adds a connection, or changes it when the draft has an id. Returns the id.
  Future<String> save(String businessId, IntegrationDraft draft) async {
    final data = await _client.rpc('save_integration', params: draft.rpcParams(businessId));
    if (data is Map && data['id'] != null) return data['id'].toString();
    _fail(data);
  }

  /// Stores an API key and a signing secret. A blank value keeps what is stored.
  Future<void> saveCredentials(String connectionId, {String? apiKey, String? signingSecret}) async {
    await _client.rpc('save_integration_credentials', params: {
      'p_connection_id': connectionId,
      'p_api_key': apiKey == null || apiKey.trim().isEmpty ? null : apiKey.trim(),
      'p_signing_secret': signingSecret == null || signingSecret.trim().isEmpty ? null : signingSecret.trim(),
    });
  }

  /// Creates a new inbound key and returns it. It is shown once and cannot be read again.
  Future<String> rotateInboundKey(String connectionId) async {
    final data = await _client.rpc('rotate_inbound_key', params: {'p_connection_id': connectionId});
    if (data is Map && data['key'] is String) return data['key'] as String;
    _fail(data);
  }

  /// `connected` or `paused`.
  Future<void> setStatus(String connectionId, String status) async {
    await _client.rpc('set_integration_status', params: {'p_connection_id': connectionId, 'p_status': status});
  }

  Future<void> delete(String connectionId) async {
    await _client.rpc('delete_integration', params: {'p_connection_id': connectionId});
  }

  /// Links a branch to the id it has in the other system. An empty id removes the link. Returns how
  /// many held back events can be retried now.
  Future<int> saveBranchMap(String connectionId, String branchId, String externalId) async {
    final data = await _client.rpc('save_branch_map', params: {
      'p_connection_id': connectionId,
      'p_branch_id': branchId,
      'p_external_branch_id': externalId.trim().isEmpty ? null : externalId.trim(),
    });
    if (data is Map && data['retryable_events'] is num) return (data['retryable_events'] as num).toInt();
    return 0;
  }

  Future<ItemMapPage> listItemMap(
    String connectionId, {
    String? search,
    String filter = 'all',
    int limit = 50,
    int offset = 0,
  }) async {
    final text = search?.trim() ?? '';
    final data = await _client.rpc('list_item_map', params: {
      'p_connection_id': connectionId,
      'p_search': text.isEmpty ? null : text,
      'p_limit': limit,
      'p_offset': offset,
      'p_filter': filter,
    });
    return ItemMapPage.tryParse(data) ?? _fail(data);
  }

  Future<void> saveItemMap(String connectionId, String itemId, String externalProductId, String? externalSku) async {
    await _client.rpc('save_item_map', params: {
      'p_connection_id': connectionId,
      'p_item_id': itemId,
      'p_external_product_id': externalProductId.trim(),
      'p_external_sku': externalSku == null || externalSku.trim().isEmpty ? null : externalSku.trim(),
    });
  }

  Future<void> deleteItemMap(String connectionId, String itemId) async {
    await _client.rpc('delete_item_map', params: {'p_connection_id': connectionId, 'p_item_id': itemId});
  }

  /// Imports one chunk of a mapping file.
  Future<ImportReport> importItemMap(String connectionId, List<MappingRow> rows, {required bool overwrite}) async {
    final data = await _client.rpc('import_item_map', params: {
      'p_connection_id': connectionId,
      'p_rows': [for (final r in rows) r.toJson()],
      'p_overwrite': overwrite,
    });
    return ImportReport.tryParse(data) ?? _fail(data);
  }

  Future<EventPage> listEvents(String connectionId, {String? status, int limit = 50, int offset = 0}) async {
    final data = await _client.rpc('list_integration_events', params: {
      'p_connection_id': connectionId,
      'p_status': status,
      'p_limit': limit,
      'p_offset': offset,
    });
    return EventPage.tryParse(data) ?? _fail(data);
  }

  Future<void> retryEvent(String eventId) async {
    await _client.rpc('retry_integration_event', params: {'p_event_id': eventId});
  }

  /// Puts every failed event back in the queue. Returns how many were queued and how many still wait
  /// for a branch to be linked.
  Future<({int queued, int stillWaiting})> retryFailed(String connectionId) async {
    final data = await _client.rpc('retry_failed_events', params: {'p_connection_id': connectionId});
    if (data is Map) {
      final queued = data['queued'];
      final waiting = data['still_waiting'];
      return (
        queued: queued is num ? queued.toInt() : 0,
        stillWaiting: waiting is num ? waiting.toInt() : 0,
      );
    }
    return (queued: 0, stillWaiting: 0);
  }

  Future<void> skipEvent(String eventId) async {
    await _client.rpc('skip_integration_event', params: {'p_event_id': eventId});
  }

  Future<SyncLogPage> listSyncLog(String connectionId, {int limit = 50, int offset = 0}) async {
    final data = await _client.rpc('list_sync_log', params: {
      'p_connection_id': connectionId,
      'p_limit': limit,
      'p_offset': offset,
    });
    return SyncLogPage.tryParse(data) ?? _fail(data);
  }

  /// Queues a test event. It is sent by the same sender as real events.
  Future<void> sendTest(String connectionId) async {
    await _client.rpc('send_test_event', params: {'p_connection_id': connectionId});
  }

  /// Sends every chunk of a mapping file and merges the answers. [onProgress] gets the rows done so
  /// far. The chunks are sent one after the other.
  Future<ImportReport> importAll(
    String connectionId,
    List<MappingRow> rows, {
    required bool overwrite,
    void Function(int done, int total)? onProgress,
  }) async {
    final chunks = chunkRows(rows);
    final reports = <ImportReport>[];
    final offsets = <int>[];
    var sent = 0;
    for (final chunk in chunks) {
      offsets.add(sent);
      reports.add(await importItemMap(connectionId, chunk, overwrite: overwrite));
      sent += chunk.length;
      onProgress?.call(sent, rows.length);
    }
    return mergeReports(reports, offsets: offsets);
  }
}

final integrationRepositoryProvider = Provider<IntegrationRepository>(
  (ref) => IntegrationRepository(ref.watch(supabaseClientProvider)),
);
