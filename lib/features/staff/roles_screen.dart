import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/access.dart';
import '../../core/widgets/widgets.dart';
import '../order_settings/widgets/settings_fields.dart' show SettingsLocked;
import '../orders/order_board_controller.dart';
import '../orders/order_permissions.dart' show MemberRole;
import 'staff_logic.dart';
import 'staff_models.dart';
import 'staff_providers.dart';
import 'widgets/permission_matrix.dart';

/// The roles of the restaurant: the built-in ones, the ones it made, and a
/// table that compares what each may do.
class RolesScreen extends ConsumerWidget {
  const RolesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const title = 'Roles';
    final permissions = ref.watch(orderPermissionsProvider);
    if (!permissions.known) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!permissions.canManageStaff) {
      return const SettingsLocked(
        title: title,
        heading: 'Only people who manage staff can open this',
        message: 'Ask the owner or an admin to change roles.',
      );
    }
    final async = ref.watch(staffDirectoryProvider);
    return AppPage(
      title: title,
      subtitle: 'What each kind of person may do',
      onRefresh: () async {
        ref.invalidate(staffDirectoryProvider);
        try {
          await ref.read(staffDirectoryProvider.future);
        } catch (_) {
          // The view shows the error.
        }
      },
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push(AppRoutes.roleNew),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New role'),
      ),
      body: AsyncValueView<StaffDirectory>(
        value: async,
        onRetry: () => ref.invalidate(staffDirectoryProvider),
        data: (directory) {
          final built = [MemberRole.owner, ...assignableBuiltInRoles];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle('Your roles'),
              if (directory.roles.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: Sp.sm),
                  child: Text(
                    'A role of your own starts from a built-in role. You then switch single permissions on or off, for example a waiter who may also give refunds.',
                    style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
                  ),
                )
              else
                ListGroup(
                  children: [
                    for (final role in directory.roles)
                      ListRow(
                        leading: const IconBadge(Icons.admin_panel_settings_outlined),
                        title: role.name,
                        subtitle: [
                          'Based on ${MemberRole.label(role.baseRole)}',
                          role.permissions.length == 1 ? '1 permission' : '${role.permissions.length} permissions',
                          role.members == 1 ? '1 person' : '${role.members} people',
                        ].join(', '),
                        onTap: () => context.push(AppRoutes.roleEdit(role.id)),
                      ),
                  ],
                ),
              const SizedBox(height: Sp.xl),
              const SectionTitle('Built-in roles'),
              ListGroup(
                children: [
                  for (final role in built)
                    ListRow(
                      leading: const IconBadge(Icons.badge_outlined),
                      title: MemberRole.label(role),
                      subtitle: roleBlurb(role),
                      showChevron: false,
                    ),
                ],
              ),
              const SizedBox(height: Sp.xl),
              const SectionTitle('Compare roles'),
              PermissionMatrix(
                columns: [
                  for (final role in built)
                    MatrixColumn(
                      MemberRole.label(role),
                      role == MemberRole.owner ? Perm.all.toSet() : roleDefaultPermissions(role),
                    ),
                  for (final role in directory.roles) MatrixColumn(role.name, role.permissions.toSet()),
                ],
              ),
              const SizedBox(height: 96),
            ],
          );
        },
      ),
    );
  }
}
