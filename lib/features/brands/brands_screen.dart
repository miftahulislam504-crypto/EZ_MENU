import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/money.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_format.dart';
import '../segments/segment_widgets.dart' show SegmentNote;
import 'add_brand_sheet.dart';
import 'brand_actions.dart';
import 'brand_logic.dart';
import 'brand_models.dart';
import 'brand_overview_screen.dart';
import 'brand_providers.dart';
import 'brand_repository.dart';
import 'brand_widgets.dart';

/// Every business of the person, and the groups they manage together. A group only gives a combined
/// view of the numbers. Menus, orders, staff and settings always stay inside each brand.
class BrandsScreen extends ConsumerStatefulWidget {
  const BrandsScreen({super.key});

  @override
  ConsumerState<BrandsScreen> createState() => _BrandsScreenState();
}

class _BrandsScreenState extends ConsumerState<BrandsScreen> {
  Future<void> _reload() async {
    ref.invalidate(myBusinessesProvider);
    try {
      await ref.read(myBusinessesProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  BrandRepository get _repository => ref.read(brandRepositoryProvider);

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    final ok = await runWithToast(context, action, onError: friendlyError, successMessage: success);
    if (ok && mounted) await _reload();
  }

  Future<void> _openBrand(String businessId) => switchToBrand(context, businessId);

  Future<void> _createGroup(MyBusinesses data, {String? preselect}) async {
    if (!canCreateGroup(data)) {
      showToast(context, 'You can have up to $maxGroupsPerOwner groups.', isError: true);
      return;
    }
    final result = await showAppSheet<({String name, List<String> ids})>(
      context,
      title: 'New group',
      builder: (sheetContext) => _GroupForm(
        brands: ungroupedOwnedBrands(data),
        others: data.groups,
        preselected: preselect,
      ),
    );
    if (result == null || !mounted) return;
    await _run(() => _repository.createGroup(result.name, result.ids), success: 'Group created.');
  }

  Future<void> _renameGroup(MyBusinesses data, BrandGroup group) async {
    final name = await showTextPrompt(
      context,
      title: 'Rename group',
      label: 'Group name',
      initial: group.name,
      maxLength: groupNameMax,
      maxLines: 1,
    );
    if (name == null || !mounted) return;
    final problem = groupNameError(name, data.groups, exceptId: group.id);
    if (problem != null) {
      showToast(context, problem, isError: true);
      return;
    }
    await _run(() => _repository.renameGroup(group.id, name), success: 'Group renamed.');
  }

  Future<void> _deleteGroup(BrandGroup group) async {
    final yes = await confirmAction(
      context,
      title: 'Delete this group',
      message: 'Only the group is removed. Your brands, their menus, orders and staff are not touched.',
      confirmLabel: 'Delete group',
      destructive: true,
    );
    if (!yes || !mounted) return;
    await _run(() => _repository.deleteGroup(group.id), success: 'Group deleted.');
  }

  Future<void> _addToGroup(BrandGroup group, MyBusiness brand) =>
      _run(() => _repository.addToGroup(group.id, brand.id), success: '${brand.name} added to ${group.name}.');

  Future<void> _removeFromGroup(MyBusiness brand) =>
      _run(() => _repository.removeFromGroup(brand.id), success: '${brand.name} removed from its group.');

  Future<void> _pickBrandForGroup(MyBusinesses data, BrandGroup group) async {
    final candidates = ungroupedOwnedBrands(data);
    if (candidates.isEmpty) {
      showToast(context, 'Every brand you own is already in a group.');
      return;
    }
    final picked = await showAppSheet<MyBusiness>(
      context,
      title: 'Add a brand to ${group.name}',
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
        child: ListGroup(
          children: [
            for (final b in candidates)
              ListRow(
                title: b.name,
                subtitle: brandSubtitle(b),
                leading: BrandAvatar(name: b.name, logoUrl: b.logoUrl, colorHex: b.brandColor),
                onTap: () => Navigator.of(sheetContext).pop(b),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await _addToGroup(group, picked);
  }

  Future<void> _brandActions(MyBusinesses data, MyBusiness brand, String? currentId) async {
    final isCurrent = brand.id == currentId;
    if (!brand.isOwner) {
      if (!isCurrent) await _openBrand(brand.id);
      return;
    }
    final groups = [for (final g in data.groups) if (groupHasRoom(g)) g];
    await showAppSheet<void>(
      context,
      title: brand.name,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
        child: ListGroup(
          children: [
            if (!isCurrent)
              ListRow(
                title: 'Open this brand',
                subtitle: 'Work on its menu, orders and settings',
                leading: const IconBadge(Icons.open_in_new_rounded),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _openBrand(brand.id);
                },
              ),
            if (brand.groupId == null) ...[
              for (final g in groups)
                ListRow(
                  title: 'Add to ${g.name}',
                  leading: const IconBadge(Icons.folder_open_outlined),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _addToGroup(g, brand);
                  },
                ),
              ListRow(
                title: 'Add to a new group',
                leading: const IconBadge(Icons.create_new_folder_outlined),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _createGroup(data, preselect: brand.id);
                },
              ),
            ] else
              ListRow(
                title: 'Remove from ${brand.groupName ?? 'its group'}',
                subtitle: 'The brand and everything in it stay as they are',
                leading: const IconBadge(Icons.folder_off_outlined),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _removeFromGroup(brand);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _openOverview(BrandGroup group) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => BrandOverviewScreen(groupId: group.id, groupName: group.name)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(myBusinessesProvider);
    final currentId = ref.watch(currentBusinessIdProvider);
    final canAdd = (async.valueOrNull == null ? false : ownedBrands(async.valueOrNull!).isNotEmpty);
    return AppPage(
      title: 'Brands',
      subtitle: 'Every business you run, and the groups you manage together',
      onRefresh: _reload,
      actions: [
        if (canAdd)
          IconButton(
            tooltip: 'Add a brand',
            icon: const Icon(Icons.add_business_outlined),
            onPressed: () => addBrand(context),
          ),
      ],
      body: AsyncValueView<MyBusinesses>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonBox(height: 220, radius: 16),
        data: (data) => _content(data, currentId),
      ),
    );
  }

  Widget _content(MyBusinesses data, String? currentId) {
    if (data.businesses.isEmpty) {
      return const EmptyState(
        icon: Icons.storefront_outlined,
        title: 'No business yet',
        message: 'Create your first restaurant from the setup screen. Brands appear here once you have one.',
      );
    }
    final owned = ownedBrands(data);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SummaryPanel(data: data),
        const SizedBox(height: Sp.lg),
        if (owned.isNotEmpty && !hasMultipleBrands(data)) ...[
          _AddBrandCard(onAdd: () => addBrand(context)),
          const SizedBox(height: Sp.lg),
        ],
        ListGroup(
          title: 'Your brands',
          children: [
            for (final b in data.businesses)
              ListRow(
                title: b.name,
                subtitle: _brandLine(b),
                leading: BrandAvatar(name: b.name, logoUrl: b.logoUrl, colorHex: b.brandColor),
                trailing: b.id == currentId
                    ? const StatusPill('Current', tone: PillTone.success)
                    : (b.groupName == null ? null : StatusPill(b.groupName!)),
                showChevron: b.id != currentId && b.groupName == null,
                onTap: () => _brandActions(data, b, currentId),
              ),
          ],
        ),
        if (hasMultipleBrands(data)) ...[
          const SizedBox(height: Sp.xl),
          Row(
            children: [
              Expanded(child: Text('Groups', style: context.textStyles.titleMedium)),
              AppButton(
                label: 'New group',
                kind: AppButtonKind.tonal,
                icon: Icons.create_new_folder_outlined,
                onPressed: () => _createGroup(data),
              ),
            ],
          ),
          const SizedBox(height: Sp.sm),
          const SegmentNote(
            'A group shows the sales of its brands side by side. It does not share menus, staff or settings, '
            'and the people who work in a brand never see that the group exists.',
            icon: Icons.shield_outlined,
          ),
          const SizedBox(height: Sp.md),
          if (data.groups.isEmpty)
            const EmptyState(
              icon: Icons.folder_open_outlined,
              title: 'No groups yet',
              message: 'Create a group to compare the sales of your brands in one place.',
            )
          else
            for (final g in data.groups) ...[
              _GroupCard(
                group: g,
                brands: brandsOfGroup(data, g),
                canAddMore: ungroupedOwnedBrands(data).isNotEmpty && groupHasRoom(g),
                onOverview: () => _openOverview(g),
                onRename: () => _renameGroup(data, g),
                onDelete: () => _deleteGroup(g),
                onAddBrand: () => _pickBrandForGroup(data, g),
                onRemove: _removeFromGroup,
              ),
              const SizedBox(height: Sp.md),
            ],
        ],
      ],
    );
  }

  String _brandLine(MyBusiness b) {
    final today = todayLine(b);
    final base = brandSubtitle(b);
    return today.isEmpty ? base : '$base\n$today';
  }
}

/// The panel at the top: how many brands and what they sold today.
class _SummaryPanel extends StatelessWidget {
  const _SummaryPanel({required this.data});

  final MyBusinesses data;

  @override
  Widget build(BuildContext context) {
    final text = context.textStyles;
    final palette = context.palette;
    final today = todaySummary(data);
    final String line;
    if (!today.known) {
      line = 'Today\'s sales are shown to people who can see reports.';
    } else if (today.mixedCurrency) {
      line = '${plural(today.orders, 'order')} today. Your brands use different currencies, so sales are not added up.';
    } else if (today.orders == 0) {
      line = 'No orders yet today.';
    } else {
      line = '${plural(today.orders, 'order')} and ${formatMoney(today.sales, currency: today.currency)} today across your brands.';
    }
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('You run', style: text.bodySmall?.copyWith(color: palette.muted)),
          const SizedBox(height: 2),
          Text(brandsHeadline(data), style: text.headlineSmall),
          const SizedBox(height: Sp.sm),
          Text(line, style: text.bodyMedium),
        ],
      ),
    );
  }
}

class _AddBrandCard extends StatelessWidget {
  const _AddBrandCard({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Running more than one brand', style: context.textStyles.titleMedium),
          const SizedBox(height: Sp.xs),
          Text(
            'Add another business and switch between them from the top of the dashboard. Each brand keeps its own menu, '
            'branches, staff and settings. Once you have two, you can group them and compare their sales.',
            style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
          ),
          const SizedBox(height: Sp.md),
          AppButton(label: 'Add a brand', icon: Icons.add_business_outlined, onPressed: onAdd),
        ],
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.brands,
    required this.canAddMore,
    required this.onOverview,
    required this.onRename,
    required this.onDelete,
    required this.onAddBrand,
    required this.onRemove,
  });

  final BrandGroup group;
  final List<MyBusiness> brands;
  final bool canAddMore;
  final VoidCallback onOverview;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onAddBrand;
  final void Function(MyBusiness brand) onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconBadge(Icons.folder_outlined),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(group.name, style: text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(plural(brands.length, 'brand'), style: text.bodySmall?.copyWith(color: palette.muted)),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Group options',
                onSelected: (value) {
                  if (value == 'rename') onRename();
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename group')),
                  PopupMenuItem(value: 'delete', child: Text('Delete group')),
                ],
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          if (brands.isEmpty)
            Text(
              'No brands in this group yet. Add the brands you want to compare.',
              style: text.bodyMedium?.copyWith(color: palette.muted),
            )
          else
            for (final b in brands)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    BrandAvatar(name: b.name, logoUrl: b.logoUrl, colorHex: b.brandColor, size: 32),
                    const SizedBox(width: Sp.md),
                    Expanded(child: Text(b.name, style: text.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    IconButton(
                      tooltip: 'Remove ${b.name} from this group',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => onRemove(b),
                    ),
                  ],
                ),
              ),
          const SizedBox(height: Sp.md),
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              AppButton(
                label: 'Open overview',
                kind: AppButtonKind.tonal,
                icon: Icons.insights_outlined,
                onPressed: brands.isEmpty ? null : onOverview,
              ),
              if (canAddMore)
                AppButton(label: 'Add a brand', kind: AppButtonKind.text, icon: Icons.add_rounded, onPressed: onAddBrand),
            ],
          ),
        ],
      ),
    );
  }
}

/// The sheet that asks for a group name and which brands to put in it.
class _GroupForm extends StatefulWidget {
  const _GroupForm({required this.brands, required this.others, required this.preselected});

  final List<MyBusiness> brands;
  final List<BrandGroup> others;
  final String? preselected;

  @override
  State<_GroupForm> createState() => _GroupFormState();
}

class _GroupFormState extends State<_GroupForm> {
  final _name = TextEditingController();
  late final Set<String> _selected = {if (widget.preselected != null) widget.preselected!};
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final problem = groupNameError(_name.text, widget.others);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (_selected.length > maxBrandsPerGroup) {
      setState(() => _error = 'A group can hold up to $maxBrandsPerGroup brands.');
      return;
    }
    Navigator.of(context).pop((name: _name.text.trim(), ids: _selected.toList()));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            children: [
              AppTextField(
                label: 'Group name',
                controller: _name,
                hint: 'For example Downtown family',
                textCapitalization: TextCapitalization.words,
                maxLength: groupNameMax,
                autofocus: true,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              if (widget.brands.isEmpty)
                Text(
                  'Every brand you own is already in a group. You can still create an empty group and add brands later.',
                  style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const FieldLabel('Brands in this group'),
                    const SizedBox(height: 6),
                    for (final b in widget.brands)
                      SwitchRow(
                        title: b.name,
                        subtitle: brandSubtitle(b),
                        value: _selected.contains(b.id),
                        onChanged: (on) => setState(() {
                          if (on) {
                            _selected.add(b.id);
                          } else {
                            _selected.remove(b.id);
                          }
                        }),
                      ),
                  ],
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: Sp.sm),
            Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: context.palette.danger)),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(label: 'Create group', icon: Icons.create_new_folder_outlined, expand: true, onPressed: _submit),
        ],
      ),
    );
  }
}
