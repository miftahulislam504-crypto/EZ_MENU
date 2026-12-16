import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../auth/auth_repository.dart';
import '../staff/staff_logic.dart';
import '../staff/staff_repository.dart';
import 'lock_controller.dart';
import 'widgets/pin_pad.dart';

/// Covers the app until the person types their PIN.
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  String _pin = '';
  String? _message;
  bool _checking = false;

  void _digit(String d) {
    if (_checking || _pin.length >= 6) return;
    setState(() {
      _pin += d;
      _message = null;
    });
  }

  void _back() {
    if (_checking || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _message = null;
    });
  }

  Future<void> _unlock() async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null || _pin.length < 4 || _checking) return;
    setState(() {
      _checking = true;
      _message = null;
    });
    try {
      final result = await ref.read(staffRepositoryProvider).verifyPin(businessId, _pin);
      if (!mounted) return;
      if (result.ok || result.noPin) {
        ref.read(lockProvider.notifier).unlock();
        return;
      }
      setState(() {
        _checking = false;
        _pin = '';
        _message = pinFailureText(result, DateTime.now());
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _checking = false;
          _message = friendlyError(error);
        });
      }
    }
  }

  Future<void> _signOut() async {
    final ok = await confirmAction(
      context,
      title: 'Sign out?',
      message: 'You will sign in again with your email and password.',
      confirmLabel: 'Sign out',
    );
    if (!ok) return;
    await ref.read(authRepositoryProvider).signOut();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final char = event.character;
    if (char != null && RegExp(r'^[0-9]$').hasMatch(char)) {
      _digit(char);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      _unlock();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final access = ref.watch(accessProfileProvider);
    final business = ref.watch(currentBusinessProvider).valueOrNull;

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(Sp.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandMark(size: 76),
                  const SizedBox(height: Sp.lg),
                  Text('Enter your PIN', style: context.textStyles.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    [if (business != null) business.name, access.roleLabel].join('  -  '),
                    style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
                  ),
                  const SizedBox(height: Sp.xl),
                  PinDots(length: _pin.length, error: _message != null),
                  SizedBox(
                    height: 48,
                    child: Center(
                      child: _message == null
                          ? null
                          : Text(
                              _message!,
                              textAlign: TextAlign.center,
                              style: context.textStyles.bodySmall?.copyWith(color: palette.danger),
                            ),
                    ),
                  ),
                  PinPad(onDigit: _digit, onBackspace: _back, enabled: !_checking),
                  const SizedBox(height: Sp.lg),
                  SizedBox(
                    width: 280,
                    child: AppButton(
                      label: 'Unlock',
                      icon: Icons.lock_open_rounded,
                      expand: true,
                      loading: _checking,
                      onPressed: _pin.length >= 4 ? _unlock : null,
                    ),
                  ),
                  const SizedBox(height: Sp.sm),
                  AppButton(
                    label: 'Forgot the PIN? Sign out',
                    kind: AppButtonKind.text,
                    onPressed: _checking ? null : _signOut,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
