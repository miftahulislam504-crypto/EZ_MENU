import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/widgets.dart';
import '../orders/alert_player.dart';
import '../orders/alert_tone.dart';
import 'widgets/settings_fields.dart';

/// How this device alerts when an order arrives: sound, volume, repeating and
/// quiet hours. Saved on the device, so a kitchen tablet and an owner's phone
/// can behave differently.
class OrderAlertsScreen extends ConsumerStatefulWidget {
  const OrderAlertsScreen({super.key});

  @override
  ConsumerState<OrderAlertsScreen> createState() => _OrderAlertsScreenState();
}

class _OrderAlertsScreenState extends ConsumerState<OrderAlertsScreen> {
  double? _dragVolume;

  Future<void> _play(AlertTone tone, double volume) async {
    final ok = await ref.read(alertPlayerProvider).play(tone, volume);
    if (!ok && mounted) {
      showToast(
        context,
        kIsWeb
            ? 'Your browser did not play the sound. Tap the button once more, and check the tab is not muted.'
            : 'The sound did not play. Check the device volume.',
        isError: true,
      );
    }
  }

  Future<void> _pickTime({required bool start}) async {
    final prefs = ref.read(alertPrefsProvider);
    final minute = start ? prefs.quietStartMinute : prefs.quietEndMinute;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
      helpText: start ? 'Quiet hours start' : 'Quiet hours end',
    );
    if (picked == null) return;
    final value = picked.hour * 60 + picked.minute;
    final notifier = ref.read(alertPrefsProvider.notifier);
    await notifier.update(
      start ? prefs.copyWith(quietStartMinute: value) : prefs.copyWith(quietEndMinute: value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(alertPrefsProvider);
    final notifier = ref.read(alertPrefsProvider.notifier);
    final palette = context.palette;
    final volume = _dragVolume ?? prefs.volume;

    return AppPage(
      title: 'Order alerts',
      subtitle: 'These settings apply to this device only',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'New order sound',
            children: [
              SwitchRow(
                title: 'Play a sound when an order arrives',
                subtitle: 'The Orders tab badge and the on-screen message always appear.',
                value: prefs.soundOn,
                onChanged: (on) => notifier.update(prefs.copyWith(soundOn: on)),
              ),
              Opacity(
                opacity: prefs.soundOn ? 1 : 0.5,
                child: IgnorePointer(
                  ignoring: !prefs.soundOn,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const FieldLabel('Sound'),
                      const SizedBox(height: 6),
                      ListGroup(
                        children: [
                          for (final tone in AlertTone.values)
                            ListRow(
                              title: alertToneLabel(tone),
                              subtitle: alertToneHint(tone),
                              leading: Icon(
                                prefs.tone == tone
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color: prefs.tone == tone ? context.colors.primary : palette.muted,
                              ),
                              trailing: IconButton(
                                tooltip: 'Play ${alertToneLabel(tone)}',
                                icon: const Icon(Icons.play_circle_outline_rounded),
                                onPressed: () => _play(tone, prefs.volume),
                              ),
                              onTap: () {
                                notifier.update(prefs.copyWith(tone: tone));
                                _play(tone, prefs.volume);
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: Sp.lg),
                      Row(
                        children: [
                          const FieldLabel('Volume'),
                          const Spacer(),
                          Text(
                            '${(volume * 100).round()}%',
                            style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
                          ),
                        ],
                      ),
                      Slider(
                        value: volume.clamp(0.2, 1.0),
                        min: 0.2,
                        max: 1.0,
                        divisions: 8,
                        label: '${(volume * 100).round()}%',
                        onChanged: (v) => setState(() => _dragVolume = v),
                        onChangeEnd: (v) async {
                          await notifier.update(prefs.copyWith(volume: v));
                          if (mounted) setState(() => _dragVolume = null);
                          await _play(prefs.tone, v);
                        },
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: AppButton(
                          label: 'Test sound',
                          icon: Icons.volume_up_rounded,
                          kind: AppButtonKind.tonal,
                          onPressed: () => _play(prefs.tone, volume),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          FormSection(
            title: 'Orders that wait',
            children: [
              SwitchRow(
                title: 'Ring again while an order waits',
                subtitle: 'Every minute, until the order is accepted or declined. The waiting time '
                    'is set in Order settings.',
                value: prefs.repeatWhileOverdue,
                enabled: prefs.soundOn,
                onChanged: (on) => notifier.update(prefs.copyWith(repeatWhileOverdue: on)),
              ),
            ],
          ),
          FormSection(
            title: 'Quiet hours',
            children: [
              SwitchRow(
                title: 'Mute the sound during set hours',
                subtitle: 'Orders still appear on the board and in the badge.',
                value: prefs.quietHoursOn,
                onChanged: (on) => notifier.update(prefs.copyWith(quietHoursOn: on)),
              ),
              if (prefs.quietHoursOn)
                ListGroup(
                  children: [
                    ListRow(
                      title: 'From',
                      leading: const IconBadge(Icons.bedtime_outlined),
                      trailing: Text(
                        formatMinuteOfDay(prefs.quietStartMinute),
                        style: context.textStyles.titleSmall,
                      ),
                      onTap: () => _pickTime(start: true),
                    ),
                    ListRow(
                      title: 'Until',
                      leading: const IconBadge(Icons.wb_sunny_outlined),
                      trailing: Text(
                        formatMinuteOfDay(prefs.quietEndMinute),
                        style: context.textStyles.titleSmall,
                      ),
                      onTap: () => _pickTime(start: false),
                    ),
                  ],
                ),
            ],
          ),
          const SettingsNote(
            'Alerts play while EZ Menu is open on this device, in the app or in a browser tab. '
            'For a counter screen, keep the tab open and the device volume up. Alerts do not '
            'arrive when the app is closed.',
            icon: Icons.info_outline_rounded,
          ),
        ],
      ),
    );
  }
}
