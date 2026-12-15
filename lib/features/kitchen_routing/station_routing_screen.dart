import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../kitchen/kitchen_models.dart' show parseHexColor;
import '../kitchen/kitchen_providers.dart';
import 'routing_logic.dart';
import 'routing_models.dart';
import 'routing_providers.dart';
import 'routing_repository.dart';

const SizedBox _gap = SizedBox(height: Sp.lg);

/// Which station each dish goes to. Rules by dish, by category and by order
/// type, a default station for everything else, a preview of where a dish goes
/// and why, and an action that moves waiting lines of open orders.
class StationRoutingScreen extends ConsumerWidget {
  const StationRoutingScreen({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    try {
      await ref.refresh(stationRoutingProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branch = ref.watch(selectedBranchProvider);
    final canManage = ref.watch(accessProfileProvider).has(Perm.operationsManage);
    final async = ref.watch(stationRoutingProvider);
    final loaded = async.valueOrNull;
    final canAdd = branch != null && canManage && loaded != null && loaded.activeStations.isNotEmpty;
    return AppPage(
      title: 'Station routing',
      subtitle: branch == null ? null : (branch.nameEn ?? branch.nameBn),
      scroll: false,
      floatingActionButton: !canAdd
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _editRule(context, ref, branch.id, loaded, null),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add rule'),
            ),
      body: AsyncValueView<StationRoutingView?>(
        value: async,
        onRetry: () => _refresh(ref),
        loading: const SkeletonList(rows: 4),
        data: (view) {
          if (branch == null || view == null) {
            return const EmptyState(
              icon: Icons.storefront_outlined,
              title: 'No branch to show',
              message: 'Station routing belongs to a branch.',
            );
          }
          if (view.stations.isEmpty) {
            return const EmptyState(
              icon: Icons.soup_kitchen_outlined,
              title: 'No stations yet',
              message:
                  'Station routing sends dishes to places such as Grill, Drinks or Bakery. Add the stations in Kitchen stations first, then come back to decide which dish goes where.',
            );
          }
          final groups = groupRulesByStation(view);
          return RefreshIndicator(
            onRefresh: () => _refresh(ref),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 96),
              children: [
                ListGroup(
                  title: 'Default station',
                  children: [
                    ListRow(
                      leading: _StationTile(color: view.defaultStation?.color),
                      title: view.defaultStation?.name ?? 'No default station',
                      subtitle: defaultStationText(view),
                      showChevron: canManage,
                      onTap: canManage ? () => _pickDefault(context, ref, branch.id, view) : null,
                    ),
                  ],
                ),
                _gap,
                _PreviewCard(branchId: branch.id, view: view),
                _gap,
                for (final group in groups) ...[
                  ListGroup(
                    title: group.station.name,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (group.isDefault) ...[
                          const StatusPill('Default', tone: PillTone.info),
                          const SizedBox(width: Sp.sm),
                        ],
                        if (!group.station.isActive) ...[
                          const StatusPill('Off'),
                          const SizedBox(width: Sp.sm),
                        ],
                        Text(
                          ruleCountText(group.ruleCount),
                          style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                        ),
                      ],
                    ),
                    children: [
                      if (group.rules.isEmpty)
                        ListRow(
                          dense: true,
                          title: 'No rules for this station',
                          subtitle: group.isDefault
                              ? 'It still gets every dish that matches no rule.'
                              : 'Add a rule to send dishes here.',
                        ),
                      for (final rule in group.rules) _ruleRow(context, ref, branch.id, view, rule, canManage),
                    ],
                  ),
                  _gap,
                ],
                if (canManage) ...[
                  _ApplyCard(branchId: branch.id),
                  _gap,
                ],
                const _PrecedenceCard(),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _ruleRow(
    BuildContext context,
    WidgetRef ref,
    String branchId,
    StationRoutingView view,
    RouteRule rule,
    bool canManage,
  ) {
    final IconData icon;
    switch (rule.kind) {
      case 'dish':
      case 'dish_order_type':
        icon = Icons.restaurant_menu_outlined;
      case 'category':
      case 'category_order_type':
        icon = Icons.category_outlined;
      default:
        icon = Icons.alt_route_rounded;
    }
    Widget? trailing;
    if (rule.fromCategorySetup) {
      trailing = const StatusPill('Kitchen setup', tone: PillTone.info);
    } else if (!rule.isActive) {
      trailing = const StatusPill('Off');
    }
    final editable = rule.isEditable && canManage;
    return ListRow(
      leading: IconBadge(icon),
      title: ruleSentence(rule),
      subtitle: ruleWarning(rule) ?? ruleExplanation(rule),
      trailing: trailing,
      showChevron: editable,
      onTap: editable
          ? () => _editRule(context, ref, branchId, view, rule)
          : (rule.fromCategorySetup
              ? () => showToast(
                    context,
                    'This category is set in Kitchen stations. Change it there, or add a rule here to replace it.',
                  )
              : null),
    );
  }

  Future<void> _editRule(
    BuildContext context,
    WidgetRef ref,
    String branchId,
    StationRoutingView view,
    RouteRule? rule,
  ) async {
    final changed = await showAppSheet<bool>(
      context,
      title: rule == null ? 'Add rule' : 'Edit rule',
      builder: (_) => _RuleForm(branchId: branchId, view: view, rule: rule),
    );
    if (changed == true) {
      ref.invalidate(kitchenSetupProvider);
      await _refresh(ref);
    }
  }

  Future<void> _pickDefault(
    BuildContext context,
    WidgetRef ref,
    String branchId,
    StationRoutingView view,
  ) async {
    final pick = await showAppSheet<String>(
      context,
      title: 'Default station',
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Dishes that match no rule go to the default station.',
              style: sheetContext.textStyles.bodySmall?.copyWith(color: sheetContext.palette.muted),
            ),
            const SizedBox(height: Sp.md),
            ListGroup(
              children: [
                ListRow(
                  leading: const _StationTile(color: null),
                  title: 'No default station',
                  subtitle: 'Dishes that match no rule have no station.',
                  trailing: view.defaultStationId == null ? const Icon(Icons.check_rounded) : null,
                  onTap: () => Navigator.of(sheetContext).pop(''),
                ),
                for (final station in view.stations)
                  ListRow(
                    leading: _StationTile(color: station.color),
                    title: station.name,
                    subtitle: station.isActive ? null : 'Turned off. Turn it on to make it the default.',
                    trailing: station.id == view.defaultStationId ? const Icon(Icons.check_rounded) : null,
                    onTap: station.isActive ? () => Navigator.of(sheetContext).pop(station.id) : null,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (pick == null || !context.mounted) return;
    final next = pick.isEmpty ? null : pick;
    if (next == view.defaultStationId) return;
    final ok = await runWithToast(
      context,
      () => ref.read(routingRepositoryProvider).setDefaultStation(branchId, next),
      onError: friendlyError,
      successMessage: next == null ? 'Default station cleared.' : 'Default station updated.',
    );
    if (ok) await _refresh(ref);
  }
}

/// The coloured square of a station.
class _StationTile extends StatelessWidget {
  const _StationTile({required this.color});

  final String? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: color == null ? context.palette.line : Color(parseHexColor(color)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        Icons.soup_kitchen_outlined,
        color: color == null ? context.palette.muted : Colors.white,
        size: 20,
      ),
    );
  }
}

/// A short message in a soft box, for notices inside forms and cards.
class _Notice extends StatelessWidget {
  const _Notice(this.text, {this.warning = false});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: warning ? palette.warningSoft : palette.accentSoft,
        borderRadius: BorderRadius.circular(Rad.control),
      ),
      child: Text(text, style: context.textStyles.bodyMedium),
    );
  }
}

// ---- the preview ------------------------------------------------------------------------------

/// Opens a search sheet and returns the dish that was picked.
Future<RoutingItem?> _chooseDish(BuildContext context, StationRoutingView view) {
  return showAppSheet<RoutingItem>(
    context,
    title: 'Choose a dish',
    builder: (_) => _DishPicker(view: view),
  );
}

class _DishPicker extends StatefulWidget {
  const _DishPicker({required this.view});

  final StationRoutingView view;

  @override
  State<_DishPicker> createState() => _DishPickerState();
}

class _DishPickerState extends State<_DishPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final matches = filterRoutingItems(widget.view.items, _query, limit: 30);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: 'Search dishes',
            hint: 'Type part of a dish name',
            prefixIcon: Icons.search_rounded,
            autofocus: true,
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: Sp.md),
          if (matches.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.lg),
              child: Text(
                widget.view.items.isEmpty ? 'This branch has no dishes yet.' : 'No dish matches this search.',
                style: context.textStyles.bodyMedium?.copyWith(color: context.palette.muted),
              ),
            )
          else
            ListGroup(
              children: [
                for (final item in matches)
                  ListRow(
                    title: item.name,
                    subtitle: categoryPathLabel(item.categoryId, widget.view.categories),
                    onTap: () => Navigator.of(context).pop(item),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// "Where does this dish go?" Pick a dish and an order type and the database
/// answers with the station and the rule that decided it.
class _PreviewCard extends ConsumerStatefulWidget {
  const _PreviewCard({required this.branchId, required this.view});

  final String branchId;
  final StationRoutingView view;

  @override
  ConsumerState<_PreviewCard> createState() => _PreviewCardState();
}

class _PreviewCardState extends ConsumerState<_PreviewCard> {
  final TextEditingController _dish = TextEditingController();
  RoutingItem? _item;
  String _type = 'any';
  RoutePreview? _result;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _dish.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _PreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The rules changed: ask again so the answer on screen is not out of date.
    if (!identical(oldWidget.view, widget.view) && _item != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _run();
      });
    }
  }

  Future<void> _pick() async {
    final item = await _chooseDish(context, widget.view);
    if (item == null || !mounted) return;
    _dish.text = item.name;
    setState(() {
      _item = item;
      _result = null;
      _error = null;
    });
    await _run();
  }

  Future<void> _run() async {
    final item = _item;
    if (item == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(routingRepositoryProvider)
          .preview(widget.branchId, item.id, _type == 'any' ? null : _type);
      if (!mounted) return;
      setState(() {
        _result = result;
        _busy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _result = null;
        _busy = false;
        _error = friendlyError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final result = _result;
    return FormSection(
      title: 'Where does this dish go?',
      subtitle: 'Pick a dish to see the station it goes to and which rule decides it.',
      children: [
        AppTextField(
          label: 'Dish',
          hint: 'Choose a dish',
          controller: _dish,
          readOnly: true,
          suffix: const Icon(Icons.search_rounded),
          onTap: _pick,
        ),
        SegmentedChoice<String>(
          label: 'Order type',
          value: _type,
          options: [
            const ChoiceOption<String>(value: 'any', label: 'Any'),
            for (final type in routeOrderTypes)
              ChoiceOption<String>(value: type, label: routeOrderTypeLabel(type)),
          ],
          onChanged: (value) {
            setState(() => _type = value);
            _run();
          },
        ),
        if (_busy)
          const LinearProgressIndicator()
        else if (_error != null)
          Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger))
        else if (result != null)
          Container(
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(Rad.control),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StationTile(color: result.station?.color),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(previewHeadline(result), style: context.textStyles.titleMedium),
                      const SizedBox(height: Sp.xs),
                      Text(previewReason(result), style: context.textStyles.bodyMedium),
                      const SizedBox(height: Sp.sm),
                      StatusPill(routeKindLabel(result.kind), tone: PillTone.info),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ---- apply to open orders ---------------------------------------------------------------------

class _ApplyCard extends ConsumerStatefulWidget {
  const _ApplyCard({required this.branchId});

  final String branchId;

  @override
  ConsumerState<_ApplyCard> createState() => _ApplyCardState();
}

class _ApplyCardState extends ConsumerState<_ApplyCard> {
  bool _busy = false;

  Future<void> _apply() async {
    final go = await confirmAction(
      context,
      title: applyToOpenOrdersTitle,
      message: applyToOpenOrdersBody,
      confirmLabel: 'Apply now',
    );
    if (!go || !mounted) return;
    setState(() => _busy = true);
    RerouteResult? result;
    final ok = await runWithToast(
      context,
      () async {
        result = await ref.read(routingRepositoryProvider).reroute(widget.branchId);
      },
      onError: friendlyError,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    final done = result;
    if (ok && done != null) {
      ref.invalidate(kitchenBoardProvider);
      showToast(context, rerouteResultText(done));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormSection(
      title: applyToOpenOrdersTitle,
      subtitle: applyToOpenOrdersBody,
      children: [
        AppButton(
          label: applyToOpenOrdersTitle,
          icon: Icons.sync_alt_rounded,
          kind: AppButtonKind.tonal,
          expand: true,
          loading: _busy,
          onPressed: _apply,
        ),
      ],
    );
  }
}

// ---- how rules are checked --------------------------------------------------------------------

class _PrecedenceCard extends StatelessWidget {
  const _PrecedenceCard();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return FormSection(
      title: 'How a dish finds its station',
      subtitle: routePrecedenceIntro,
      gap: Sp.md,
      children: [
        for (final step in routePrecedence)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: palette.accentSoft, shape: BoxShape.circle),
                child: Text('${step.rank}', style: context.textStyles.labelLarge),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(step.title, style: context.textStyles.titleSmall),
                    Text(step.detail, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}

// ---- the rule form ----------------------------------------------------------------------------

class _RuleForm extends ConsumerStatefulWidget {
  const _RuleForm({required this.branchId, required this.view, required this.rule});

  final String branchId;
  final StationRoutingView view;
  final RouteRule? rule;

  @override
  ConsumerState<_RuleForm> createState() => _RuleFormState();
}

class _RuleFormState extends ConsumerState<_RuleForm> {
  late RouteDraft _draft;
  final TextEditingController _dish = TextEditingController();
  bool _saving = false;
  bool _submitted = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    if (rule != null) {
      _draft = RouteDraft.from(rule);
      _dish.text = rule.itemId == null ? '' : _dishName(rule.itemId);
    } else {
      final active = widget.view.activeStations;
      _draft = RouteDraft(stationId: active.length == 1 ? active.first.id : null);
    }
  }

  @override
  void dispose() {
    _dish.dispose();
    super.dispose();
  }

  String _dishName(String? id) {
    for (final item in widget.view.items) {
      if (item.id == id) return item.name;
    }
    return widget.rule?.itemName ?? '';
  }

  Future<void> _pickDish() async {
    final item = await _chooseDish(context, widget.view);
    if (item == null || !mounted) return;
    _dish.text = item.name;
    setState(() => _draft = _draft.copyWith(itemId: item.id));
  }

  Future<void> _save() async {
    setState(() {
      _submitted = true;
      _error = null;
    });
    if (_draft.validate(widget.view).isNotEmpty) return;
    setState(() => _saving = true);
    try {
      await ref.read(routingRepositoryProvider).saveRoute(widget.branchId, _draft);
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

  Future<void> _delete() async {
    final id = widget.rule?.id;
    if (id == null) return;
    final ok = await confirmAction(
      context,
      title: 'Delete this rule?',
      message: 'Dishes it covered follow the next rule that matches. Orders already placed are not changed.',
      confirmLabel: 'Delete rule',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(routingRepositoryProvider).deleteRoute(id);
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

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final palette = context.palette;
    final errors = _submitted ? _draft.validate(view) : const <String, String>{};
    final exists = widget.rule != null;
    final replace = _draft.replaceNotice(view);
    final setup = _draft.setupNotice(view);
    final typeOptions = <ChoiceOption<String>>[
      if (_draft.target != RouteTarget.orderType) const ChoiceOption<String>(value: 'any', label: 'Any'),
      for (final type in routeOrderTypes) ChoiceOption<String>(value: type, label: routeOrderTypeLabel(type)),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice<RouteTarget>(
            label: 'This rule is about',
            value: _draft.target,
            options: const [
              ChoiceOption<RouteTarget>(value: RouteTarget.dish, label: 'A dish'),
              ChoiceOption<RouteTarget>(value: RouteTarget.category, label: 'A category'),
              ChoiceOption<RouteTarget>(value: RouteTarget.orderType, label: 'An order type'),
            ],
            onChanged: (value) => setState(() => _draft = _draft.copyWith(target: value)),
          ),
          const SizedBox(height: Sp.lg),
          if (_draft.target == RouteTarget.dish) ...[
            AppTextField(
              label: 'Dish',
              hint: 'Choose a dish',
              controller: _dish,
              readOnly: true,
              suffix: const Icon(Icons.search_rounded),
              onTap: _pickDish,
            ),
            if (errors['item'] != null) _FieldError(errors['item']!),
            const SizedBox(height: Sp.lg),
          ],
          if (_draft.target == RouteTarget.category) ...[
            SelectField<String>(
              label: 'Category',
              hint: 'Choose a category',
              value: _draft.categoryId,
              errorText: errors['category'],
              options: [
                for (final c in view.categories)
                  SelectOption<String>(value: c.id, label: categoryPathLabel(c.id, view.categories)),
              ],
              onChanged: (value) => setState(() => _draft = _draft.copyWith(categoryId: value)),
            ),
            const SizedBox(height: Sp.lg),
          ],
          SegmentedChoice<String>(
            label: _draft.target == RouteTarget.orderType ? 'Order type' : 'Order type (optional)',
            value: _draft.orderType ?? 'any',
            options: typeOptions,
            onChanged: (value) => setState(() {
              _draft = value == 'any' ? _draft.copyWith(clearOrderType: true) : _draft.copyWith(orderType: value);
            }),
          ),
          if (errors['order_type'] != null) _FieldError(errors['order_type']!),
          const SizedBox(height: Sp.lg),
          SelectField<String>(
            label: 'Goes to station',
            hint: 'Choose a station',
            value: _draft.stationId,
            errorText: errors['station'],
            options: [
              for (final s in view.stations)
                SelectOption<String>(
                  value: s.id,
                  label: s.name,
                  subtitle: s.isActive ? null : 'Turned off',
                ),
            ],
            onChanged: (value) => setState(() => _draft = _draft.copyWith(stationId: value)),
          ),
          const SizedBox(height: Sp.lg),
          SwitchRow(
            title: 'Rule is on',
            subtitle: 'A rule that is off is skipped when a dish looks for its station.',
            value: _draft.isActive,
            onChanged: (value) => setState(() => _draft = _draft.copyWith(isActive: value)),
          ),
          const SizedBox(height: Sp.md),
          _Notice(draftSentence(_draft, view)),
          if (replace != null) ...[
            const SizedBox(height: Sp.sm),
            _Notice(replace, warning: true),
          ],
          if (setup != null) ...[
            const SizedBox(height: Sp.sm),
            _Notice(setup, warning: true),
          ],
          if (_error != null) ...[
            const SizedBox(height: Sp.md),
            Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
          ],
          const SizedBox(height: Sp.xl),
          AppButton(
            label: exists ? 'Save rule' : 'Add rule',
            expand: true,
            loading: _saving,
            onPressed: _save,
          ),
          if (exists) ...[
            const SizedBox(height: Sp.sm),
            AppButton(
              label: 'Delete rule',
              kind: AppButtonKind.text,
              expand: true,
              onPressed: _saving ? null : _delete,
            ),
          ],
        ],
      ),
    );
  }
}

class _FieldError extends StatelessWidget {
  const _FieldError(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Sp.xs),
      child: Text(text, style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger)),
    );
  }
}
