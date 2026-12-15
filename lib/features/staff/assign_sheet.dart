import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../orders/order_permissions.dart';
import 'team.dart';

/// The answer of the staff picker: a person, or nobody (clear the assignment).
class AssignChoice {
  const AssignChoice(this.userId);

  final String? userId;
}

/// Lets the person pick who looks after a table or an order. Returns null when
/// the sheet is dismissed, [AssignChoice] with a null id when "Nobody" is
/// chosen (only offered when [allowClear]).
Future<AssignChoice?> showAssignStaffSheet(
  BuildContext context, {
  required String branchId,
  required String title,
  String? currentUserId,
  bool allowClear = true,
}) {
  return showAppSheet<AssignChoice>(
    context,
    title: title,
    builder: (_) => _AssignList(branchId: branchId, currentUserId: currentUserId, allowClear: allowClear),
  );
}

class _AssignList extends ConsumerWidget {
  const _AssignList({required this.branchId, required this.currentUserId, required this.allowClear});

  final String branchId;
  final String? currentUserId;
  final bool allowClear;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final team = ref.watch(teamProvider);
    return team.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(Sp.xxl),
        child: LoadingView(),
      ),
      error: (error, _) => Padding(
        padding: const EdgeInsets.all(Sp.lg),
        child: ErrorState(
          message: friendlyError(error),
          onRetry: () => ref.invalidate(teamProvider),
        ),
      ),
      data: (members) {
        final people = assignableAt(members, branchId);
        return Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (people.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(Sp.lg),
                  child: Text('No one on the team works at this branch yet.'),
                )
              else
                ListGroup(
                  children: [
                    if (allowClear)
                      ListRow(
                        leading: const IconBadge(Icons.person_off_outlined),
                        title: 'Nobody',
                        subtitle: 'Clear the assignment',
                        trailing: currentUserId == null ? const Icon(Icons.check_rounded) : null,
                        onTap: () => Navigator.of(context).pop(const AssignChoice(null)),
                      ),
                    for (final m in people)
                      ListRow(
                        leading: const IconBadge(Icons.person_outline_rounded),
                        title: m.name,
                        subtitle: m.roleName ?? MemberRole.label(m.role),
                        trailing: m.userId == currentUserId ? const Icon(Icons.check_rounded) : null,
                        onTap: () => Navigator.of(context).pop(AssignChoice(m.userId)),
                      ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
