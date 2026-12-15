import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/supabase/supabase_providers.dart';
import '../../core/widgets/widgets.dart';
import '../order_settings/widgets/settings_fields.dart' show SettingsLocked;
import '../ordering/order_labels.dart';
import '../orders/order_board_controller.dart';
import '../orders/order_permissions.dart' show MemberRole;
import 'staff_logic.dart';
import 'staff_models.dart';
import 'staff_providers.dart';
import 'staff_repository.dart';
import 'widgets/branch_access.dart';
import 'widgets/role_picker.dart';

/// One person of the team: their role, branches, note and access.
class StaffMemberScreen extends ConsumerWidget {
  const StaffMemberScreen({super.key, required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const title = 'Team member';
    final permissions = ref.watch(orderPermissionsProvider);
    if (!permissions.known) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!permissions.canManageStaff) {
      return const SettingsLocked(
        title: title,
        heading: 'Only people who manage staff can open this',
        message: 'Ask the owner or an admin to change a team member.',
      );
    }
    final async = ref.watch(staffDirectoryProvider);
    return AsyncValueView<StaffDirectory>(
      value: async,
      onRetry: () => ref.invalidate(staffDirectoryProvider),
      loading: const AppPage(title: title, scroll: false, body: LoadingView()),
      data: (directory) {
        final member = directory.member(userId);
        if (member == null) {
          return const AppPage(
            title: title,
            scroll: false,
            body: EmptyState(
              icon: Icons.person_off_outlined,
              title: 'This person is not on your team',
              message: 'They may have been removed. Go back to the team list.',
            ),
          );
        }
        return _MemberForm(key: ValueKey(member.userId), member: member, directory: directory);
      },
    );
  }
}

class _MemberForm extends ConsumerStatefulWidget {
  const _MemberForm({super.key, required this.member, required this.directory});

  final StaffMember member;
  final StaffDirectory directory;

  @override
  ConsumerState<_MemberForm> createState() => _MemberFormState();
}

class _MemberFormState extends ConsumerState<_MemberForm> {
  late final TextEditingController _note = TextEditingController(text: widget.member.note ?? '');
  late String? _roleKey = _currentKey();
  late List<String> _branchIds = [...widget.member.branchIds];
  bool _saving = false;
  bool _working = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  String? _currentKey() {
    final m = widget.member;
    final choice = choiceFor(roleChoices(widget.directory), role: m.role, customRoleId: m.customRoleId);
    return choice?.key ?? m.role;
  }

  bool get _roleChanged => _roleKey != _currentKey();

  bool get _branchesChanged {
    final a = {...widget.member.branchIds};
    final b = {..._branchIds};
    return a.length != b.length || !a.containsAll(b);
  }

  bool get _noteChanged => _note.text.trim() != (widget.member.note ?? '');

  bool get _dirty => _roleChanged || _branchesChanged || _noteChanged;

  /// Runs a change and then reloads the team. Shows the message on success.
  Future<bool> _apply(Future<void> Function() action, String done) async {
    setState(() => _working = true);
    try {
      await action();
      ref.invalidate(staffDirectoryProvider);
      if (mounted) showToast(context, done);
      return true;
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
      return false;
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _save() async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null || _saving) return;
    final choices = roleChoices(widget.directory);
    RoleChoice? choice;
    if (_roleChanged) {
      for (final c in choices) {
        if (c.key == _roleKey) choice = c;
      }
    }
    setState(() => _saving = true);
    try {
      await ref.read(staffRepositoryProvider).updateMember(
            businessId,
            widget.member.userId,
            role: choice?.role,
            customRoleId: choice?.custom?.id,
            branchIds: _branchesChanged ? _branchIds : null,
            note: _noteChanged ? _note.text.trim() : null,
          );
      ref.invalidate(staffDirectoryProvider);
      if (mounted) showToast(context, 'Changes saved.');
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _setActive(bool active) async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final member = widget.member;
    if (!active) {
      final ok = await confirmAction(
        context,
        title: 'Remove access for ${member.name}?',
        message: 'They are signed out and can no longer open the restaurant. You can give access back later.',
        confirmLabel: 'Remove access',
        destructive: true,
      );
      if (!ok) return;
    }
    await _apply(
      () => ref.read(staffRepositoryProvider).updateMember(businessId, member.userId, isActive: active),
      active ? 'Access given back.' : 'Access removed.',
    );
  }

  Future<void> _signOut() async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final ok = await confirmAction(
      context,
      title: 'Sign ${widget.member.name} out everywhere?',
      message: 'They are signed out of every device and their PIN is removed. They sign in again with their password.',
      confirmLabel: 'Sign out',
    );
    if (!ok) return;
    await _apply(
      () => ref.read(staffRepositoryProvider).signOutEverywhere(businessId, widget.member.userId),
      'Signed out of every device.',
    );
  }

  Future<void> _resetPin() async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final ok = await confirmAction(
      context,
      title: 'Remove the PIN of ${widget.member.name}?',
      message: 'They can set a new PIN themselves.',
      confirmLabel: 'Remove PIN',
    );
    if (!ok) return;
    await _apply(
      () => ref.read(staffRepositoryProvider).resetPin(businessId, widget.member.userId),
      'PIN removed.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final member = widget.member;
    final directory = widget.directory;
    final palette = context.palette;
    final callerId = ref.watch(currentUserIdProvider);
    final branches = ref.watch(accessibleBranchesProvider).valueOrNull ?? const [];
    final choices = roleChoices(directory);
    final why = whyCannotEdit(
      member: member,
      callerPermissions: directory.callerPermissions,
      callerId: callerId,
      memberCustomRole: member.customRoleId == null ? null : directory.role(member.customRoleId!),
    );
    final locked = why != null;
    final names = {for (final b in branches) b.id: b.name};

    return AppPage(
      title: member.name,
      subtitle: member.roleName ?? MemberRole.label(member.role),
      bottomBar: locked
          ? null
          : StickyActionBar(
              child: AppButton(
                label: 'Save changes',
                expand: true,
                loading: _saving,
                onPressed: _dirty && !_working ? _save : null,
              ),
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListGroup(
            children: [
              ListRow(
                leading: const IconBadge(Icons.mail_outline_rounded),
                title: member.email ?? 'No email',
                subtitle: 'Email',
                showChevron: false,
              ),
              if ((member.phone ?? '').isNotEmpty)
                ListRow(
                  leading: const IconBadge(Icons.phone_outlined),
                  title: member.phone!,
                  subtitle: 'Mobile number',
                  showChevron: false,
                ),
              ListRow(
                leading: const IconBadge(Icons.event_outlined),
                title: member.joinedAt == null ? 'Unknown' : formatDay(member.joinedAt!),
                subtitle: 'Joined',
                trailing: member.isActive
                    ? const StatusPill('Active', tone: PillTone.success)
                    : const StatusPill('No access', tone: PillTone.danger),
                showChevron: false,
              ),
              ListRow(
                leading: const IconBadge(Icons.lock_outline_rounded),
                title: member.pinSet ? 'PIN lock is on' : 'No PIN lock',
                subtitle: 'Screen lock on shared devices',
                showChevron: false,
              ),
            ],
          ),
          if (locked) ...[
            const SizedBox(height: Sp.lg),
            _Notice(why),
          ] else ...[
            const SizedBox(height: Sp.xl),
            FormSection(
              title: 'Role',
              children: [
                RolePicker(
                  choices: choices,
                  selectedKey: _roleKey,
                  enabled: member.isActive,
                  onChanged: (choice) => setState(() => _roleKey = choice.key),
                ),
              ],
            ),
            const SizedBox(height: Sp.lg),
            FormSection(
              title: 'Branches',
              subtitle: _branchesChanged ? null : branchScopeText(member.branchIds, names),
              children: [
                BranchAccess(
                  branches: branches,
                  selected: _branchIds,
                  enabled: member.isActive,
                  onChanged: (ids) => setState(() => _branchIds = ids),
                ),
              ],
            ),
            const SizedBox(height: Sp.lg),
            FormSection(
              title: 'Note',
              subtitle: 'Only people who manage staff see this.',
              children: [
                AppTextField(
                  label: 'Note',
                  optional: true,
                  controller: _note,
                  maxLength: 200,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
            const SizedBox(height: Sp.xl),
            const SectionTitle('Access'),
            if (member.isActive) ...[
              if (member.pinSet)
                AppButton(
                  label: 'Remove their PIN',
                  icon: Icons.lock_reset_rounded,
                  kind: AppButtonKind.secondary,
                  expand: true,
                  onPressed: _working ? null : _resetPin,
                ),
              if (member.pinSet) const SizedBox(height: Sp.sm),
              AppButton(
                label: 'Sign out of every device',
                icon: Icons.logout_rounded,
                kind: AppButtonKind.secondary,
                expand: true,
                onPressed: _working ? null : _signOut,
              ),
              const SizedBox(height: Sp.sm),
              AppButton(
                label: 'Remove access',
                icon: Icons.person_remove_outlined,
                kind: AppButtonKind.danger,
                expand: true,
                onPressed: _working ? null : () => _setActive(false),
              ),
            ] else
              AppButton(
                label: 'Give access back',
                icon: Icons.person_add_alt_1_rounded,
                expand: true,
                onPressed: _working ? null : () => _setActive(true),
              ),
            if (!member.isActive && member.deactivatedAt != null)
              Padding(
                padding: const EdgeInsets.only(top: Sp.sm),
                child: Text(
                  'Access was removed on ${formatDay(member.deactivatedAt!)}.',
                  style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: palette.muted),
          const SizedBox(width: Sp.md),
          Expanded(child: Text(text, style: context.textStyles.bodyMedium?.copyWith(color: palette.muted))),
        ],
      ),
    );
  }
}
