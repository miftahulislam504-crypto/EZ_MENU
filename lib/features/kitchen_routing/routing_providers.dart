import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import 'routing_models.dart';
import 'routing_repository.dart';

/// Stations, routing rules, categories and dishes of the branch being worked
/// on. Null when no branch is selected.
final stationRoutingProvider = FutureProvider.autoDispose<StationRoutingView?>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  return ref.watch(routingRepositoryProvider).load(branch.id);
});
