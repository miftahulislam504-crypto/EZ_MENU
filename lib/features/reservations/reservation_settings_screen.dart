import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import 'reservation_logic.dart';
import 'reservation_models.dart';
import 'reservations_repository.dart';

/// The booking rules of the branch.
class ReservationSettingsScreen extends ConsumerWidget {
  const ReservationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canManage = ref.watch(accessProfileProvider).has(Perm.operationsManage);
    final async = ref.watch(reservationSettingsProvider);
    const title = 'Reservation rules';
    if (!canManage) {
      return const AppPage(
        title: title,
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot change these rules',
          message: 'Ask the owner to give you the operations permission.',
        ),
      );
    }
    return async.when(
      data: (s) => _RulesForm(settings: s),
      loading: () => const AppPage(title: title, body: SkeletonList(rows: 6)),
      error: (error, _) => AppPage(
        title: title,
        body: ErrorState(message: friendlyError(error), onRetry: () => ref.invalidate(reservationSettingsProvider)),
      ),
    );
  }
}

class _RulesForm extends ConsumerStatefulWidget {
  const _RulesForm({required this.settings});

  final ReservationSettings settings;

  @override
  ConsumerState<_RulesForm> createState() => _RulesFormState();
}

class _RulesFormState extends ConsumerState<_RulesForm> {
  late bool _enabled = widget.settings.isEnabled;
  late bool _auto = widget.settings.autoConfirm;
  late bool _sms = widget.settings.notifySms;
  late final Map<String, TextEditingController> _c = {
    'slot': TextEditingController(text: '${widget.settings.slotMinutes}'),
    'step': TextEditingController(text: '${widget.settings.stepMinutes}'),
    'minGuests': TextEditingController(text: '${widget.settings.minGuests}'),
    'maxGuests': TextEditingController(text: '${widget.settings.maxGuests}'),
    'notice': TextEditingController(text: '${widget.settings.minNoticeMin}'),
    'ahead': TextEditingController(text: '${widget.settings.maxDaysAhead}'),
    'parallel': TextEditingController(text: widget.settings.maxParallel?.toString() ?? ''),
    'grace': TextEditingController(text: '${widget.settings.graceMin}'),
    'hold': TextEditingController(text: '${widget.settings.holdBeforeMin}'),
    'reminder': TextEditingController(text: '${widget.settings.reminderMin}'),
    'cancel': TextEditingController(text: '${widget.settings.customerCancelUntilMin}'),
    'perPhone': TextEditingController(text: '${widget.settings.maxOpenPerPhone}'),
    'noteEn': TextEditingController(text: widget.settings.noteEn ?? ''),
    'noteBn': TextEditingController(text: widget.settings.noteBn ?? ''),
  };
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  int _n(String key, int fallback) => int.tryParse(_c[key]!.text.trim()) ?? fallback;

  ReservationSettings _read() => ReservationSettings(
        isEnabled: _enabled,
        autoConfirm: _auto,
        notifySms: _sms,
        slotMinutes: _n('slot', 0),
        stepMinutes: _n('step', 0),
        minGuests: _n('minGuests', 0),
        maxGuests: _n('maxGuests', 0),
        minNoticeMin: _n('notice', -1),
        maxDaysAhead: _n('ahead', 0),
        maxParallel: int.tryParse(_c['parallel']!.text.trim()),
        graceMin: _n('grace', -1),
        holdBeforeMin: _n('hold', -1),
        reminderMin: _n('reminder', -1),
        customerCancelUntilMin: _n('cancel', -1),
        maxOpenPerPhone: _n('perPhone', 0),
      );

  Future<void> _save() async {
    final s = _read();
    final problem = validateReservationSettings(s);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final branch = ref.read(selectedBranchProvider);
    if (branch == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(reservationsRepositoryProvider).saveSettings(
            branch.id,
            settingsToRpc(s, noteEn: _c['noteEn']!.text, noteBn: _c['noteBn']!.text),
          );
      ref.invalidate(reservationSettingsProvider);
      if (!mounted) return;
      showToast(context, 'Reservation rules saved.');
      context.pop();
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _num(String key, String label, {String? helper, bool optional = false, String? suffix}) => AppTextField(
        label: label,
        controller: _c[key],
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        helper: helper,
        optional: optional,
        suffix: suffix == null ? null : Text(suffix),
        onChanged: (_) => setState(() => _error = null),
      );

  @override
  Widget build(BuildContext context) {
    final branch = ref.watch(selectedBranchProvider);
    final text = context.textStyles;
    final palette = context.palette;
    return AppPage(
      title: 'Reservation rules',
      subtitle: branch?.name,
      bottomBar: StickyActionBar(
        child: AppButton(label: 'Save rules', icon: Icons.check_rounded, expand: true, loading: _saving, onPressed: _saving ? null : _save),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'Online booking',
            children: [
              SwitchRow(
                title: 'Guests can book online',
                subtitle: 'Shows the reserve button on your menu page.',
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
              SwitchRow(
                title: 'Confirm requests automatically',
                subtitle: 'When a table is free, the booking is confirmed at once. Otherwise staff answer each request.',
                value: _auto,
                onChanged: (v) => setState(() => _auto = v),
              ),
              SwitchRow(
                title: 'Send text messages',
                subtitle: 'Tell guests when a booking is confirmed or declined.',
                value: _sms,
                onChanged: (v) => setState(() => _sms = v),
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Party size',
            children: [
              Row(
                children: [
                  Expanded(child: _num('minGuests', 'Smallest party')),
                  const SizedBox(width: Sp.md),
                  Expanded(child: _num('maxGuests', 'Largest party')),
                ],
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Times',
            children: [
              _num('slot', 'How long a booking holds a table', suffix: 'min'),
              _num('step', 'Time between start times', helper: 'With 30, guests see 7:00, 7:30, 8:00.', suffix: 'min'),
              _num('notice', 'Shortest notice', helper: 'How long before the time a guest can still book.', suffix: 'min'),
              _num('ahead', 'Furthest ahead', suffix: 'days'),
              _num('parallel', 'Bookings at the same time', helper: 'Leave empty to allow as many as there are tables.', optional: true),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'On the day',
            children: [
              _num('hold', 'Hold the table before the time', helper: 'The board shows the table as reserved this long before.', suffix: 'min'),
              _num('grace', 'Wait for late guests', helper: 'After this, staff can mark the booking as a no show.', suffix: 'min'),
              _num('reminder', 'Remind the guest before', suffix: 'min'),
              _num('cancel', 'Guest can cancel until', helper: 'How long before the time.', suffix: 'min'),
              _num('perPhone', 'Open bookings per phone'),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Message for guests',
            subtitle: 'Shown on the booking form, for example about a deposit or dress code.',
            children: [
              AppTextField(label: 'In English', controller: _c['noteEn'], optional: true, maxLines: 2, maxLength: 240),
              AppTextField(label: 'In Bangla', controller: _c['noteBn'], optional: true, maxLines: 2, maxLength: 240),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: Sp.md),
            Text(_error!, style: text.bodyMedium?.copyWith(color: palette.danger)),
          ],
          const SizedBox(height: Sp.lg),
        ],
      ),
    );
  }
}
