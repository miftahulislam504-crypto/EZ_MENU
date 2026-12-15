import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../reports/report_logic.dart' show hourLabel, weekdayName;
import 'insight_logic.dart';
import 'insight_models.dart';
import 'insight_repository.dart';

/// Adds or changes a scheduled report. Pops with true after a save or a delete.
class ReportScheduleEditScreen extends ConsumerStatefulWidget {
  const ReportScheduleEditScreen({super.key, this.schedule});

  /// Null when a new schedule is being added.
  final ReportSchedule? schedule;

  @override
  ConsumerState<ReportScheduleEditScreen> createState() => _ReportScheduleEditScreenState();
}

class _ReportScheduleEditScreenState extends ConsumerState<ReportScheduleEditScreen> {
  late ScheduleDraft _draft;
  late final TextEditingController _name;
  late final TextEditingController _recipients;
  bool _saving = false;
  String? _problem;

  bool get _isNew => widget.schedule == null;

  @override
  void initState() {
    super.initState();
    final s = widget.schedule;
    _draft = s == null ? const ScheduleDraft() : ScheduleDraft.from(s);
    _name = TextEditingController(text: _draft.name);
    _recipients = TextEditingController(text: _draft.recipients.join(', '));
  }

  @override
  void dispose() {
    _name.dispose();
    _recipients.dispose();
    super.dispose();
  }

  /// The draft with what is typed in the two text fields.
  ScheduleDraft _current() => _draft.copyWith(name: _name.text, recipients: parseRecipients(_recipients.text));

  Future<void> _save() async {
    final draft = _current();
    final problem = scheduleProblem(draft);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    setState(() {
      _problem = null;
      _saving = true;
    });
    final ok = await runWithToast(
      context,
      () async {
        await ref.read(insightRepositoryProvider).saveSchedule(businessId, draft);
      },
      onError: friendlyError,
      successMessage: 'Schedule saved.',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final s = widget.schedule;
    final businessId = ref.read(currentBusinessIdProvider);
    if (s == null || businessId == null) return;
    final sure = await confirmAction(
      context,
      title: 'Delete this schedule',
      message: 'No more emails are sent for "${s.name}". This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!sure || !mounted) return;
    final ok = await runWithToast(
      context,
      () async {
        await ref.read(insightRepositoryProvider).deleteSchedule(businessId, s.id);
      },
      onError: friendlyError,
      successMessage: 'Schedule deleted.',
    );
    if (ok && mounted) Navigator.of(context).pop(true);
  }

  void _toggleSection(String key, bool on) {
    final chosen = {..._draft.include};
    if (on) {
      chosen.add(key);
    } else {
      chosen.remove(key);
    }
    // Keep the order the database uses.
    setState(() => _draft = _draft.copyWith(include: [for (final s in scheduleSections) if (chosen.contains(s.key)) s.key]));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    final branches = ref.watch(accessibleBranchesProvider).valueOrNull ?? const [];

    return AppPage(
      title: _isNew ? 'New schedule' : 'Edit schedule',
      bottomBar: StickyActionBar(
        child: Row(
          children: [
            if (!_isNew) ...[
              AppButton(label: 'Delete', kind: AppButtonKind.secondary, icon: Icons.delete_outline_rounded, onPressed: _saving ? null : _delete),
              const SizedBox(width: Sp.md),
            ],
            Expanded(child: AppButton(label: 'Save schedule', loading: _saving, expand: true, onPressed: _save)),
          ],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'When',
            children: [
              AppTextField(
                label: 'Name',
                controller: _name,
                hint: 'Weekly summary',
                maxLength: 80,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
              ),
              SegmentedChoice<String>(
                label: 'How often',
                value: _draft.frequency,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(frequency: v)),
                options: const [
                  ChoiceOption(value: 'daily', label: 'Daily'),
                  ChoiceOption(value: 'weekly', label: 'Weekly'),
                  ChoiceOption(value: 'monthly', label: 'Monthly'),
                ],
              ),
              if (_draft.frequency == 'weekly')
                SelectField<int>(
                  label: 'Day of the week',
                  value: _draft.weekday,
                  options: [for (var d = 1; d <= 7; d++) SelectOption(value: d, label: weekdayName(d))],
                  onChanged: (v) => setState(() => _draft = _draft.copyWith(weekday: v)),
                ),
              if (_draft.frequency == 'monthly')
                SelectField<int>(
                  label: 'Day of the month',
                  value: _draft.dayOfMonth,
                  options: [for (var d = 1; d <= 28; d++) SelectOption(value: d, label: 'Day $d')],
                  onChanged: (v) => setState(() => _draft = _draft.copyWith(dayOfMonth: v)),
                ),
              SelectField<int>(
                label: 'Time',
                value: _draft.sendHour,
                options: [for (var h = 0; h < 24; h++) SelectOption(value: h, label: hourLabel(h))],
                onChanged: (v) => setState(() => _draft = _draft.copyWith(sendHour: v)),
              ),
              Text(
                '${scheduleTimingText(frequency: _draft.frequency, sendHour: _draft.sendHour, weekday: _draft.weekday, dayOfMonth: _draft.dayOfMonth)}. '
                '${frequencyPeriodText(_draft.frequency)}',
                style: text.bodySmall?.copyWith(color: palette.muted),
              ),
            ],
          ),
          FormSection(
            title: 'Who gets it',
            subtitle: 'Up to $maxScheduleRecipients email addresses',
            children: [
              AppTextField(
                label: 'Email addresses',
                controller: _recipients,
                hint: 'owner@example.com, manager@example.com',
                helper: 'Separate addresses with a comma or a space.',
                keyboardType: TextInputType.emailAddress,
                minLines: 1,
                maxLines: 3,
                inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[<>"]'))],
              ),
            ],
          ),
          FormSection(
            title: 'What it includes',
            gap: Sp.sm,
            children: [
              for (final s in scheduleSections)
                SwitchRow(
                  title: s.label,
                  subtitle: s.hint,
                  value: _draft.include.contains(s.key),
                  onChanged: (on) => _toggleSection(s.key, on),
                ),
            ],
          ),
          FormSection(
            title: 'Branch and status',
            children: [
              SelectField<String>(
                label: 'Branch',
                value: _draft.branchId ?? '',
                options: [
                  const SelectOption(value: '', label: 'All branches'),
                  for (final b in branches) SelectOption(value: b.id, label: b.name),
                ],
                onChanged: (v) => setState(() => _draft = (v == null || v.isEmpty) ? _draft.copyWith(clearBranch: true) : _draft.copyWith(branchId: v)),
              ),
              SwitchRow(
                title: 'Send this report',
                subtitle: 'Turn off to pause it without deleting it.',
                value: _draft.isActive,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(isActive: v)),
              ),
            ],
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.lg),
              child: Text(_problem!, style: text.bodyMedium?.copyWith(color: palette.danger)),
            ),
        ],
      ),
    );
  }
}
