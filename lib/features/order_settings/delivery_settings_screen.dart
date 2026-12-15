import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/logic/money.dart';
import '../../core/session/models.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/controllers.dart';
import '../../core/widgets/widgets.dart';
import '../orders/order_board_controller.dart';
import 'order_settings_models.dart';
import 'order_settings_repository.dart';
import 'widgets/settings_fields.dart';

class _DeliveryData {
  const _DeliveryData({required this.rules, required this.deliveryEnabled, required this.zones});

  final DeliveryRulesInput rules;
  final bool deliveryEnabled;
  final List<DeliveryZoneRow> zones;
}

/// Delivery rules (who delivers, usual time, what happens outside every zone)
/// and the delivery zones with their charge, minimum order and time.
class DeliverySettingsScreen extends ConsumerWidget {
  const DeliverySettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const title = 'Delivery settings';
    final branch = ref.watch(selectedBranchProvider);
    if (branch == null) {
      return const AppPage(
        title: title,
        scroll: false,
        body: EmptyState(
          icon: Icons.storefront_outlined,
          title: 'No branch yet',
          message: 'Add a branch first. Delivery belongs to a branch.',
        ),
      );
    }
    final role = ref.watch(memberRoleProvider);
    if (role.isLoading) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!ref.watch(orderPermissionsProvider).canManageZones) {
      return const SettingsLocked(
        title: title,
        heading: 'Only managers and above can change delivery',
        message: 'Ask a manager, admin or the owner to change delivery zones.',
      );
    }
    return SettingsLoader<_DeliveryData>(
      title: title,
      reloadKey: branch.id,
      load: () async {
        final repo = ref.read(orderSettingsRepositoryProvider);
        final row = await repo.row(branch.id, DeliveryRulesInput.selectColumns);
        return _DeliveryData(
          rules: DeliveryRulesInput.fromRow(row),
          deliveryEnabled: row['delivery_enabled'] == true,
          zones: await repo.zones(branch.id),
        );
      },
      builder: (context, data, reload) => _DeliveryForm(
        key: ValueKey(branch.id),
        branch: branch,
        data: data,
      ),
    );
  }
}

class _DeliveryForm extends ConsumerStatefulWidget {
  const _DeliveryForm({super.key, required this.branch, required this.data});

  final Branch branch;
  final _DeliveryData data;

  @override
  ConsumerState<_DeliveryForm> createState() => _DeliveryFormState();
}

class _DeliveryFormState extends ConsumerState<_DeliveryForm> {
  final _c = ControllerBag();
  late String _provider;
  late String _outOfZone;
  late List<DeliveryZoneRow> _zones;
  FieldErrors _errors = const {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final r = widget.data.rules;
    _provider = r.provider;
    _outOfZone = r.outOfZone;
    _zones = widget.data.zones;
    _c.fill({'eta': r.etaMin, 'charge': r.defaultCharge});
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String get _currency => ref.read(currentBusinessProvider).valueOrNull?.currency ?? 'BDT';

  DeliveryRulesInput _input() => DeliveryRulesInput(
        provider: _provider,
        defaultCharge: _c['charge'].text,
        outOfZone: _outOfZone,
        etaMin: _c['eta'].text,
      );

  void _touch(String key) {
    if (_errors.containsKey(key)) setState(() => _errors = {..._errors}..remove(key));
  }

  Future<void> _saveRules() async {
    if (_saving) return;
    final input = _input();
    final errors = input.validate();
    if (errors.isNotEmpty) {
      setState(() => _errors = errors);
      showToast(context, 'Check the fields marked in red', isError: true);
      return;
    }
    setState(() {
      _errors = const {};
      _saving = true;
    });
    final ok = await runWithToast(
      context,
      () => ref.read(orderSettingsRepositoryProvider).update(widget.branch.id, input.toUpdate()),
      onError: friendlyError,
      successMessage: 'Delivery settings saved',
    );
    if (mounted) setState(() => _saving = false);
    if (ok) FocusManager.instance.primaryFocus?.unfocus();
  }

  Future<void> _reloadZones() async {
    try {
      final zones = await ref.read(orderSettingsRepositoryProvider).zones(widget.branch.id);
      if (mounted) setState(() => _zones = zones);
    } catch (e) {
      if (mounted) showToast(context, friendlyError(e), isError: true);
    }
  }

  Future<void> _editZone([DeliveryZoneRow? zone]) async {
    final changed = await showAppSheet<bool>(
      context,
      title: zone == null ? 'Add a delivery zone' : 'Edit zone',
      builder: (_) => _ZoneSheet(
        branchId: widget.branch.id,
        zone: zone,
        sortOrder: zone?.sortOrder ?? nextZoneSortOrder(_zones),
        currency: _currency,
      ),
    );
    if (changed == true) await _reloadZones();
  }

  Future<void> _toggleZone(DeliveryZoneRow zone, bool active) async {
    final before = _zones;
    setState(() {
      _zones = [
        for (final z in _zones)
          if (z.id == zone.id)
            DeliveryZoneRow(
              id: z.id,
              nameEn: z.nameEn,
              nameBn: z.nameBn,
              charge: z.charge,
              minOrder: z.minOrder,
              freeDeliveryOver: z.freeDeliveryOver,
              etaMin: z.etaMin,
              isActive: active,
              sortOrder: z.sortOrder,
            )
          else
            z,
      ];
    });
    try {
      await ref.read(orderSettingsRepositoryProvider).updateZone(zone.id, {'is_active': active});
    } catch (e) {
      if (mounted) {
        setState(() => _zones = before);
        showToast(context, friendlyError(e), isError: true);
      }
    }
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final updates = zoneOrderUpdates(_zones, oldIndex, newIndex);
    if (updates.isEmpty) return;
    final positions = {for (final u in updates) u.id: u.sortOrder};
    final before = _zones;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    final moved = List<DeliveryZoneRow>.of(_zones);
    final item = moved.removeAt(oldIndex);
    moved.insert(target.clamp(0, moved.length), item);
    setState(() {
      _zones = [
        for (final z in moved)
          DeliveryZoneRow(
            id: z.id,
            nameEn: z.nameEn,
            nameBn: z.nameBn,
            charge: z.charge,
            minOrder: z.minOrder,
            freeDeliveryOver: z.freeDeliveryOver,
            etaMin: z.etaMin,
            isActive: z.isActive,
            sortOrder: positions[z.id] ?? z.sortOrder,
          ),
      ];
    });
    try {
      await ref.read(orderSettingsRepositoryProvider).reorderZones(updates);
    } catch (e) {
      if (mounted) {
        setState(() => _zones = before);
        showToast(context, friendlyError(e), isError: true);
      }
    }
  }

  String _zoneSummary(DeliveryZoneRow z) {
    final cur = _currency;
    return [
      z.charge <= 0 ? 'Free delivery' : 'Charge ${formatMoney(z.charge, currency: cur)}',
      if (z.minOrder > 0) 'Min ${formatMoney(z.minOrder, currency: cur)}',
      if (z.freeDeliveryOver != null) 'Free over ${formatMoney(z.freeDeliveryOver!, currency: cur)}',
      if (z.etaMin != null) '${z.etaMin} min',
    ].join('  |  ');
  }

  @override
  Widget build(BuildContext context) {
    final can = ref.watch(orderPermissionsProvider);
    final editableRules = can.canManageSettings;
    final palette = context.palette;
    final input = _input();
    final warnings = deliveryWarnings(
      deliveryEnabled: widget.data.deliveryEnabled,
      rules: input,
      zones: _zones,
    );
    final cur = _currency;

    return AppPage(
      title: 'Delivery settings',
      subtitle: widget.branch.name,
      bottomBar: editableRules
          ? StickyActionBar(
              child: AppButton(
                label: 'Save delivery rules',
                expand: true,
                loading: _saving,
                onPressed: _saveRules,
              ),
            )
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.data.deliveryEnabled) ...[
            Row(
              children: [
                const Expanded(
                  child: SettingsNote(
                    'Delivery is switched off for this branch. You can prepare zones here, but '
                    'customers cannot order delivery until it is turned on in Order settings.',
                    warn: true,
                  ),
                ),
                if (editableRules) ...[
                  const SizedBox(width: Sp.sm),
                  AppButton(
                    label: 'Order settings',
                    kind: AppButtonKind.tonal,
                    onPressed: () => context.push(AppRoutes.orderSettings),
                  ),
                ],
              ],
            ),
            const SizedBox(height: Sp.xl),
          ],
          FormSection(
            title: 'Delivery rules',
            subtitle: editableRules ? null : 'Only an owner or admin can change these rules.',
            children: [
              SegmentedChoice<String>(
                label: 'Who delivers',
                options: const [
                  ChoiceOption(value: 'restaurant', label: 'Our own riders', icon: Icons.two_wheeler_rounded),
                  ChoiceOption(value: 'third_party', label: 'Delivery service', icon: Icons.local_shipping_outlined),
                ],
                value: _provider,
                onChanged: (v) {
                  if (editableRules) setState(() => _provider = v);
                },
              ),
              SettingsField.whole(
                label: 'Usual delivery time',
                controller: _c['eta'],
                suffixText: 'min',
                errorText: _errors['etaMin'],
                helper: 'Zones can set their own time.',
                enabled: editableRules,
                onChanged: () => _touch('etaMin'),
              ),
              SegmentedChoice<String>(
                label: 'Addresses outside every zone',
                options: const [
                  ChoiceOption(value: 'block', label: 'Refuse the order'),
                  ChoiceOption(value: 'default_charge', label: 'Accept with default charge'),
                ],
                value: _outOfZone,
                onChanged: (v) {
                  if (editableRules) setState(() => _outOfZone = v);
                },
              ),
              if (_outOfZone == 'default_charge')
                SettingsField(
                  label: 'Default delivery charge',
                  controller: _c['charge'],
                  prefixText: '${currencySymbol(cur)} ',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  errorText: _errors['defaultCharge'],
                  enabled: editableRules,
                  onChanged: () => _touch('defaultCharge'),
                ),
              for (final note in warnings) SettingsNote(note, warn: true),
            ],
          ),
          SectionTitle(
            'Delivery zones',
            trailing: AppButton(
              label: 'Add zone',
              icon: Icons.add_rounded,
              kind: AppButtonKind.tonal,
              onPressed: () => _editZone(),
            ),
          ),
          if (_zones.isEmpty)
            const SettingsNote(
              'No zones yet. A zone is an area you deliver to, with its own charge, minimum order and time. '
              'Customers pick their zone at checkout.',
              icon: Icons.map_outlined,
            )
          else
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: _zones.length,
              onReorder: _reorder,
              proxyDecorator: (child, index, animation) => Material(
                color: Colors.transparent,
                elevation: 4,
                borderRadius: BorderRadius.circular(Rad.panel),
                child: child,
              ),
              itemBuilder: (context, i) {
                final zone = _zones[i];
                return Padding(
                  key: ValueKey(zone.id),
                  padding: const EdgeInsets.only(bottom: Sp.sm),
                  child: Material(
                    color: context.colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Rad.panel),
                      side: BorderSide(color: palette.line),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _editZone(zone),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.md, Sp.md, Sp.md),
                        child: Row(
                          children: [
                            ReorderableDragStartListener(
                              index: i,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.sm),
                                child: Icon(Icons.drag_indicator_rounded, color: palette.muted),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    zone.displayName,
                                    style: context.textStyles.titleSmall?.copyWith(
                                      color: zone.isActive ? null : palette.muted,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _zoneSummary(zone),
                                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: zone.isActive,
                              onChanged: (v) => _toggleZone(zone, v),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          if (_zones.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Drag the handle to change the order customers see.',
                style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
              ),
            ),
        ],
      ),
    );
  }
}

// ---- add or edit a zone ---------------------------------------------------------------------------------

class _ZoneSheet extends ConsumerStatefulWidget {
  const _ZoneSheet({
    required this.branchId,
    required this.zone,
    required this.sortOrder,
    required this.currency,
  });

  final String branchId;
  final DeliveryZoneRow? zone;
  final int sortOrder;
  final String currency;

  @override
  ConsumerState<_ZoneSheet> createState() => _ZoneSheetState();
}

class _ZoneSheetState extends ConsumerState<_ZoneSheet> {
  final _c = ControllerBag();
  late bool _active;
  FieldErrors _errors = const {};
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final input = widget.zone == null ? const DeliveryZoneInput() : DeliveryZoneInput.fromRow(widget.zone!);
    _active = input.isActive;
    _c.fill({
      'nameEn': input.nameEn,
      'nameBn': input.nameBn,
      'charge': input.charge,
      'minOrder': input.minOrder,
      'freeOver': input.freeOver,
      'eta': input.eta,
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  DeliveryZoneInput _input() => DeliveryZoneInput(
        nameEn: _c['nameEn'].text,
        nameBn: _c['nameBn'].text,
        charge: _c['charge'].text,
        minOrder: _c['minOrder'].text,
        freeOver: _c['freeOver'].text,
        eta: _c['eta'].text,
        isActive: _active,
      );

  void _touch(String key) {
    if (_errors.containsKey(key)) setState(() => _errors = {..._errors}..remove(key));
  }

  Future<void> _save() async {
    final input = _input();
    final errors = input.validate();
    if (errors.isNotEmpty) {
      setState(() => _errors = errors);
      return;
    }
    setState(() {
      _errors = const {};
      _busy = true;
      _error = null;
    });
    try {
      final repo = ref.read(orderSettingsRepositoryProvider);
      final row = input.toRow(branchId: widget.branchId, sortOrder: widget.sortOrder);
      if (widget.zone == null) {
        await repo.insertZone(row);
      } else {
        row.remove('branch_id');
        await repo.updateZone(widget.zone!.id, row);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  Future<void> _delete() async {
    final ok = await confirmAction(
      context,
      title: 'Delete this zone?',
      message: 'Orders already placed keep their delivery details. Customers can no longer pick this zone.',
      confirmLabel: 'Delete zone',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(orderSettingsRepositoryProvider).deleteZone(widget.zone!.id);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final symbol = '${currencySymbol(widget.currency)} ';
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsField(
            label: 'Zone name (English)',
            controller: _c['nameEn'],
            errorText: _errors['name'] ?? _errors['nameEn'],
            optional: true,
            maxLength: 120,
            textCapitalization: TextCapitalization.words,
            onChanged: () {
              _touch('name');
              _touch('nameEn');
            },
          ),
          const SizedBox(height: Sp.lg),
          SettingsField(
            label: 'Zone name (Bangla)',
            controller: _c['nameBn'],
            errorText: _errors['nameBn'],
            optional: true,
            maxLength: 120,
            onChanged: () {
              _touch('name');
              _touch('nameBn');
            },
          ),
          const SizedBox(height: Sp.lg),
          SettingsField(
            label: 'Delivery charge',
            controller: _c['charge'],
            prefixText: symbol,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            errorText: _errors['charge'],
            helper: 'Use 0 for free delivery in this zone.',
            onChanged: () => _touch('charge'),
          ),
          const SizedBox(height: Sp.lg),
          SettingsField(
            label: 'Minimum order',
            controller: _c['minOrder'],
            prefixText: symbol,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            errorText: _errors['minOrder'],
            onChanged: () => _touch('minOrder'),
          ),
          const SizedBox(height: Sp.lg),
          SettingsField(
            label: 'Free delivery over',
            controller: _c['freeOver'],
            prefixText: symbol,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            errorText: _errors['freeOver'],
            optional: true,
            helper: 'Orders above this amount get free delivery. Leave empty for never.',
            onChanged: () => _touch('freeOver'),
          ),
          const SizedBox(height: Sp.lg),
          SettingsField.whole(
            label: 'Delivery time',
            controller: _c['eta'],
            suffixText: 'min',
            errorText: _errors['eta'],
            optional: true,
            helper: 'Leave empty to use the branch\'s usual time.',
            onChanged: () => _touch('eta'),
          ),
          const SizedBox(height: Sp.md),
          SwitchRow(
            title: 'Active',
            subtitle: 'Customers can pick this zone at checkout.',
            value: _active,
            onChanged: (v) => setState(() => _active = v),
          ),
          if (_error != null) ...[
            const SizedBox(height: Sp.md),
            SettingsNote(_error!, danger: true),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(
            label: widget.zone == null ? 'Add zone' : 'Save zone',
            expand: true,
            loading: _busy,
            onPressed: _save,
          ),
          if (widget.zone != null) ...[
            const SizedBox(height: Sp.sm),
            AppButton(
              label: 'Delete zone',
              kind: AppButtonKind.text,
              expand: true,
              onPressed: _busy ? null : _delete,
            ),
          ],
        ],
      ),
    );
  }
}
