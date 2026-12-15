import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';
import '../../core/widgets/widgets.dart';
import '../staff/staff_logic.dart';
import 'lock_controller.dart';
import 'lock_screen.dart';

/// Wraps the whole app. While the device is locked it shows the PIN screen on
/// top of everything, so no page or sheet behind it can be reached. It also
/// locks the device when the app returns after being away too long.
class LockGate extends ConsumerStatefulWidget {
  const LockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<LockGate> createState() => _LockGateState();
}

class _LockGateState extends ConsumerState<LockGate> with WidgetsBindingObserver {
  DateTime? _leftAt;

  /// The lock screen lives in a navigator of its own: this widget sits above the
  /// app's navigator, and dialogs and tooltips need one.
  final GlobalKey<NavigatorState> _lockNavigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _leftAt ??= DateTime.now();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final left = _leftAt;
      _leftAt = null;
      final access = ref.read(accessProfileProvider);
      final lock = ref.read(lockProvider);
      if (lock.locked) return;
      if (shouldAutoLock(
        pinSet: access.active && access.pinSet,
        minutes: ref.read(autoLockProvider),
        leftAt: left,
        now: DateTime.now(),
      )) {
        ref.read(lockProvider.notifier).lockNow();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(currentUserIdProvider) != null;
    final lock = ref.watch(lockProvider);
    final access = ref.watch(accessProfileProvider);
    final loading = ref.watch(accessProvider).isLoading;

    final showLock = signedIn && access.active && access.pinSet && lock.locked;
    // Until the first answer about the PIN arrives the app stays covered, so the
    // dashboard never flashes on a device that is meant to be locked.
    final showVeil = signedIn && !lock.started && loading;

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (showLock)
          Positioned.fill(
            child: PopScope(
              canPop: false,
              child: Navigator(
                key: _lockNavigator,
                onGenerateRoute: (settings) => MaterialPageRoute<void>(
                  settings: settings,
                  builder: (_) => const LockScreen(),
                ),
              ),
            ),
          ),
        if (showVeil && !showLock)
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: const LoadingView(),
            ),
          ),
      ],
    );
  }
}
