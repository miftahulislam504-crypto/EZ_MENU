import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../order_settings/widgets/settings_fields.dart' show SettingsLocked;
import '../orders/order_board_controller.dart';
import '../orders/order_permissions.dart' show MemberRole;
import 'staff_logic.dart';
import 'staff_models.dart';
import 'staff_providers.dart';
import 'staff_repository.dart';

/// The people who work for the restaurant, the invitations waiting for an
/// answer, and the way to roles and the activity log.
class StaffScreen extends ConsumerWidget {
  const StaffScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(staffDirectoryProvider);
    try {
      await ref.read(staffDirectoryProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _cancelInvite(BuildContext context, WidgetRef ref, StaffInvite invite) async {
    final ok = await confirmAction(
      context,
      title: 'Cancel this invitation?',
      message: '${invite.email} will not be able to join with it.',
      confirmLabel: 'Cancel invitation',
      cancelLabel: 'Keep it',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(staffRepositoryProvider).revokeInvite(invite.id);
      await _reload(ref);
      if (context.mounted) showToast(context, 'Invitation cancelled.');
    } catch (error) {
      if (context.mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const title = 'Team';
    final permissions = ref.watch(orderPermissionsProvider);
    if (!permissions.known) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!permissions.canManageStaff) {
      return const SettingsLocked(
        title: title,
        heading: 'Only people who manage staff can open this',
        message: 'Ask the owner or an admin to add people or change their roles.',
      );
    }

    final async = ref.watch(staffDirectoryProvider);
    final branches = ref.watch(accessibleBranchesProvider).valueOrNull ?? const [];
    final names = {for (final b in branches) b.id: b.name};

    return AppPage(
      title: title,
      subtitle: 'Who works here and what they can do',
      onRefresh: () => _reload(ref),
      actions: [
        IconButton(
          tooltip: 'Roles',
          icon: const Icon(Icons.admin_panel_settings_outlined),
          onPressed: () => context.push(AppRoutes.roles),
        ),
        IconButton(
          tooltip: 'Activity log',
          icon: const Icon(Icons.history_rounded),
          onPressed: () => context.push(AppRoutes.activityLog),
        ),
      ],
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push(AppRoutes.staffInvite),
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('Invite'),
      ),
      body: AsyncValueView<StaffDirectory>(
        value: async,
        onRetry: () => ref.invalidate(staffDirectoryProvider),
        data: (directory) {
          final active = [for (final m in directory.members) if (m.isActive) m];
          final off = [for (final m in directory.members) if (!m.isActive) m];
          final now = DateTime.now();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (directory.invites.isNotEmpty) ...[
                const SectionTitle('Waiting for an answer'),
                ListGroup(
                  children: [
                    for (final invite in directory.invites)
                      ListRow(
                        leading: const IconBadge(Icons.mail_outline_rounded),
                        title: invite.name ?? invite.email,
                        subtitle: [
                          if (invite.name != null) invite.email,
                          invite.roleName ?? MemberRole.label(invite.role),
                          inviteExpiryText(invite, now),
                        ].join(', '),
                        trailing: IconButton(
                          tooltip: 'Cancel invitation',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => _cancelInvite(context, ref, invite),
                        ),
                        showChevron: false,
                      ),
                  ],
                ),
                const SizedBox(height: Sp.xl),
              ],
              SectionTitle(active.length == 1 ? '1 person' : '${active.length} people'),
              ListGroup(
                children: [
                  for (final member in active) _MemberRow(member: member, names: names),
                ],
              ),
              if (off.isNotEmpty) ...[
                const SizedBox(height: Sp.xl),
                const SectionTitle('No longer have access'),
                ListGroup(
                  children: [
                    for (final member in off) _MemberRow(member: member, names: names),
                  ],
                ),
              ],
              const SizedBox(height: 96),
            ],
          );
        },
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({required this.member, required this.names});

  final StaffMember member;
  final Map<String, String> names;

  @override
  Widget build(BuildContext context) {
    return ListRow(
      leading: IconBadge(member.isOwner ? Icons.workspace_premium_outlined : Icons.person_outline_rounded),
      title: member.name,
      subtitle: memberLine(member, names),
      trailing: member.isActive && member.pinSet
          ? const StatusPill('PIN', tone: PillTone.neutral, icon: Icons.lock_outline_rounded)
          : null,
      onTap: () => context.push(AppRoutes.staffMember(member.userId)),
    );
  }
}
