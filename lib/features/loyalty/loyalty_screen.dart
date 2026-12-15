import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_providers.dart';
import 'loyalty_logic.dart';
import 'loyalty_models.dart';
import 'loyalty_repository.dart';

/// Customer accounts, reviews and the points program: switches, the earning
/// and spending rules, and the tiers.
class LoyaltyScreen extends ConsumerWidget {
  const LoyaltyScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(growthConfigProvider);
    try {
      await ref.read(growthConfigProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(growthConfigProvider);
    final canEdit = ref.watch(accessProfileProvider).has(Perm.businessManage);

    return AppPage(
      title: 'Loyalty and points',
      subtitle: 'Customer accounts, reviews, points and tiers',
      onRefresh: () => _reload(ref),
      body: AsyncValueView<GrowthConfig>(
        value: async,
        onRetry: () => _reload(ref),
        loading: const SkeletonList(rows: 6),
        data: (config) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListGroup(
              title: 'Program',
              children: [
                ListRow(title: 'Signed in customers', trailing: Text('${config.members}')),
                ListRow(title: 'Points held by customers', trailing: Text('${config.pointsOutstanding}')),
              ],
            ),
            const SizedBox(height: Sp.xl),
            _SettingsForm(config: config, canEdit: canEdit, onSaved: () => _reload(ref)),
            const SizedBox(height: Sp.xl),
            _TiersSection(config: config, canEdit: canEdit, onSaved: () => _reload(ref)),
          ],
        ),
      ),
    );
  }
}

class _SettingsForm extends ConsumerStatefulWidget {
  const _SettingsForm({required this.config, required this.canEdit, required this.onSaved});

  final GrowthConfig config;
  final bool canEdit;
  final Future<void> Function() onSaved;

  @override
  ConsumerState<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<_SettingsForm> {
  late GrowthSettings _s = widget.config.settings;
  late final TextEditingController _earnPer = TextEditingController(text: _plain(_s.earnPer));
  late final TextEditingController _earnPoints = TextEditingController(text: '${_s.earnPoints}');
  late final TextEditingController _redeemValue = TextEditingController(text: _plain(_s.redeemValue));
  late final TextEditingController _minRedeem = TextEditingController(text: '${_s.minRedeemPoints}');
  late final TextEditingController _maxPercent = TextEditingController(text: '${_s.maxRedeemPercent}');
  late final TextEditingController _birthday = TextEditingController(text: '${_s.birthdayBonusPoints}');
  bool _saving = false;
  String? _error;

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  @override
  void dispose() {
    for (final c in [_earnPer, _earnPoints, _redeemValue, _minRedeem, _maxPercent, _birthday]) {
      c.dispose();
    }
    super.dispose();
  }

  GrowthSettings _current() => _s.copyWith(
        earnPer: double.tryParse(_earnPer.text.trim()) ?? 0,
        earnPoints: int.tryParse(_earnPoints.text.trim()) ?? 0,
        redeemValue: double.tryParse(_redeemValue.text.trim()) ?? 0,
        minRedeemPoints: int.tryParse(_minRedeem.text.trim()) ?? 0,
        maxRedeemPercent: int.tryParse(_maxPercent.text.trim()) ?? 0,
        birthdayBonusPoints: int.tryParse(_birthday.text.trim()) ?? 0,
      );

  Future<void> _save() async {
    final settings = _current();
    final problem = settings.loyaltyEnabled ? validateSettings(settings) : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(loyaltyRepositoryProvider).saveSettings(businessId, settings);
      await widget.onSaved();
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, 'Settings saved.');
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Widget _number(String label, TextEditingController controller, {String? helper, bool decimal = false}) {
    return AppTextField(
      label: label,
      controller: controller,
      helper: helper,
      enabled: widget.canEdit,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      inputFormatters: [FilteringTextInputFormatter.allow(decimal ? RegExp(r'[0-9.]') : RegExp(r'[0-9]'))],
      onChanged: (_) => setState(() {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currency = ref.watch(businessCurrencyProvider);
    final current = _current();
    final canEdit = widget.canEdit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FormSection(
          title: 'Accounts and feedback',
          children: [
            SwitchRow(
              title: 'Customer accounts',
              subtitle: 'Guests sign in with a phone code to see orders, favourites and points',
              value: _s.accountsEnabled,
              enabled: canEdit,
              onChanged: (v) => setState(() => _s = _s.copyWith(accountsEnabled: v)),
            ),
            SwitchRow(
              title: 'Reviews and complaints',
              subtitle: 'Guests can rate an order and send a complaint',
              value: _s.feedbackEnabled,
              enabled: canEdit,
              onChanged: (v) => setState(() => _s = _s.copyWith(feedbackEnabled: v)),
            ),
            SwitchRow(
              title: 'Approve reviews first',
              subtitle: 'A review shows on your menu only after you publish it',
              value: _s.feedbackModeration,
              enabled: canEdit && _s.feedbackEnabled,
              onChanged: (v) => setState(() => _s = _s.copyWith(feedbackModeration: v)),
            ),
            SwitchRow(
              title: 'Show reviews on the menu',
              subtitle: 'Published reviews appear on your public menu',
              value: _s.reviewsPublic,
              enabled: canEdit && _s.feedbackEnabled,
              onChanged: (v) => setState(() => _s = _s.copyWith(reviewsPublic: v)),
            ),
          ],
        ),
        const SizedBox(height: Sp.xl),
        FormSection(
          title: 'Points',
          subtitle: 'Guests earn points on each order and use them to pay',
          children: [
            SwitchRow(
              title: 'Points program',
              value: _s.loyaltyEnabled,
              enabled: canEdit,
              onChanged: (v) => setState(() => _s = _s.copyWith(loyaltyEnabled: v)),
            ),
            if (_s.loyaltyEnabled) ...[
              _number('Spend to earn', _earnPer, helper: 'Amount in $currency that earns the points below', decimal: true),
              _number('Points earned', _earnPoints, helper: 'Points for each amount above'),
              _number('Value of one point', _redeemValue, helper: 'Taken off the bill in $currency', decimal: true),
              _number('Least points to use', _minRedeem),
              _number('Most of an order points may pay', _maxPercent, helper: 'In percent, from 1 to 100'),
              _number('Birthday bonus', _birthday, helper: 'Points given in the guest\'s birthday month, 0 for none'),
              Container(
                padding: const EdgeInsets.all(Sp.md),
                decoration: BoxDecoration(
                  color: context.palette.line.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(Rad.control),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in loyaltyExplanations(current, (n) => formatMoney(n, currency: currency)))
                      Padding(
                        padding: const EdgeInsets.only(bottom: Sp.xs),
                        child: Text(line, style: context.textStyles.bodySmall),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: Sp.md),
          Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: context.colors.error)),
        ],
        if (canEdit) ...[
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Save settings', loading: _saving, expand: true, onPressed: _saving ? null : _save),
        ],
      ],
    );
  }
}

class _TiersSection extends ConsumerWidget {
  const _TiersSection({required this.config, required this.canEdit, required this.onSaved});

  final GrowthConfig config;
  final bool canEdit;
  final Future<void> Function() onSaved;

  Future<void> _save(BuildContext context, WidgetRef ref, List<LoyaltyTier> tiers, String done) async {
    final problem = validateTiers(tiers);
    if (problem != null) {
      showToast(context, problem, isError: true);
      return;
    }
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    try {
      await ref.read(loyaltyRepositoryProvider).saveTiers(businessId, sortedTiers(tiers));
      await onSaved();
      if (context.mounted) showToast(context, done);
    } catch (error) {
      if (context.mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, LoyaltyTier? tier) async {
    final result = await showAppSheet<LoyaltyTier>(
      context,
      title: tier == null ? 'Add a tier' : 'Edit tier',
      builder: (_) => _TierForm(tier: tier),
    );
    if (result == null || !context.mounted) return;
    final list = [
      for (final t in config.tiers)
        if (t.id != tier?.id || tier == null) t,
      result,
    ];
    await _save(context, ref, list, tier == null ? 'Tier added.' : 'Tier saved.');
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, LoyaltyTier tier) async {
    final ok = await confirmAction(
      context,
      title: 'Remove ${tier.name}?',
      message: 'Guests in this tier move to the tier below. Offers meant for it must be changed first.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await _save(context, ref, [for (final t in config.tiers) if (t.id != tier.id) t], 'Tier removed.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiers = sortedTiers(config.tiers);
    return ListGroup(
      title: 'Tiers',
      trailing: canEdit && tiers.length < 8
          ? TextButton(onPressed: () => _edit(context, ref, null), child: const Text('Add tier'))
          : null,
      children: [
        if (tiers.isEmpty)
          const ListRow(
            title: 'No tiers yet',
            subtitle: 'Tiers reward regulars: for example Silver from 500 points, with faster earning.',
            leading: IconBadge(Icons.workspace_premium_outlined),
          ),
        for (final t in tiers)
          ListRow(
            title: t.name,
            subtitle: [
              'From ${t.minPoints} points',
              if (t.earnMultiplier > 1) 'earns ${t.earnMultiplier}x',
              if ((t.perkEn ?? '').isNotEmpty) t.perkEn!,
            ].join(', '),
            leading: const IconBadge(Icons.workspace_premium_outlined),
            trailing: canEdit
                ? IconButton(
                    tooltip: 'Remove ${t.name}',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _remove(context, ref, t),
                  )
                : null,
            onTap: canEdit ? () => _edit(context, ref, t) : null,
          ),
      ],
    );
  }
}

class _TierForm extends StatefulWidget {
  const _TierForm({this.tier});

  final LoyaltyTier? tier;

  @override
  State<_TierForm> createState() => _TierFormState();
}

class _TierFormState extends State<_TierForm> {
  late final TextEditingController _nameEn = TextEditingController(text: widget.tier?.nameEn ?? '');
  late final TextEditingController _nameBn = TextEditingController(text: widget.tier?.nameBn ?? '');
  late final TextEditingController _perkEn = TextEditingController(text: widget.tier?.perkEn ?? '');
  late final TextEditingController _perkBn = TextEditingController(text: widget.tier?.perkBn ?? '');
  late final TextEditingController _points = TextEditingController(text: widget.tier == null ? '' : '${widget.tier!.minPoints}');
  late final TextEditingController _multiplier = TextEditingController(text: '${widget.tier?.earnMultiplier ?? 1}');
  String? _error;

  @override
  void dispose() {
    for (final c in [_nameEn, _nameBn, _perkEn, _perkBn, _points, _multiplier]) {
      c.dispose();
    }
    super.dispose();
  }

  void _done() {
    final tier = LoyaltyTier(
      id: widget.tier?.id,
      nameEn: _nameEn.text.trim(),
      nameBn: _nameBn.text.trim(),
      minPoints: int.tryParse(_points.text.trim()) ?? 0,
      earnMultiplier: double.tryParse(_multiplier.text.trim()) ?? 0,
      perkEn: _perkEn.text.trim(),
      perkBn: _perkBn.text.trim(),
    );
    final problem = validateTiers([tier]);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.of(context).pop(tier);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BilingualFields(label: 'Tier name', englishController: _nameEn, banglaController: _nameBn, requireOne: true),
            const SizedBox(height: Sp.md),
            AppTextField(
              label: 'Points needed',
              helper: 'Lifetime points a guest must have earned',
              controller: _points,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            ),
            const SizedBox(height: Sp.md),
            AppTextField(
              label: 'Earning multiplier',
              helper: 'From 1 to 10. 1.5 means 50 percent more points',
              controller: _multiplier,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: Sp.md),
            BilingualFields(label: 'Perk', englishController: _perkEn, banglaController: _perkBn, optional: true),
            if (_error != null) ...[
              const SizedBox(height: Sp.sm),
              Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: context.colors.error)),
            ],
            const SizedBox(height: Sp.lg),
            AppButton(label: 'Done', expand: true, onPressed: _done),
          ],
        ),
      ),
    );
  }
}
