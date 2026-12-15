import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import 'team_models.dart';

export 'team_models.dart';

/// Everyone of the current business, active people only.
final teamProvider = FutureProvider<List<TeamMember>>((ref) async {
  final businessId = ref.watch(currentBusinessIdProvider);
  if (businessId == null) return const <TeamMember>[];
  final data = await ref
      .watch(supabaseClientProvider)
      .rpc('list_team', params: {'p_business_id': businessId, 'p_include_inactive': false});
  if (data is! List) return const <TeamMember>[];
  return [
    for (final row in data.whereType<Map>()) TeamMember.fromJson(Map<String, dynamic>.from(row)),
  ];
});
