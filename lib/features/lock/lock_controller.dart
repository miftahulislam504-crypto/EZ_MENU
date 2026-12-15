import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/supabase_providers.dart';

/// Whether this device is behind the PIN screen.
class LockState {
  const LockState({this.locked = false, this.started = false});

  final bool locked;

  /// The first check after the app opened has been made. The app locks at
  /// start only once, when the profile arrives.
  final bool started;

  LockState copyWith({bool? locked, bool? started}) =>
      LockState(locked: locked ?? this.locked, started: started ?? this.started);
}

/// The PIN lock of a shared device. The PIN only unlocks a screen where the
/// person is already signed in; it never signs anyone in.
///
/// It locks when the app opens (if the person has a PIN), when the person taps
/// Lock now, and when the app comes back after being away longer than the
/// auto-lock time of this device.
class LockController extends Notifier<LockState> {
  @override
  LockState build() {
    ref.listen<String?>(currentUserIdProvider, (previous, next) {
      if (previous != next) state = const LockState();
    });
    ref.listen<AsyncValue<AccessProfile>>(accessProvider, (previous, next) {
      final access = next.valueOrNull;
      if (access == null || !access.active || state.started) return;
      state = LockState(locked: access.pinSet, started: true);
    });
    final access = ref.read(accessProvider).valueOrNull;
    if (access != null && access.active) return LockState(locked: access.pinSet, started: true);
    return const LockState();
  }

  void lockNow() => state = state.copyWith(locked: true, started: true);

  void unlock() => state = state.copyWith(locked: false, started: true);
}

final lockProvider = NotifierProvider<LockController, LockState>(LockController.new);

/// Minutes away from the app after which it locks again. 0 means only at start.
/// Kept on this device, so a kitchen tablet and an owner's phone can differ.
class AutoLockNotifier extends Notifier<int> {
  static const String _key = 'auto_lock_minutes';
  static const int defaultMinutes = 5;

  @override
  int build() {
    _restore();
    return defaultMinutes;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_key);
      if (saved != null) state = saved;
    } catch (_) {
      // Storage can be unavailable; the default applies for this session.
    }
  }

  Future<void> set(int minutes) async {
    state = minutes;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_key, minutes);
    } catch (_) {
      // The choice still applies until the app closes.
    }
  }
}

final autoLockProvider = NotifierProvider<AutoLockNotifier, int>(AutoLockNotifier.new);
