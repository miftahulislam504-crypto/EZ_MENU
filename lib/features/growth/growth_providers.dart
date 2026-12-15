import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';

/// The currency code of the business on screen (BDT until it has loaded).
final businessCurrencyProvider = Provider<String>(
  (ref) => ref.watch(currentBusinessProvider).valueOrNull?.currency ?? 'BDT',
);
