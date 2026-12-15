import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../promotions/promotion_models.dart';
import '../promotions/promotions_repository.dart';
import '../segments/segment_logic.dart';
import '../segments/segment_models.dart';
import '../segments/segment_providers.dart';
import '../segments/segment_widgets.dart';
import 'campaign_logic.dart';
import 'campaign_models.dart';
import 'campaign_providers.dart';
import 'campaign_repository.dart';

/// Adds or changes a campaign: who receives it, what it says, and when it is sent.
class CampaignEditScreen extends ConsumerWidget {
  const CampaignEditScreen({super.key, this.campaignId, this.newAutomation});

  final String? campaignId;

  /// The automation to start from (`welcome`, `thank_you`, `win_back`, `birthday`), or null for a
  /// new one-time campaign. Ignored when [campaignId] is set.
  final String? newAutomation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = campaignId == null ? 'New campaign' : 'Edit campaign';
    final async = ref.watch(campaignListProvider);
    return async.when(
      data: (data) {
        Campaign? existing;
        if (campaignId != null) {
          for (final c in data?.campaigns ?? const <Campaign>[]) {
            if (c.id == campaignId) existing = c;
          }
          if (existing == null) {
            return AppPage(
              title: title,
              body: const ErrorState(
                title: 'Campaign not found',
                message: 'It may have been deleted. Go back to the list of campaigns.',
              ),
            );
          }
        }
        return _CampaignForm(
          key: ValueKey(campaignId ?? 'new-${newAutomation ?? 'one_time'}'),
          title: title,
          existing: existing,
          newAutomation: newAutomation,
        );
      },
      loading: () => AppPage(title: title, body: const SkeletonList(rows: 6)),
      error: (error, _) => AppPage(
        title: title,
        body: ErrorState(message: friendlyError(error), onRetry: () => ref.invalidate(campaignListProvider)),
      ),
    );
  }
}

class _CampaignForm extends ConsumerStatefulWidget {
  const _CampaignForm({super.key, required this.title, required this.existing, required this.newAutomation});

  final String title;
  final Campaign? existing;
  final String? newAutomation;

  @override
  ConsumerState<_CampaignForm> createState() => _CampaignFormState();
}

class _CampaignFormState extends ConsumerState<_CampaignForm> {
  late CampaignDraft _d;
  late final TextEditingController _name;
  late final TextEditingController _subjectEn;
  late final TextEditingController _subjectBn;
  late final TextEditingController _bodyEn;
  late final TextEditingController _bodyBn;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _d = CampaignDraft.from(existing);
    } else if (widget.newAutomation != null) {
      _d = CampaignDraft.automationOf(widget.newAutomation!);
    } else {
      _d = const CampaignDraft();
    }
    _name = TextEditingController(text: _d.name);
    _subjectEn = TextEditingController(text: _d.subjectEn);
    _subjectBn = TextEditingController(text: _d.subjectBn);
    _bodyEn = TextEditingController(text: _d.bodyEn);
    _bodyBn = TextEditingController(text: _d.bodyBn);
  }

  @override
  void dispose() {
    _name.dispose();
    _subjectEn.dispose();
    _subjectBn.dispose();
    _bodyEn.dispose();
    _bodyBn.dispose();
    super.dispose();
  }

  void _update(CampaignDraft next) => setState(() {
        _d = next;
        _error = null;
      });

  /// Puts a placeholder such as {name} where the cursor is.
  void _insert(TextEditingController c, String placeholder, CampaignDraft Function(String text) apply) {
    final token = '{$placeholder}';
    final text = c.text;
    final sel = c.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final next = text.replaceRange(start, end, token);
    c.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: start + token.length));
    _update(apply(next));
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final current = _d.sendAt?.toLocal() ?? now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: current.isBefore(now) ? now : current,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current));
    if (time == null || !mounted) return;
    _update(_d.copyWith(sendAt: DateTime(date.year, date.month, date.day, time.hour, time.minute)));
  }

  Future<void> _save() async {
    final problems = _d.validate();
    if (problems.isNotEmpty) {
      setState(() => _error = problems.values.first);
      return;
    }
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(campaignRepositoryProvider).save(businessId, _d);
      ref.invalidate(campaignListProvider);
      if (_d.id != null) {
        ref.invalidate(campaignPreviewProvider(_d.id!));
        ref.invalidate(campaignResultsProvider(_d.id!));
      }
      if (!mounted) return;
      showToast(context, widget.existing == null ? 'Saved as a draft. Open it to start sending.' : 'Campaign saved.');
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Widget _smsLine(String body, {required bool bangla, required String restaurant, required String? code}) {
    if (_d.channel != 'sms' || body.trim().isEmpty) return const SizedBox.shrink();
    final info = smsEstimate(body, restaurant: restaurant, code: code, bangla: bangla);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SegmentNote(
        info.isLong ? '${smsInfoText(info)}. A longer text costs more to send.' : smsInfoText(info),
        icon: Icons.sms_outlined,
        warning: info.isLong,
      ),
    );
  }

  Widget _placeholders(TextEditingController c, CampaignDraft Function(String text) apply) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: Sp.sm,
        runSpacing: Sp.xs,
        children: [
          for (final p in campaignPlaceholders)
            ActionChip(
              label: Text('{$p}'),
              visualDensity: VisualDensity.compact,
              onPressed: () => _insert(c, p, apply),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final restaurant = ref.watch(currentBusinessProvider).valueOrNull?.name ?? 'Your restaurant';
    final segments = [for (final s in ref.watch(segmentListProvider).valueOrNull?.segments ?? const <Segment>[]) if (s.isActive || s.id == _d.segmentId) s];
    final promotions = [for (final p in ref.watch(promotionsProvider).valueOrNull ?? const <Promotion>[]) if ((p.code ?? '').isNotEmpty) p];
    final promoCode = () {
      for (final p in promotions) {
        if (p.id == _d.promoId) return p.code;
      }
      return null;
    }();
    final kind = automationKind(_d.automation);
    final email = _d.channel == 'email';
    final problems = _d.validate();

    return AppPage(
      title: widget.title,
      subtitle: _d.isAutomation ? '${kind?.label ?? 'Automation'} automation' : 'One-time campaign',
      bottomBar: StickyActionBar(
        child: AppButton(
          label: widget.existing == null ? 'Save draft' : 'Save changes',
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
            title: 'Campaign',
            children: [
              AppTextField(
                label: 'Name',
                hint: _d.isAutomation ? 'Welcome message' : 'Weekend offer for regulars',
                controller: _name,
                maxLength: 80,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (v) => _update(_d.copyWith(name: v)),
              ),
              if (_d.isAutomation && kind != null) ...[
                AppTextField(
                  label: kind.whenLabel,
                  initialValue: _d.triggerValue?.toString(),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                  helper: kind.key == 'birthday' ? '0 sends on the birthday itself.' : kind.hint,
                  onChanged: (v) => _update(_d.copyWith(triggerValue: int.tryParse(v.trim()))),
                ),
                SegmentNote(
                  triggerText(_d.automation, _d.triggerValue),
                  icon: Icons.schedule_rounded,
                ),
              ],
              SegmentedChoice<String>(
                label: 'Send by',
                value: _d.channel,
                options: const [
                  ChoiceOption(value: 'sms', label: 'SMS', icon: Icons.sms_outlined),
                  ChoiceOption(value: 'email', label: 'Email', icon: Icons.mail_outline_rounded),
                ],
                onChanged: (v) => _update(_d.copyWith(channel: v)),
              ),
            ],
          ),
          FormSection(
            title: _d.isAutomation ? 'Narrow who receives it' : 'Who receives it',
            subtitle: _d.isAutomation
                ? 'Optional. Leave both empty to include every customer who is due.'
                : 'Choose a saved segment or a ready-made group.',
            children: [
              SelectField<String>(
                label: 'Saved segment',
                optional: true,
                hint: segments.isEmpty ? 'No saved segments' : 'None',
                value: _d.segmentId,
                options: [for (final s in segments) SelectOption<String>(value: s.id, label: s.name, subtitle: audienceText(s.members, s.consented))],
                onChanged: (v) => _update(_d.copyWith(segmentId: v, presetKey: v == null ? _d.presetKey : null)),
              ),
              SelectField<String>(
                label: 'Ready-made group',
                optional: true,
                hint: 'None',
                value: _d.presetKey,
                options: [
                  for (final g in presetGroups) SelectOption<String>(value: g.presetKey, label: g.label, subtitle: g.description),
                  for (final g in rfmGroups) SelectOption<String>(value: g.presetKey, label: 'RFM: ${g.label}', subtitle: g.description),
                ],
                onChanged: (v) => _update(_d.copyWith(presetKey: v, segmentId: v == null ? _d.segmentId : null)),
              ),
              if (problems['audience'] != null)
                Text(problems['audience']!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
            ],
          ),
          FormSection(
            title: 'Message',
            subtitle: 'Write it in English, Bangla or both. Each customer gets the language they use.',
            children: [
              if (email) ...[
                AppTextField(
                  label: 'Subject in English',
                  optional: true,
                  controller: _subjectEn,
                  maxLength: 120,
                  onChanged: (v) => _update(_d.copyWith(subjectEn: v)),
                ),
                AppTextField(
                  label: 'Subject in Bangla',
                  optional: true,
                  controller: _subjectBn,
                  maxLength: 120,
                  onChanged: (v) => _update(_d.copyWith(subjectBn: v)),
                ),
              ],
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppTextField(
                    label: 'Message in English',
                    optional: true,
                    controller: _bodyEn,
                    maxLines: 5,
                    minLines: 3,
                    maxLength: 600,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (v) => _update(_d.copyWith(bodyEn: v)),
                  ),
                  _placeholders(_bodyEn, (t) => _d.copyWith(bodyEn: t)),
                  _smsLine(_d.bodyEn, bangla: false, restaurant: restaurant, code: promoCode),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppTextField(
                    label: 'Message in Bangla',
                    optional: true,
                    controller: _bodyBn,
                    maxLines: 5,
                    minLines: 3,
                    maxLength: 600,
                    onChanged: (v) => _update(_d.copyWith(bodyBn: v)),
                  ),
                  _placeholders(_bodyBn, (t) => _d.copyWith(bodyBn: t)),
                  _smsLine(_d.bodyBn, bangla: true, restaurant: restaurant, code: promoCode),
                ],
              ),
              const SegmentNote(
                '{name} is the customer, {restaurant} is your restaurant, {code} is the offer code and {link} opens your menu. Every message ends with a line that tells the customer how to stop offers.',
              ),
              if (problems['body'] != null)
                Text(problems['body']!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
              if (problems['subject'] != null)
                Text(problems['subject']!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
            ],
          ),
          FormSection(
            title: 'Offer',
            subtitle: 'Optional. Pick an offer with a code so customers can use it, and the results show who used it.',
            children: [
              SelectField<String>(
                label: 'Offer code',
                optional: true,
                hint: promotions.isEmpty ? 'No offers with a code' : 'No offer',
                value: _d.promoId,
                options: [
                  for (final p in promotions)
                    SelectOption<String>(value: p.id, label: '${p.code}  ${p.name}', subtitle: p.isActive ? null : 'Turned off'),
                ],
                onChanged: (v) => _update(_d.copyWith(promoId: v)),
              ),
              if (problems['promo'] != null)
                Text(problems['promo']!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
            ],
          ),
          if (!_d.isAutomation)
            FormSection(
              title: 'When to send',
              children: [
                SegmentedChoice<bool>(
                  value: _d.sendAt != null,
                  options: const [
                    ChoiceOption(value: false, label: 'As soon as scheduled'),
                    ChoiceOption(value: true, label: 'At a set time'),
                  ],
                  onChanged: (later) => _update(_d.copyWith(sendAt: later ? DateTime.now().add(const Duration(hours: 1)) : null)),
                ),
                if (_d.sendAt != null)
                  AppButton(
                    label: formatDateTime(_d.sendAt),
                    icon: Icons.event_outlined,
                    kind: AppButtonKind.tonal,
                    expand: true,
                    onPressed: _pickTime,
                  ),
              ],
            ),
          FormSection(
            title: 'Sending rules',
            subtitle: 'These protect your customers from too many messages.',
            children: [
              AppTextField(
                label: 'Days between messages to one customer',
                initialValue: _d.cooldownDays.toString(),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                helper: 'Counted across all your campaigns.',
                onChanged: (v) => _update(_d.copyWith(cooldownDays: int.tryParse(v.trim()) ?? 0)),
              ),
              AppTextField(
                label: 'Most messages in one run',
                initialValue: _d.perRunLimit.toString(),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                helper: 'The rest follow in the next run.',
                onChanged: (v) => _update(_d.copyWith(perRunLimit: int.tryParse(v.trim()) ?? 0)),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SelectField<int>(
                      label: 'Quiet from',
                      value: _d.quietFrom,
                      options: [for (final h in hoursOfDay) SelectOption<int>(value: h, label: hourLabel(h))],
                      onChanged: (v) => _update(_d.copyWith(quietFrom: v ?? _d.quietFrom)),
                    ),
                  ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: SelectField<int>(
                      label: 'Quiet until',
                      value: _d.quietTo,
                      options: [for (final h in hoursOfDay) SelectOption<int>(value: h, label: hourLabel(h))],
                      onChanged: (v) => _update(_d.copyWith(quietTo: v ?? _d.quietTo)),
                    ),
                  ),
                ],
              ),
              SegmentNote('No messages are sent during quiet hours (${quietText(_d.quietFrom, _d.quietTo)}). Set both to the same time to turn them off.', icon: Icons.bedtime_outlined),
              for (final key in const ['cooldown', 'limit', 'quiet'])
                if (problems[key] != null)
                  Text(problems[key]!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
            ],
          ),
          if (problems['name'] != null || problems['automation'] != null || problems['trigger'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(
                problems['name'] ?? problems['automation'] ?? problems['trigger']!,
                style: context.textStyles.bodyMedium?.copyWith(color: palette.danger),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
            ),
        ],
      ),
    );
  }
}
