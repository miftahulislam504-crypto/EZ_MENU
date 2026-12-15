import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'alert_tone.dart';

/// Plays the order alert. Replaced with a fake in tests.
abstract class AlertPlayer {
  /// Plays [tone] once. Returns false when the device refused to play (a web
  /// page may not make sound before the person has tapped on it).
  Future<bool> play(AlertTone tone, double volume);

  Future<void> dispose();
}

/// Plays the generated tones with the audioplayers package, on the phone and
/// in the browser alike.
class AudioAlertPlayer implements AlertPlayer {
  AudioPlayer? _player;
  final Map<AlertTone, Uint8List> _wav = <AlertTone, Uint8List>{};

  @override
  Future<bool> play(AlertTone tone, double volume) async {
    try {
      final player = _player ??= AudioPlayer();
      await player.stop();
      final bytes = _wav.putIfAbsent(tone, () => buildAlertWav(tone));
      await player.play(
        BytesSource(bytes, mimeType: 'audio/wav'),
        volume: volume.clamp(0.0, 1.0),
      );
      // A browser that blocked the sound does not always throw; it just never
      // starts. Give it a moment and look.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final state = player.state;
      return state == PlayerState.playing || state == PlayerState.completed;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    final player = _player;
    _player = null;
    await player?.dispose();
  }
}

final alertPlayerProvider = Provider<AlertPlayer>((ref) {
  final player = AudioAlertPlayer();
  ref.onDispose(player.dispose);
  return player;
});

/// How this device alerts, remembered between launches.
class AlertPrefsNotifier extends Notifier<OrderAlertPrefs> {
  static const String _key = 'order_alert_prefs';

  @override
  OrderAlertPrefs build() {
    _restore();
    return const OrderAlertPrefs();
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = OrderAlertPrefs.decode(prefs.getString(_key));
    } catch (_) {
      // Storage can be unavailable (private browsing); the defaults apply.
    }
  }

  Future<void> update(OrderAlertPrefs next) async {
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, next.encode());
    } catch (_) {
      // The choice still applies for this session.
    }
  }
}

final alertPrefsProvider = NotifierProvider<AlertPrefsNotifier, OrderAlertPrefs>(
  AlertPrefsNotifier.new,
);
