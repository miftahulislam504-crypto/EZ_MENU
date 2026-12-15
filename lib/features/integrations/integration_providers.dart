import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import 'integration_models.dart';
import 'integration_repository.dart';

/// The connections of the business. Null when no business is selected.
final integrationListProvider = FutureProvider.autoDispose<IntegrationList?>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return null;
  return ref.watch(integrationRepositoryProvider).list(businessId);
});

/// One connection with its health, counts, branch links and last sync.
final integrationDetailProvider = FutureProvider.autoDispose.family<IntegrationDetail, String>(
  (ref, connectionId) => ref.watch(integrationRepositoryProvider).get(connectionId),
);

/// The sync history of a connection, newest first.
final syncLogProvider = FutureProvider.autoDispose.family<SyncLogPage, String>(
  (ref, connectionId) => ref.watch(integrationRepositoryProvider).listSyncLog(connectionId, limit: 100),
);
