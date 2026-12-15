import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/session/models.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../loyalty/loyalty_models.dart';
import '../loyalty/loyalty_repository.dart';
import 'segment_logic.dart';
import 'segment_models.dart';
import 'segment_providers.dart';
import 'segment_repository.dart';
import 'segment_widgets.dart';

/// Adds or changes a customer segment. The size of the audience updates as the rules change.
class SegmentEditScreen extends ConsumerWidget {
  const SegmentEditScreen({super.key, this.segmentId, this.initialPreset});

  final String? segmentId;

  /// A ready-made group to start from when adding a segment.
  final String? initialPreset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = segmentId == null ? 'New segment' : 'Edit segment';
    final async = ref.watch(segmentListProvider);
    return async.when(
      data: (data) {
        Segment? existing;
        if (segmentId != null) {
          for (final s in data?.segments ?? const <Segment>[]) {
            if (s.id == segmentId) existing = s;
          }
          if (existing == null) {
            return AppPage(
              title: title,
              body: const ErrorState(
                title: 'Segment not found',
                message: 'It may have been deleted. Go back to the list of segments.',
              ),
            );
          }
        }
        return _SegmentForm(
          key: ValueKey(segmentId ?? 'new'),
          title: title,
          existing: existing,
          initialPreset: initialPreset,
        );
      },
      loading: () => AppPage(title: title, body: const SkeletonList(rows: 6)),
      error: (error, _) => AppPage(
        title: title,
        body: ErrorState(message: friendlyError(error), onRetry: () => ref.invalidate(segmentListProvider)),
      ),
    );
  }
}

class _SegmentForm extends ConsumerStatefulWidget {
  const _SegmentForm({super.key, required this.title, required this.existing, required this.initialPreset});

  final String title;
  final Segment? existing;
  final String? initialPreset;

  @override
  ConsumerState<_SegmentForm> createState() => _SegmentFormState();
}

class _SegmentFormState extends ConsumerState<_SegmentForm> {
  late SegmentDraft _d;
  late AudienceKey _audience;
  late final TextEditingController _name;
  late final TextEditingController _description;
  Timer? _timer;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _d = SegmentDraft.from(existing);
    } else {
      final preset = widget.initialPreset;
      _d = SegmentDraft(name: preset == null ? '' : groupLabel(preset), presetKey: preset);
    }
    _name = TextEditingController(text: _d.name);
    _description = TextEditingController(text: _d.description);
    _audience = (_d.rules, _d.presetKey);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  /// Changes the draft and, shortly after the last change, asks for the new audience size.
  void _update(SegmentDraft next) {
    setState(() {
      _d = next;
      _error = null;
    });
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) setState(() => _audience = (_d.rules, _d.presetKey));
    });
  }

  void _rule(String key, Object? value) => _update(_d.copyWith(rules: _d.rules.set(key, value)));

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
      await ref.read(segmentRepositoryProvider).save(businessId, _d);
      ref.invalidate(segmentListProvider);
      ref.invalidate(segmentOverviewProvider);
      if (!mounted) return;
      showToast(context, 'Segment saved.');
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

  Future<void> _delete() async {
    final id = widget.existing?.id;
    if (id == null) return;
    final go = await confirmAction(
      context,
      title: 'Delete ${widget.existing!.name}?',
      message: 'Customers are not deleted. A segment that a campaign uses cannot be deleted.',
      confirmLabel: 'Delete segment',
      destructive: true,
    );
    if (!go || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(segmentRepositoryProvider).delete(id);
      ref.invalidate(segmentListProvider);
      ref.invalidate(segmentOverviewProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  // -- field builders -------------------------------------------------------

  Widget _intField(String label, String key, {String? suffix, String? hint, int? max}) {
    final current = _d.rules.values[key];
    return AppTextField(
      label: label,
      hint: hint,
      optional: true,
      initialValue: current == null ? null : (current as num).toInt().toString(),
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)],
      suffix: suffix == null ? null : Padding(padding: const EdgeInsets.only(right: 12), child: Text(suffix)),
      onChanged: (v) {
        final n = int.tryParse(v.trim());
        _rule(key, n == null ? null : (max != null && n > max ? max : n));
      },
    );
  }

  Widget _moneyField(String label, String key) {
    final current = _d.rules.values[key];
    String? initial;
    if (current is num) initial = current == current.truncate() ? current.toInt().toString() : current.toString();
    return AppTextField(
      label: label,
      optional: true,
      initialValue: initial,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      prefixText: '৳ ',
      onChanged: (v) => _rule(key, parseMoneyText(v)),
    );
  }

  Widget _ratingField(String label, String key) {
    final current = _d.rules.values[key];
    String? initial;
    if (current is num) initial = current == current.truncate() ? current.toInt().toString() : current.toString();
    return AppTextField(
      label: label,
      optional: true,
      hint: '1 to 5',
      initialValue: initial,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (v) {
        final n = double.tryParse(v.trim());
        _rule(key, n == null ? null : n.clamp(1, 5).toDouble());
      },
    );
  }

  Widget _pair(Widget a, Widget b) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Expanded(child: a), const SizedBox(width: Sp.md), Expanded(child: b)],
      );

  Widget _chips({
    required String label,
    required List<(String, String)> options,
    required List<String> selected,
    required ValueChanged<List<String>> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label, optional: true),
        const SizedBox(height: 6),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            for (final o in options)
              FilterChip(
                label: Text(o.$2),
                selected: selected.contains(o.$1),
                onSelected: (on) => onChanged(on ? [...selected, o.$1] : [for (final s in selected) if (s != o.$1) s]),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final rules = _d.rules;
    final tiers = ref.watch(growthConfigProvider).valueOrNull?.tiers ?? const <LoyaltyTier>[];
    final branches = ref.watch(branchesProvider).valueOrNull ?? const <Branch>[];
    final tierNames = <String, String>{for (final t in tiers) if (t.id != null) t.id!: t.name};
    final branchNames = <String, String>{for (final b in branches) b.id: b.name};
    final lines = describeRules(rules, tierNames: tierNames, branchNames: branchNames);
    final problems = _d.validate();
    final rulesProblem = problems['rules'];

    return AppPage(
      title: widget.title,
      subtitle: widget.existing == null ? 'Choose who belongs in this group of customers' : widget.existing!.name,
      bottomBar: StickyActionBar(
        child: AppButton(
          label: widget.existing == null ? 'Save segment' : 'Save changes',
          icon: Icons.check_rounded,
          expand: true,
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PreviewCard(
            audience: _audience,
            pending: _audience.$1 != _d.rules || _audience.$2 != _d.presetKey,
            lines: lines,
            presetKey: _d.presetKey,
            onSeeAll: () => showSegmentMembersSheet(
              context,
              title: _d.name.trim().isEmpty ? 'Customers' : _d.name.trim(),
              rules: _d.rules,
              presetKey: _d.presetKey,
            ),
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Segment',
            children: [
              AppTextField(
                label: 'Name',
                hint: 'Regular lunch guests',
                controller: _name,
                maxLength: 80,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (v) => _update(_d.copyWith(name: v)),
              ),
              AppTextField(
                label: 'Note',
                optional: true,
                hint: 'What this group is for',
                controller: _description,
                maxLength: 240,
                maxLines: 2,
                onChanged: (v) => _update(_d.copyWith(description: v)),
              ),
              SwitchRow(
                title: 'Available for campaigns',
                subtitle: 'Turn this off to hide the segment when choosing who receives a campaign.',
                value: _d.isActive,
                onChanged: (v) => _update(_d.copyWith(isActive: v)),
              ),
            ],
          ),
          FormSection(
            title: 'Start from a group',
            subtitle: 'Optional. The rules below narrow the group further. A customer must match every rule.',
            children: [
              SelectField<String>(
                label: 'Group',
                optional: true,
                hint: 'No group',
                value: _d.presetKey,
                options: [
                  for (final g in presetGroups) SelectOption<String>(value: g.presetKey, label: g.label, subtitle: g.description),
                  for (final g in rfmGroups) SelectOption<String>(value: g.presetKey, label: 'RFM: ${g.label}', subtitle: g.description),
                ],
                onChanged: (v) {
                  if (v != null && _name.text.trim().isEmpty) _name.text = groupLabel(v);
                  _update(_d.copyWith(presetKey: v, name: v != null && _d.name.trim().isEmpty ? groupLabel(v) : null));
                },
              ),
            ],
          ),
          FormSection(
            title: 'Orders',
            subtitle: 'Only completed orders count.',
            children: [
              _pair(_intField('Least orders', RuleKeys.minOrders), _intField('Most orders', RuleKeys.maxOrders)),
              _pair(_moneyField('Least spent in total', RuleKeys.minSpend), _moneyField('Most spent in total', RuleKeys.maxSpend)),
              SegmentedChoice<int>(
                label: 'Order history',
                value: rules.neverOrdered == null ? 0 : (rules.neverOrdered! ? 2 : 1),
                options: const [
                  ChoiceOption(value: 0, label: 'Any'),
                  ChoiceOption(value: 1, label: 'Has ordered'),
                  ChoiceOption(value: 2, label: 'Never ordered'),
                ],
                onChanged: (v) => _rule(RuleKeys.neverOrdered, v == 0 ? null : v == 2),
              ),
            ],
          ),
          FormSection(
            title: 'Recent activity',
            children: [
              _intField('Ordered within the last', RuleKeys.lastOrderWithinDays, suffix: 'days'),
              _intField('Last order more than', RuleKeys.lastOrderBeforeDays, suffix: 'days ago'),
              _intField('First order within the last', RuleKeys.firstOrderWithinDays, suffix: 'days'),
            ],
          ),
          FormSection(
            title: 'Account and loyalty',
            children: [
              SegmentedChoice<int>(
                label: 'Account',
                value: rules.hasAccount == null ? 0 : (rules.hasAccount! ? 1 : 2),
                options: const [
                  ChoiceOption(value: 0, label: 'Any'),
                  ChoiceOption(value: 1, label: 'Signed in'),
                  ChoiceOption(value: 2, label: 'Never signed in'),
                ],
                onChanged: (v) => _rule(RuleKeys.hasAccount, v == 0 ? null : v == 1),
              ),
              _intField('Loyalty points to spend, at least', RuleKeys.minPoints, suffix: 'points'),
              if (tiers.where((t) => t.id != null).isNotEmpty)
                _chips(
                  label: 'Loyalty tier',
                  options: [for (final t in tiers) if (t.id != null) (t.id!, t.name)],
                  selected: rules.tierIds,
                  onChanged: (v) => _rule(RuleKeys.tierIds, v),
                ),
            ],
          ),
          FormSection(
            title: 'Birthday',
            children: [
              _intField('Birthday within the next', RuleKeys.birthdayInDays, suffix: 'days', hint: '0 is today', max: 365),
              SelectField<int>(
                label: 'Birthday month',
                optional: true,
                hint: 'Any month',
                value: rules.birthdayMonth,
                options: [for (var i = 0; i < 12; i++) SelectOption<int>(value: i + 1, label: monthNames[i])],
                onChanged: (v) => _rule(RuleKeys.birthdayMonth, v),
              ),
            ],
          ),
          FormSection(
            title: 'Where and how they order',
            children: [
              _chips(
                label: 'Order type',
                options: const [('dine_in', 'Dine in'), ('takeaway', 'Takeaway'), ('delivery', 'Delivery')],
                selected: rules.orderTypes,
                onChanged: (v) => _rule(RuleKeys.orderTypes, v),
              ),
              if (branches.length > 1)
                _chips(
                  label: 'Branch',
                  options: [for (final b in branches) (b.id, b.name)],
                  selected: rules.branchIds,
                  onChanged: (v) => _rule(RuleKeys.branchIds, v),
                ),
            ],
          ),
          FormSection(
            title: 'Reviews',
            subtitle: 'The average of the ratings a customer gave.',
            children: [
              _pair(_ratingField('Lowest rating', RuleKeys.minRating), _ratingField('Highest rating', RuleKeys.maxRating)),
            ],
          ),
          FormSection(
            title: 'Offers',
            children: [
              SwitchRow(
                title: 'Only customers who agreed to offers',
                subtitle: 'A campaign always skips customers who did not agree. Turn this on to see the real size of the audience here.',
                value: rules.consentedOnly,
                onChanged: (v) => _rule(RuleKeys.consentedOnly, v),
              ),
            ],
          ),
          if (rulesProblem != null && (rules.isNotEmpty || _d.presetKey != null || _d.name.trim().isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(rulesProblem, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.md),
              child: Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
            ),
          if (widget.existing != null)
            AppButton(
              label: 'Delete segment',
              kind: AppButtonKind.text,
              expand: true,
              onPressed: _saving ? null : _delete,
            ),
        ],
      ),
    );
  }
}

/// The size of the audience, in plain words, with a few customers as an example.
class _PreviewCard extends ConsumerWidget {
  const _PreviewCard({
    required this.audience,
    required this.pending,
    required this.lines,
    required this.presetKey,
    required this.onSeeAll,
  });

  final AudienceKey audience;
  final bool pending;
  final List<String> lines;
  final String? presetKey;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final empty = audience.$1.isEmpty && audience.$2 == null;
    Widget content;
    if (empty) {
      content = const SegmentNote('Choose a group or add a rule to see who matches.');
    } else {
      final async = ref.watch(segmentPreviewProvider(audience));
      content = async.when(
        loading: () => const SkeletonBox(height: 64),
        error: (error, _) => SegmentNote(friendlyError(error), icon: Icons.error_outline_rounded, warning: true),
        data: (p) {
          if (p == null) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: Sp.xl,
                runSpacing: Sp.md,
                children: [
                  SegmentFigure(value: '${p.count}', label: p.count == 1 ? 'Customer matches' : 'Customers match'),
                  SegmentFigure(value: '${p.consented}', label: 'Can receive offers'),
                  SegmentFigure(value: p.averageOrders.toStringAsFixed(1), label: 'Orders each'),
                  SegmentFigure(value: formatMoney(p.averageSpend), label: 'Spent each'),
                ],
              ),
              if (p.notConsented > 0) ...[
                const SizedBox(height: Sp.sm),
                SegmentNote(
                  '${p.notConsented} ${p.notConsented == 1 ? 'customer has' : 'customers have'} not agreed to offers, so no campaign will message them.',
                  warning: true,
                ),
              ],
              if (p.sample.isNotEmpty) ...[
                const SizedBox(height: Sp.md),
                Text(
                  p.sample.take(5).map((s) => memberName(s.name)).join(', ') + (p.count > 5 ? ' and more' : ''),
                  style: context.textStyles.bodyMedium,
                ),
                TextButton(onPressed: onSeeAll, child: const Text('See all customers')),
              ],
            ],
          );
        },
      );
    }
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Who matches', style: context.textStyles.titleMedium)),
              if (pending) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          const SizedBox(height: Sp.md),
          content,
          if (lines.isNotEmpty || presetKey != null) ...[
            const SizedBox(height: Sp.md),
            Text('In plain words', style: context.textStyles.labelLarge?.copyWith(color: palette.muted)),
            const SizedBox(height: Sp.xs),
            if (presetKey != null) Text(groupLabel(presetKey), style: context.textStyles.bodyMedium),
            for (final line in lines) Text(line, style: context.textStyles.bodyMedium),
          ],
        ],
      ),
    );
  }
}
