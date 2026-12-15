import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../staff/staff_logic.dart';
import '../staff/staff_repository.dart';
import 'lock_controller.dart';

/// Sets, changes and removes the PIN of the signed-in person, locks the screen
/// now, and chooses how soon the app locks again on this device.
class PinScreen extends ConsumerWidget {
  const PinScreen({super.key});

  Future<void> _setPin(BuildContext context, WidgetRef ref, {required bool change}) async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final saved = await showAppSheet<bool>(
      context,
      title: change ? 'Change your PIN' : 'Set a PIN',
      builder: (sheetContext) => _PinForm(businessId: businessId),
    );
    if (saved == true) {
      ref.refreshAccess();
      if (context.mounted) showToast(context, change ? 'PIN changed.' : 'PIN set. The screen locks the next time you open the app.');
    }
  }

  Future<void> _removePin(BuildContext context, WidgetRef ref) async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final ok = await confirmAction(
      context,
      title: 'Remove your PIN?',
      message: 'The screen will no longer lock on this account.',
      confirmLabel: 'Remove PIN',
      destructive: true,
    );
    if (!ok) return;
    try {
      await ref.read(staffRepositoryProvider).clearPin(businessId);
      ref.read(lockProvider.notifier).unlock();
      ref.refreshAccess();
      if (context.mounted) showToast(context, 'PIN removed.');
    } catch (error) {
      if (context.mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(accessProfileProvider);
    final minutes = ref.watch(autoLockProvider);
    final palette = context.palette;

    if (!access.active) {
      return const AppPage(title: 'PIN lock', scroll: false, body: LoadingView());
    }

    return AppPage(
      title: 'PIN lock',
      subtitle: 'Keep a shared screen private',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(Sp.lg),
            decoration: BoxDecoration(
              color: context.colors.surface,
              borderRadius: BorderRadius.circular(Rad.panel),
              border: Border.all(color: palette.line),
            ),
            child: Row(
              children: [
                IconBadge(access.pinSet ? Icons.lock_rounded : Icons.lock_open_rounded),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(access.pinSet ? 'PIN lock is on' : 'PIN lock is off', style: context.textStyles.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        access.pinSet
                            ? 'The app asks for your PIN when it opens, and when you come back after being away.'
                            : 'Set a PIN so nobody else can use this screen while you are signed in.',
                        style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          if (access.pinSet) ...[
            AppButton(
              label: 'Lock now',
              icon: Icons.lock_rounded,
              expand: true,
              onPressed: () => ref.read(lockProvider.notifier).lockNow(),
            ),
            const SizedBox(height: Sp.sm),
            AppButton(
              label: 'Change PIN',
              icon: Icons.password_rounded,
              kind: AppButtonKind.secondary,
              expand: true,
              onPressed: () => _setPin(context, ref, change: true),
            ),
            const SizedBox(height: Sp.sm),
            AppButton(
              label: 'Remove PIN',
              icon: Icons.lock_reset_rounded,
              kind: AppButtonKind.text,
              expand: true,
              onPressed: () => _removePin(context, ref),
            ),
          ] else
            AppButton(
              label: 'Set a PIN',
              icon: Icons.password_rounded,
              expand: true,
              onPressed: () => _setPin(context, ref, change: false),
            ),
          if (access.pinSet) ...[
            const SizedBox(height: Sp.xl),
            FormSection(
              title: 'Lock again',
              subtitle: 'This applies to this device only.',
              children: [
                SelectField<int>(
                  label: 'Ask for the PIN',
                  value: minutes,
                  options: [
                    for (final m in autoLockChoices)
                      SelectOption<int>(
                        value: m,
                        label: m == 0 ? 'Only when the app opens' : autoLockLabel(m).replaceFirst('After', 'After being away'),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) ref.read(autoLockProvider.notifier).set(value);
                  },
                ),
              ],
            ),
          ],
          const SizedBox(height: Sp.lg),
          Text(
            'The PIN only unlocks this screen. You still sign in with your email and password. After 5 wrong tries the PIN is blocked for 10 minutes. If you forget it, sign out and sign in again, or ask a manager to remove it.',
            style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
          ),
        ],
      ),
    );
  }
}

class _PinForm extends ConsumerStatefulWidget {
  const _PinForm({required this.businessId});

  final String businessId;

  @override
  ConsumerState<_PinForm> createState() => _PinFormState();
}

class _PinFormState extends ConsumerState<_PinForm> {
  final TextEditingController _pin = TextEditingController();
  final TextEditingController _again = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _pin.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final problem = pinProblem(_pin.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (_pin.text != _again.text) {
      setState(() => _error = 'The two PINs are not the same.');
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await ref.read(staffRepositoryProvider).setPin(widget.businessId, _pin.text);
      if (mounted) Navigator.of(context).pop(true);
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
    final palette = context.palette;
    return Padding(
      padding: EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Use 4 to 6 digits. Avoid a repeated digit or a run such as 1234.',
            style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
          ),
          const SizedBox(height: Sp.lg),
          _DigitField(label: 'New PIN', controller: _pin),
          const SizedBox(height: Sp.md),
          _DigitField(label: 'Type it again', controller: _again),
          if (_error != null) ...[
            const SizedBox(height: Sp.sm),
            Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Save PIN', expand: true, loading: _saving, onPressed: _save),
        ],
      ),
    );
  }
}

class _DigitField extends StatelessWidget {
  const _DigitField({required this.label, required this.controller});

  final String label;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(counterText: '', prefixIcon: Icon(Icons.password_rounded)),
        ),
      ],
    );
  }
}
