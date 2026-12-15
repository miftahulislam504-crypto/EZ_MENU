import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import 'stock_models.dart';
import 'stock_repository.dart';

/// The stock board of the selected branch. Null when no branch is selected.
final stockBoardProvider = FutureProvider.autoDispose<StockBoard?>((ref) async {
  final branch = ref.watch(selectedBranchProvider);
  if (branch == null) return null;
  return ref.watch(stockRepositoryProvider).board(branch.id);
});
