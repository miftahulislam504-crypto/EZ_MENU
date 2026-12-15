import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../tables/tables_providers.dart';
import 'reservation_logic.dart';
import 'reservations_repository.dart';
import 'widgets/reservation_actions.dart';

/// Takes a booking over the phone or at the door.
class ReservationNewScreen extends ConsumerStatefulWidget {
  const ReservationNewScreen({super.key});

  @override
  ConsumerState<ReservationNewScreen> createState() => _ReservationNewScreenState();
}

class _ReservationNewScreenState extends ConsumerState<ReservationNewScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _note = TextEditingController();
  final _guests = TextEditingController(text: '2');
  final String _requestId = const Uuid().v4();

  DateTime _day = DateTime.now();
  TimeOfDay? _time;
  String? _tableId;
  String? _tableName;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _phone, _note, _guests]) {
      c.dispose();
    }
    super.dispose();
  }

  DateTime? get _at => _time == null ? null : DateTime(_day.year, _day.month, _day.day, _time!.hour, _time!.minute);

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(DateTime(now.year, now.month, now.day)) ? now : _day,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        _day = picked;
        _time = null;
        _error = null;
      });
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time ?? const TimeOfDay(hour: 19, minute: 0));
    if (picked != null) setState(() => _time = picked);
  }

  Future<void> _pickTable() async {
    final id = await pickReservationTable(context, currentTableId: _tableId);
    if (id == null || !mounted) return;
    final tables = ref.read(tableBoardProvider).valueOrNull?.tables ?? const [];
    setState(() {
      _tableId = id;
      _tableName = tables.where((t) => t.id == id).map((t) => t.name).firstOrNull;
    });
  }

  Future<void> _save() async {
    final at = _at;
    final problem = validateNewReservation(name: _name.text, phone: _phone.text, guests: _guests.text, at: at);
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
      await ref.read(reservationsRepositoryProvider).create(
            branch.id,
            at: at!,
            guests: int.parse(_guests.text.trim()),
            name: _name.text.trim(),
            phone: _phone.text,
            note: _note.text,
            tableId: _tableId,
            requestId: _requestId,
          );
      ref.invalidate(reservationsProvider);
      ref.invalidate(tableBoardProvider);
      if (!mounted) return;
      showToast(context, 'Reservation saved.');
      context.pop();
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canOperate = ref.watch(accessProfileProvider).has(Perm.tablesOperate);
    if (!canOperate) {
      return const AppPage(
        title: 'New reservation',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot take reservations',
          message: 'Ask the owner to give you the tables permission.',
        ),
      );
    }
    final text = context.textStyles;
    final palette = context.palette;
    final guests = int.tryParse(_guests.text.trim()) ?? 0;
    final day = DateTime(_day.year, _day.month, _day.day);
    final slots = guests > 0 ? ref.watch(reservationSlotsProvider((date: day, guests: guests))) : null;
    final picked = _time == null ? null : clockText(_at!);

    return AppPage(
      title: 'New reservation',
      subtitle: 'For a guest who calls or walks in',
      bottomBar: StickyActionBar(
        child: AppButton(
          label: 'Save reservation',
          icon: Icons.check_rounded,
          expand: true,
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'Guest',
            children: [
              AppTextField(label: 'Name', controller: _name, textCapitalization: TextCapitalization.words, onChanged: (_) => setState(() => _error = null)),
              AppTextField(
                label: 'Mobile number',
                controller: _phone,
                keyboardType: TextInputType.phone,
                optional: true,
                helper: 'Used to find the guest again and to send updates.',
                onChanged: (_) => setState(() => _error = null),
              ),
              AppTextField(
                label: 'Guests',
                controller: _guests,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() {
                  _time = null;
                  _error = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'When',
            children: [
              ListRow(
                title: 'Day',
                subtitle: dayMonth(day),
                leading: const IconBadge(Icons.calendar_today_outlined),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _pickDay,
              ),
              if (slots != null)
                slots.when(
                  data: (list) {
                    final open = [for (final s in list) if (s.available) s];
                    if (list.isEmpty) {
                      return Text(
                        'Online booking times are not set for this day, so choose the time yourself.',
                        style: text.bodySmall?.copyWith(color: palette.muted),
                      );
                    }
                    if (open.isEmpty) {
                      return Text('Every time of this day is full. You can still choose a time yourself.', style: text.bodySmall?.copyWith(color: palette.muted));
                    }
                    return Wrap(
                      spacing: Sp.sm,
                      runSpacing: Sp.sm,
                      children: [
                        for (final s in open)
                          ChoiceChip(
                            label: Text(clockText(s.at)),
                            selected: _time != null && _at == s.at,
                            onSelected: (_) => setState(() {
                              _time = TimeOfDay.fromDateTime(s.at);
                              _error = null;
                            }),
                          ),
                      ],
                    );
                  },
                  loading: () => const LinearProgressIndicator(),
                  error: (_, __) => const SizedBox.shrink(),
                ),
              ListRow(
                title: 'Time',
                subtitle: picked ?? 'Choose a time',
                leading: const IconBadge(Icons.schedule_rounded),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _pickTime,
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Table and note',
            subtitle: 'Leave the table empty to let the system choose one that is free.',
            children: [
              ListRow(
                title: 'Table',
                subtitle: _tableName ?? 'Chosen automatically',
                leading: const IconBadge(Icons.table_restaurant_outlined),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _pickTable,
              ),
              AppTextField(label: 'Note', controller: _note, optional: true, maxLines: 2, maxLength: 300),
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
