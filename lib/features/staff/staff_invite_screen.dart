import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logic/bd_phone.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../order_settings/widgets/settings_fields.dart' show SettingsLocked;
import '../orders/order_board_controller.dart';
import 'staff_logic.dart';
import 'staff_models.dart';
import 'staff_providers.dart';
import 'staff_repository.dart';
import 'widgets/branch_access.dart';
import 'widgets/role_picker.dart';

/// Invites someone by email. They join the team when they sign up or sign in
/// with the same email.
class StaffInviteScreen extends ConsumerStatefulWidget {
  const StaffInviteScreen({super.key});

  @override
  ConsumerState<StaffInviteScreen> createState() => _StaffInviteScreenState();
}

class _StaffInviteScreenState extends ConsumerState<StaffInviteScreen> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  String? _roleKey;
  List<String> _branchIds = const <String>[];
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _send(StaffDirectory directory) async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null || _saving) return;
    final choices = roleChoices(directory);
    final problem = inviteProblem(email: _email.text, roleKey: _roleKey);
    final phone = _phone.text.trim();
    final phoneProblem = phone.isNotEmpty && !BdPhone.isValid(phone) ? 'The mobile number should look like 01XXXXXXXXX.' : null;
    if (problem != null || phoneProblem != null) {
      setState(() => _error = problem ?? phoneProblem);
      return;
    }
    final choice = choices.firstWhere((c) => c.key == _roleKey);
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await ref.read(staffRepositoryProvider).invite(
            businessId,
            email: _email.text,
            name: _name.text,
            phone: phone,
            role: choice.role,
            customRoleId: choice.custom?.id,
            branchIds: _branchIds,
          );
      ref.invalidate(staffDirectoryProvider);
      if (!mounted) return;
      showToast(context, 'Invitation saved for ${_email.text.trim()}.');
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

  @override
  Widget build(BuildContext context) {
    const title = 'Invite someone';
    final permissions = ref.watch(orderPermissionsProvider);
    if (!permissions.known) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!permissions.canManageStaff) {
      return const SettingsLocked(
        title: title,
        heading: 'Only people who manage staff can invite',
        message: 'Ask the owner or an admin to add people.',
      );
    }
    final async = ref.watch(staffDirectoryProvider);
    final branches = ref.watch(accessibleBranchesProvider).valueOrNull ?? const [];
    final palette = context.palette;

    return AsyncValueView<StaffDirectory>(
      value: async,
      onRetry: () => ref.invalidate(staffDirectoryProvider),
      loading: const AppPage(title: title, scroll: false, body: LoadingView()),
      data: (directory) {
        final choices = roleChoices(directory);
        return AppPage(
          title: title,
          subtitle: 'They join when they sign in with this email',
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
                  label: 'Send invitation',
                  icon: Icons.send_rounded,
                  expand: true,
                  loading: _saving,
                  onPressed: () => _send(directory),
                ),
              ],
            ),
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FormSection(
                title: 'Who',
                subtitle: 'The email must be the one they use to sign up or sign in.',
                children: [
                  AppTextField(
                    label: 'Email',
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    prefixIcon: Icons.mail_outline_rounded,
                    textInputAction: TextInputAction.next,
                  ),
                  AppTextField(
                    label: 'Name',
                    optional: true,
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    prefixIcon: Icons.person_outline_rounded,
                    textInputAction: TextInputAction.next,
                  ),
                  AppTextField(
                    label: 'Mobile number',
                    optional: true,
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    prefixIcon: Icons.phone_outlined,
                    hint: '01XXXXXXXXX',
                  ),
                ],
              ),
              const SizedBox(height: Sp.lg),
              FormSection(
                title: 'Role',
                subtitle: 'You can give a role only if it cannot do more than you can.',
                children: [
                  RolePicker(
                    choices: choices,
                    selectedKey: _roleKey,
                    onChanged: (choice) => setState(() => _roleKey = choice.key),
                  ),
                ],
              ),
              const SizedBox(height: Sp.lg),
              FormSection(
                title: 'Branches',
                children: [
                  BranchAccess(
                    branches: branches,
                    selected: _branchIds,
                    onChanged: (ids) => setState(() => _branchIds = ids),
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
