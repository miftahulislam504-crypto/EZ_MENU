import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/logic/access.dart';
import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../growth/growth_providers.dart';
import '../loyalty/loyalty_models.dart';
import '../loyalty/loyalty_repository.dart';
import 'promotion_logic.dart';
import 'promotion_models.dart';
import 'promotions_repository.dart';
import 'widgets/promo_form_parts.dart';

final _offerProvider = FutureProvider.autoDispose.family<Promotion, String>((ref, id) {
  return ref.watch(promotionsRepositoryProvider).promotion(id);
});

/// Creates an offer or promo code, or edits one.
class OfferEditScreen extends ConsumerWidget {
  const OfferEditScreen({super.key, this.offerId});

  final String? offerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEdit = ref.watch(accessProfileProvider).has(Perm.discountApprove);
    final title = offerId == null ? 'New offer' : 'Edit offer';
    if (!canEdit) {
      return const AppPage(
        title: 'Offer',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot change offers',
          message: 'Ask the owner to give you the discount approval permission.',
        ),
      );
    }
    if (offerId == null) return _OfferForm(title: title, draft: OfferDraft());
    final async = ref.watch(_offerProvider(offerId!));
    return async.when(
      data: (p) => _OfferForm(title: title, draft: OfferDraft.from(p)),
      loading: () => AppPage(title: title, body: const SkeletonList(rows: 6)),
      error: (error, _) => AppPage(
        title: title,
        body: ErrorState(message: friendlyError(error), onRetry: () => ref.invalidate(_offerProvider(offerId!))),
      ),
    );
  }
}

class _OfferForm extends ConsumerStatefulWidget {
  const _OfferForm({required this.title, required this.draft});

  final String title;
  final OfferDraft draft;

  @override
  ConsumerState<_OfferForm> createState() => _OfferFormState();
}

class _OfferFormState extends ConsumerState<_OfferForm> {
  late final OfferDraft _d = widget.draft;
  late final TextEditingController _nameEn = TextEditingController(text: _d.nameEn);
  late final TextEditingController _nameBn = TextEditingController(text: _d.nameBn);
  late final TextEditingController _descEn = TextEditingController(text: _d.descriptionEn);
  late final TextEditingController _descBn = TextEditingController(text: _d.descriptionBn);
  late final TextEditingController _code = TextEditingController(text: _d.code);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_nameEn, _nameBn, _descEn, _descBn, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  void _touch(VoidCallback change) => setState(() {
        change();
        _error = null;
      });

  Future<void> _save() async {
    _d
      ..nameEn = _nameEn.text
      ..nameBn = _nameBn.text
      ..descriptionEn = _descEn.text
      ..descriptionBn = _descBn.text
      ..code = _code.text;
    final problem = validateOffer(_d);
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
      await ref.read(promotionsRepositoryProvider).savePromotion(businessId, _d.id, _d.toRpc());
      ref.invalidate(promotionsProvider);
      if (!mounted) return;
      showToast(context, _d.isNew ? 'Offer created.' : 'Offer saved.');
      context.pop();
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseTargets() async {
    if (_d.scope == PromoScope.categories) {
      final picked = await pickCategories(context, selected: _d.categoryIds);
      if (picked != null) _touch(() => _d.categoryIds = picked);
    } else {
      final picked = await pickDishes(context, selected: _d.itemIds, title: 'Dishes for this offer');
      if (picked != null) _touch(() => _d.itemIds = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currency = ref.watch(businessCurrencyProvider);
    String money(num v) => formatMoney(v, currency: currency);
    final tiers = ref.watch(growthConfigProvider).valueOrNull?.tiers ?? const <LoyaltyTier>[];
    final tierNames = {for (final t in tiers) if (t.id != null) t.id!: t.name};
    final text = context.textStyles;
    final palette = context.palette;
    final percentLike = _d.kind == PromoKind.percent || _d.kind == PromoKind.fixed;
    final scopeOptions = [
      if (!_d.needsTargets) const SelectOption(value: PromoScope.order, label: 'The whole order'),
      const SelectOption(value: PromoScope.items, label: 'Chosen dishes'),
      const SelectOption(value: PromoScope.categories, label: 'Chosen categories'),
    ];
    final onTargets = _d.scope != PromoScope.order || _d.needsTargets;
    final targetCount = _d.scope == PromoScope.categories ? _d.categoryIds.length : _d.itemIds.length;

    final decimal = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
    final whole = [FilteringTextInputFormatter.digitsOnly];

    return AppPage(
      title: widget.title,
      subtitle: _d.isNew ? 'Set what the offer does, who gets it and when' : null,
      bottomBar: StickyActionBar(
        child: AppButton(
          label: _d.isNew ? 'Create offer' : 'Save changes',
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
            title: 'Basics',
            children: [
              SegmentedChoice<bool>(
                label: 'How guests get it',
                value: _d.isCode,
                onChanged: (v) => _touch(() => _d.isCode = v),
                options: const [
                  ChoiceOption(value: false, label: 'Automatic'),
                  ChoiceOption(value: true, label: 'Promo code'),
                ],
              ),
              if (_d.isCode)
                AppTextField(
                  label: 'Promo code',
                  controller: _code,
                  textCapitalization: TextCapitalization.characters,
                  helper: 'Guests type this at checkout. Letters, numbers, dashes.',
                  maxLength: 24,
                  suffix: TextButton(
                    onPressed: () => setState(() => _code.text = generateCode()),
                    child: const Text('Generate'),
                  ),
                  onChanged: (_) => setState(() => _error = null),
                ),
              BilingualFields(
                label: 'Offer name',
                englishController: _nameEn,
                banglaController: _nameBn,
                requireOne: true,
              ),
              BilingualFields(
                label: 'Description',
                englishController: _descEn,
                banglaController: _descBn,
                optional: true,
                maxLines: 2,
              ),
              SwitchRow(
                title: 'Offer is on',
                subtitle: 'Turn off to pause it without deleting it.',
                value: _d.isActive,
                onChanged: (v) => _touch(() => _d.isActive = v),
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Discount',
            children: [
              SelectField<PromoKind>(
                label: 'Type of offer',
                value: _d.kind,
                options: [
                  for (final k in PromoKind.values) SelectOption(value: k, label: k.label),
                ],
                onChanged: (v) {
                  if (v != null) _touch(() => _d.setKind(v));
                },
              ),
              if (percentLike)
                AppTextField(
                  key: ValueKey('value-${_d.kind.value}'),
                  label: _d.kind == PromoKind.percent ? 'Percent off' : 'Amount off',
                  initialValue: _d.value,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: decimal,
                  suffix: Text(_d.kind == PromoKind.percent ? '%' : currency),
                  onChanged: (v) => _touch(() => _d.value = v),
                ),
              if (_d.kind == PromoKind.percent)
                AppTextField(
                  label: 'Most to take off',
                  initialValue: _d.maxDiscount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: decimal,
                  optional: true,
                  helper: 'A cap on the discount, for example 200.',
                  onChanged: (v) => _touch(() => _d.maxDiscount = v),
                ),
              if (_d.kind == PromoKind.bogo) ...[
                Row(
                  children: [
                    Expanded(
                      child: AppTextField(
                        label: 'Buy',
                        initialValue: _d.buyQty,
                        keyboardType: TextInputType.number,
                        inputFormatters: whole,
                        onChanged: (v) => _touch(() => _d.buyQty = v),
                      ),
                    ),
                    const SizedBox(width: Sp.md),
                    Expanded(
                      child: AppTextField(
                        label: 'Get',
                        initialValue: _d.getQty,
                        keyboardType: TextInputType.number,
                        inputFormatters: whole,
                        onChanged: (v) => _touch(() => _d.getQty = v),
                      ),
                    ),
                  ],
                ),
                AppTextField(
                  label: 'Discount on the dishes they get',
                  initialValue: _d.getPercent,
                  keyboardType: TextInputType.number,
                  inputFormatters: whole,
                  suffix: const Text('%'),
                  helper: '100 means free.',
                  onChanged: (v) => _touch(() => _d.getPercent = v),
                ),
              ],
              if (_d.kind == PromoKind.bundle)
                Row(
                  children: [
                    Expanded(
                      child: AppTextField(
                        label: 'Dishes in a bundle',
                        initialValue: _d.bundleQty,
                        keyboardType: TextInputType.number,
                        inputFormatters: whole,
                        onChanged: (v) => _touch(() => _d.bundleQty = v),
                      ),
                    ),
                    const SizedBox(width: Sp.md),
                    Expanded(
                      child: AppTextField(
                        label: 'Bundle price',
                        initialValue: _d.bundlePrice,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: decimal,
                        suffix: Text(currency),
                        onChanged: (v) => _touch(() => _d.bundlePrice = v),
                      ),
                    ),
                  ],
                ),
              AppTextField(
                label: 'Minimum order',
                initialValue: _d.minOrder,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: decimal,
                suffix: Text(currency),
                optional: true,
                onChanged: (v) => _touch(() => _d.minOrder = v),
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Applies to',
            children: [
              SelectField<PromoScope>(
                label: 'Discount is worked out on',
                value: _d.scope == PromoScope.order && _d.needsTargets ? PromoScope.items : _d.scope,
                options: scopeOptions,
                onChanged: (v) {
                  if (v != null) _touch(() => _d.scope = v);
                },
              ),
              if (onTargets)
                ListRow(
                  title: _d.scope == PromoScope.categories ? 'Categories' : 'Dishes',
                  subtitle: targetCount == 0
                      ? 'None chosen yet'
                      : plural(targetCount, _d.scope == PromoScope.categories ? 'category' : 'dish'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _chooseTargets,
                ),
              SwitchRow(
                title: 'Include combos',
                subtitle: 'Let this offer also discount combos in the order.',
                value: _d.includeCombos,
                onChanged: (v) => _touch(() => _d.includeCombos = v),
              ),
              SwitchRow(
                title: 'Can be used with other offers',
                value: _d.combinable,
                onChanged: (v) => _touch(() => _d.combinable = v),
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Who gets it',
            children: [
              SelectField<PromoAudience>(
                label: 'Guests',
                value: _d.audience,
                options: [
                  for (final a in PromoAudience.values) SelectOption(value: a, label: a.label),
                ],
                onChanged: (v) {
                  if (v != null) _touch(() => _d.audience = v);
                },
              ),
              if (_d.audience == PromoAudience.tier)
                SelectField<String>(
                  label: 'Loyalty tier',
                  value: _d.tierId,
                  hint: tiers.isEmpty ? 'No tiers yet' : 'Choose a tier',
                  options: [
                    for (final t in tiers)
                      if (t.id != null) SelectOption(value: t.id!, label: t.name),
                  ],
                  onChanged: (v) => _touch(() => _d.tierId = v),
                ),
              if (_d.audience == PromoAudience.selected)
                ListRow(
                  title: 'Chosen guests',
                  subtitle: _d.customers.isEmpty
                      ? 'None chosen yet'
                      : _d.customers.take(3).map((c) => c.label).join(', ') +
                          (_d.customers.length > 3 ? ' and ${_d.customers.length - 3} more' : ''),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    final picked = await pickCustomers(context, selected: _d.customers);
                    if (picked != null) _touch(() => _d.customers = picked);
                  },
                ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'When',
            children: [
              OrderTypesPicker(selected: _d.orderTypes, onChanged: (v) => _touch(() => _d.orderTypes = v)),
              DateTimeField(label: 'Starts', value: _d.startsAt, onChanged: (v) => _touch(() => _d.startsAt = v)),
              DateTimeField(label: 'Ends', value: _d.endsAt, onChanged: (v) => _touch(() => _d.endsAt = v)),
              DaysPicker(days: _d.days, onChanged: (v) => _touch(() => _d.days = v)),
              TimeWindowFields(
                from: _d.timeFrom,
                to: _d.timeTo,
                onChanged: (f, t) => _touch(() {
                  _d.timeFrom = f;
                  _d.timeTo = t;
                }),
              ),
              BranchesPicker(selected: _d.branchIds, onChanged: (v) => _touch(() => _d.branchIds = v)),
            ],
          ),
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Limits',
            subtitle: 'Leave empty for no limit.',
            children: [
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Times in total',
                      initialValue: _d.usageLimit,
                      keyboardType: TextInputType.number,
                      inputFormatters: whole,
                      optional: true,
                      onChanged: (v) => _touch(() => _d.usageLimit = v),
                    ),
                  ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: AppTextField(
                      label: 'Times per guest',
                      initialValue: _d.perCustomerLimit,
                      keyboardType: TextInputType.number,
                      inputFormatters: whole,
                      optional: true,
                      onChanged: (v) => _touch(() => _d.perCustomerLimit = v),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          Container(
            padding: const EdgeInsets.all(Sp.lg),
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(Rad.panel),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('In words', style: text.labelLarge),
                const SizedBox(height: Sp.xs),
                Text(offerSummary(_d, money, tierNames: tierNames), style: text.bodyMedium),
              ],
            ),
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
