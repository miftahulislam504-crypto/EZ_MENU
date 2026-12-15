import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/session/session_providers.dart';

/// Moves the dashboard to another business and returns to its home screen, so every screen starts
/// from the new business. Does nothing when it is already the current one.
///
/// It reads the provider container instead of a widget reference, so it still works when the
/// widget that started it has been replaced by the time it finishes.
Future<void> switchToBrand(BuildContext context, String businessId) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(currentBusinessIdProvider) == businessId) return;
  await container.read(selectedBusinessIdProvider.notifier).select(businessId);
  if (context.mounted) context.go(AppRoutes.home);
}
