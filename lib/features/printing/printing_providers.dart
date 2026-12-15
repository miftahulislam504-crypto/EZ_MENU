import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import 'printing_models.dart';
import 'printing_repository.dart';

/// Printers and stations of the branch being worked on. Null when no branch is
/// selected.
final printersProvider = FutureProvider.autoDispose<PrintersView?>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  return ref.watch(printingRepositoryProvider).printers(branch.id);
});

/// The print queue of the branch being worked on. The argument is the status
/// the list is limited to (null for all). It reads again every 10 seconds
/// while the queue screen is open.
final printJobsProvider =
    FutureProvider.autoDispose.family<PrintJobsView?, String?>((ref, status) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  final timer = Timer.periodic(const Duration(seconds: 10), (_) => ref.invalidateSelf());
  ref.onDispose(timer.cancel);
  return ref.watch(printingRepositoryProvider).jobs(branch.id, status: status);
});
