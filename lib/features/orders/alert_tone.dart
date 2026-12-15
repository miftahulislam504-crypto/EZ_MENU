import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// The sounds a device can ring when an order arrives.
enum AlertTone { chime, bell, beep }

String alertToneLabel(AlertTone tone) {
  switch (tone) {
    case AlertTone.chime:
      return 'Chime';
    case AlertTone.bell:
      return 'Bell';
    case AlertTone.beep:
      return 'Beep';
  }
}

String alertToneHint(AlertTone tone) {
  switch (tone) {
    case AlertTone.chime:
      return 'Two soft rising notes';
    case AlertTone.bell:
      return 'One clear bell strike, easy to hear in a kitchen';
    case AlertTone.beep:
      return 'Three short beeps, the loudest to the ear';
  }
}

AlertTone alertToneFromName(String? name) {
  for (final tone in AlertTone.values) {
    if (tone.name == name) return tone;
  }
  return AlertTone.chime;
}

const int alertSampleRate = 22050;

/// A short sound as a complete WAV file (16 bit, mono), made here so the app
/// needs no audio files. The same bytes play on the phone and in the browser.
Uint8List buildAlertWav(AlertTone tone, {int sampleRate = alertSampleRate}) {
  final samples = _samplesFor(tone, sampleRate);
  final dataLength = samples.length * 2;
  final bytes = ByteData(44 + dataLength);

  void ascii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      bytes.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataLength, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little); // size of the fmt block
  bytes.setUint16(20, 1, Endian.little); // PCM
  bytes.setUint16(22, 1, Endian.little); // mono
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(28, sampleRate * 2, Endian.little); // bytes per second
  bytes.setUint16(32, 2, Endian.little); // bytes per sample frame
  bytes.setUint16(34, 16, Endian.little); // bits per sample
  ascii(36, 'data');
  bytes.setUint32(40, dataLength, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    final value = (samples[i].clamp(-1.0, 1.0) * 32000).round();
    bytes.setInt16(44 + i * 2, value, Endian.little);
  }
  return bytes.buffer.asUint8List();
}

/// How long [tone] lasts.
Duration alertToneLength(AlertTone tone, {int sampleRate = alertSampleRate}) {
  final count = _samplesFor(tone, sampleRate).length;
  return Duration(milliseconds: (count * 1000 / sampleRate).round());
}

List<double> _samplesFor(AlertTone tone, int sampleRate) {
  switch (tone) {
    case AlertTone.chime:
      return _chime(sampleRate);
    case AlertTone.bell:
      return _bell(sampleRate);
    case AlertTone.beep:
      return _beep(sampleRate);
  }
}

/// Adds a decaying tone with partials to [out] starting at [startSeconds].
void _strike(
  List<double> out,
  int sampleRate, {
  required double startSeconds,
  required double seconds,
  required double frequency,
  required List<double> partials,
  required List<double> amplitudes,
  required double decayPerSecond,
  double attackSeconds = 0.005,
  double gain = 0.5,
}) {
  final start = (startSeconds * sampleRate).round();
  final count = (seconds * sampleRate).round();
  final attack = math.max(1, (attackSeconds * sampleRate).round());
  final release = math.max(1, (0.02 * sampleRate).round());
  for (var i = 0; i < count && start + i < out.length; i++) {
    final t = i / sampleRate;
    var value = 0.0;
    for (var p = 0; p < partials.length; p++) {
      value += amplitudes[p] * math.sin(2 * math.pi * frequency * partials[p] * t);
    }
    var envelope = math.exp(-decayPerSecond * t);
    if (i < attack) envelope *= i / attack;
    if (i > count - release) envelope *= math.max(0, (count - i) / release);
    out[start + i] += value * envelope * gain;
  }
}

List<double> _chime(int sampleRate) {
  final out = List<double>.filled((1.0 * sampleRate).round(), 0);
  _strike(out, sampleRate,
      startSeconds: 0,
      seconds: 0.5,
      frequency: 880,
      partials: const [1, 2],
      amplitudes: const [1, 0.25],
      decayPerSecond: 5);
  _strike(out, sampleRate,
      startSeconds: 0.22,
      seconds: 0.75,
      frequency: 1318.5,
      partials: const [1, 2],
      amplitudes: const [1, 0.2],
      decayPerSecond: 4.5);
  return out;
}

List<double> _bell(int sampleRate) {
  final out = List<double>.filled((1.6 * sampleRate).round(), 0);
  _strike(out, sampleRate,
      startSeconds: 0,
      seconds: 1.6,
      frequency: 587.3,
      partials: const [1, 2, 2.76, 5.4],
      amplitudes: const [1, 0.55, 0.35, 0.15],
      decayPerSecond: 3.2,
      attackSeconds: 0.002,
      gain: 0.4);
  return out;
}

List<double> _beep(int sampleRate) {
  final out = List<double>.filled((0.75 * sampleRate).round(), 0);
  for (var i = 0; i < 3; i++) {
    _strike(out, sampleRate,
        startSeconds: i * 0.25,
        seconds: 0.14,
        frequency: 1000,
        partials: const [1],
        amplitudes: const [1],
        decayPerSecond: 0,
        attackSeconds: 0.008,
        gain: 0.55);
  }
  return out;
}

// ---- preferences (kept on each device) --------------------------------------------------

/// How this device alerts. Kept on the device because a kitchen tablet and an
/// owner's phone want different things.
class OrderAlertPrefs {
  const OrderAlertPrefs({
    this.soundOn = true,
    this.tone = AlertTone.chime,
    this.volume = 0.8,
    this.repeatWhileOverdue = true,
    this.quietHoursOn = false,
    this.quietStartMinute = 22 * 60,
    this.quietEndMinute = 7 * 60,
  });

  final bool soundOn;
  final AlertTone tone;

  /// 0.2 to 1.0.
  final double volume;

  /// Ring again every minute while a new order is waiting too long.
  final bool repeatWhileOverdue;
  final bool quietHoursOn;

  /// Minutes after midnight.
  final int quietStartMinute;
  final int quietEndMinute;

  OrderAlertPrefs copyWith({
    bool? soundOn,
    AlertTone? tone,
    double? volume,
    bool? repeatWhileOverdue,
    bool? quietHoursOn,
    int? quietStartMinute,
    int? quietEndMinute,
  }) =>
      OrderAlertPrefs(
        soundOn: soundOn ?? this.soundOn,
        tone: tone ?? this.tone,
        volume: volume ?? this.volume,
        repeatWhileOverdue: repeatWhileOverdue ?? this.repeatWhileOverdue,
        quietHoursOn: quietHoursOn ?? this.quietHoursOn,
        quietStartMinute: quietStartMinute ?? this.quietStartMinute,
        quietEndMinute: quietEndMinute ?? this.quietEndMinute,
      );

  /// True inside the quiet window (which may run past midnight).
  bool isQuietNow(DateTime now) {
    if (!quietHoursOn || quietStartMinute == quietEndMinute) return false;
    final minute = now.hour * 60 + now.minute;
    if (quietStartMinute < quietEndMinute) {
      return minute >= quietStartMinute && minute < quietEndMinute;
    }
    return minute >= quietStartMinute || minute < quietEndMinute;
  }

  Map<String, dynamic> toMap() => {
        'soundOn': soundOn,
        'tone': tone.name,
        'volume': volume,
        'repeatWhileOverdue': repeatWhileOverdue,
        'quietHoursOn': quietHoursOn,
        'quietStartMinute': quietStartMinute,
        'quietEndMinute': quietEndMinute,
      };

  String encode() => jsonEncode(toMap());

  /// Reads what [encode] wrote; anything unreadable gives the defaults.
  static OrderAlertPrefs decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const OrderAlertPrefs();
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const OrderAlertPrefs();
      int minute(Object? value, int fallback) {
        final n = value is num ? value.toInt() : fallback;
        return n < 0 || n > 1439 ? fallback : n;
      }

      final volume = data['volume'];
      return OrderAlertPrefs(
        soundOn: data['soundOn'] is bool ? data['soundOn'] as bool : true,
        tone: alertToneFromName(data['tone']?.toString()),
        volume: volume is num ? volume.toDouble().clamp(0.2, 1.0) : 0.8,
        repeatWhileOverdue:
            data['repeatWhileOverdue'] is bool ? data['repeatWhileOverdue'] as bool : true,
        quietHoursOn: data['quietHoursOn'] is bool ? data['quietHoursOn'] as bool : false,
        quietStartMinute: minute(data['quietStartMinute'], 22 * 60),
        quietEndMinute: minute(data['quietEndMinute'], 7 * 60),
      );
    } catch (_) {
      return const OrderAlertPrefs();
    }
  }
}

/// "10:00 PM" for a minute of the day.
String formatMinuteOfDay(int minute) {
  final m = minute.clamp(0, 1439);
  final hour = m ~/ 60;
  final hour12 = hour % 12 == 0 ? 12 : hour % 12;
  final suffix = hour < 12 ? 'AM' : 'PM';
  return '$hour12:${(m % 60).toString().padLeft(2, '0')} $suffix';
}

// ---- when to ring ----------------------------------------------------------------------------

/// How often the sound repeats while a new order is waiting too long.
const Duration overdueRepeatEvery = Duration(seconds: 60);

enum AlertDecision { none, arrival, overdueRepeat }

/// Decides whether to make a sound now.
///
/// [newArrivals] is the number of orders that appeared since the last check;
/// [overdue] the number of new orders waiting longer than the branch's alert
/// time; [lastRingAt] when the device last rang.
AlertDecision decideAlert({
  required OrderAlertPrefs prefs,
  required DateTime now,
  required int newArrivals,
  required int overdue,
  DateTime? lastRingAt,
}) {
  if (!prefs.soundOn || prefs.isQuietNow(now)) return AlertDecision.none;
  if (newArrivals > 0) return AlertDecision.arrival;
  if (prefs.repeatWhileOverdue && overdue > 0) {
    if (lastRingAt == null || now.difference(lastRingAt) >= overdueRepeatEvery) {
      return AlertDecision.overdueRepeat;
    }
  }
  return AlertDecision.none;
}
