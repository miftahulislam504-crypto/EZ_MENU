import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logic/access.dart';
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

/// Makes or changes a role of the restaurant: a name, the built-in role it
/// starts from, and one switch for every permission.
class RoleEditorScreen extends ConsumerWidget {
  const RoleEditorScreen({super.key, this.roleId});

  /// Null when a new role is being made.
  final String? roleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = roleId == null ? 'New role' : 'Edit role';
    final permissions = ref.watch(orderPermissionsProvider);
    if (!permissions.known) return AppPage(title: title, scroll: false, body: const LoadingView());
    if (!permissions.canManageStaff) {
      return SettingsLocked(
        title: title,
        heading: 'Only people who manage staff can open this',
        message: 'Ask the owner or an admin to change roles.',
      );
    }
    final async = ref.watch(staffDirectoryProvider);
    return AsyncValueView<StaffDirectory>(
      value: async,
      onRetry: () => ref.invalidate(staffDirectoryProvider),
      loading: AppPage(title: title, scroll: false, body: const LoadingView()),
      data: (directory) {
        final role = roleId == null ? null : directory.role(roleId!);
        if (roleId != null && role == null) {
          return AppPage(
            title: title,
            scroll: false,
            body: const EmptyState(
              icon: Icons.admin_panel_settings_outlined,
              title: 'This role no longer exists',
              message: 'It may have been deleted. Go back to the roles list.',
            ),
          );
        }
        return _RoleForm(key: ValueKey(roleId ?? 'new'), role: role, directory: directory);
      },
    );
  }
}

class _RoleForm extends ConsumerStatefulWidget {
  const _RoleForm({super.key, required this.role, required this.directory});

  final StaffRole? role;
  final StaffDirectory directory;

  @override
  ConsumerState<_RoleForm> createState() => _RoleFormState();
}

class _RoleFormState extends ConsumerState<_RoleForm> {
  late final TextEditingController _name = TextEditingController(text: widget.role?.name ?? '');
  late final TextEditingController _description = TextEditingController(text: widget.role?.description ?? '');
  late String _base = widget.role?.baseRole ?? MemberRole.waiter;
  late Set<String> _perms = widget.role?.permissions.toSet() ??
      permissionsForBase(MemberRole.waiter, widget.directory.callerPermissions);
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _changeBase(String base) {
    setState(() {
      _base = base;
      // A new role takes the defaults of the role it starts from. An existing role
      // keeps the permissions it has.
      if (widget.role == null) {
        _perms = permissionsForBase(base, widget.directory.callerPermissions);
      } else if (base != MemberRole.kitchen) {
        _perms = {..._perms, Perm.ordersOperate};
      }
    });
  }

  Future<void> _save() async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null || _saving) return;
    final problem = roleNameProblem(_name.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await ref.read(staffRepositoryProvider).saveRole(
            businessId,
            id: widget.role?.id,
            name: _name.text,
            description: _description.text,
            baseRole: _base,
            permissions: Perm.clean(_perms),
          );
      ref.invalidate(staffDirectoryProvider);
      ref.refreshAccess();
      if (!mounted) return;
      showToast(context, widget.role == null ? 'Role created.' : 'Role saved.');
      context.pop();
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _delete() async {
    final role = widget.role;
    if (role == null) return;
    final ok = await confirmAction(
      context,
      title: 'Delete the role ${role.name}?',
      message: 'This cannot be undone.',
      confirmLabel: 'Delete role',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _saving = true);
    try {
      await ref.read(staffRepositoryProvider).deleteRole(role.id);
      ref.invalidate(staffDirectoryProvider);
      if (!mounted) return;
      showToast(context, 'Role deleted.');
      context.pop();
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, friendlyError(error), isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final role = widget.role;
    final have = widget.directory.callerPermissions;
    final palette = context.palette;
    final beyond = role == null ? const <String>[] : missingPermissions(have, role.permissions);

    return AppPage(
      title: role == null ? 'New role' : 'Edit role',
      subtitle: role?.name,
      bottomBar: StickyActionBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.sm),
                child: Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
              ),
            AppButton(
              label: role == null ? 'Create role' : 'Save changes',
              expand: true,
              loading: _saving,
              onPressed: _save,
            ),
          ],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'Role',
            children: [
              AppTextField(
                label: 'Name',
                controller: _name,
                maxLength: 40,
                textCapitalization: TextCapitalization.words,
                prefixIcon: Icons.badge_outlined,
              ),
              AppTextField(
                label: 'Description',
                optional: true,
                controller: _description,
                maxLength: 200,
                textCapitalization: TextCapitalization.sentences,
              ),
              SelectField<String>(
                label: 'Starts from',
                value: _base,
                options: [
                  for (final r in assignableBuiltInRoles)
                    SelectOption<String>(value: r, label: MemberRole.label(r), subtitle: roleBlurb(r)),
                ],
                onChanged: (value) {
                  if (value != null) _changeBase(value);
                },
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          if (beyond.isNotEmpty) ...[
            Text(
              'This role has permissions you do not have yourself (${beyond.map(Perm.label).join(', ')}). You cannot save changes until they are switched off.',
              style: context.textStyles.bodySmall?.copyWith(color: palette.warning),
            ),
            const SizedBox(height: Sp.lg),
          ],
          for (final group in Perm.groups) ...[
            FormSection(
              title: group.title,
              children: [
                for (final key in group.keys)
                  SwitchRow(
                    title: Perm.label(key),
                    subtitle: have.contains(key)
                        ? Perm.description(key)
                        : '${Perm.description(key)} You do not have this yourself, so you cannot give it.',
                    value: _perms.contains(key),
                    onChanged: (have.contains(key) || _perms.contains(key))
                        ? (on) => setState(() {
                              _perms = togglePermission(_perms, key, on, baseRole: _base);
                            })
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: Sp.lg),
          ],
          if (role != null) ...[
            if (role.members > 0)
              Text(
                role.members == 1
                    ? '1 person has this role. Move them to another role before deleting it.'
                    : '${role.members} people have this role. Move them to another role before deleting it.',
                style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
              )
            else
              AppButton(
                label: 'Delete role',
                icon: Icons.delete_outline_rounded,
                kind: AppButtonKind.danger,
                expand: true,
                onPressed: _saving ? null : _delete,
              ),
          ],
        ],
      ),
    );
  }
}
