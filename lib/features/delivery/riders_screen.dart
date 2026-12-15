import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/models.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../orders/order_board_controller.dart';
import 'delivery_logic.dart';
import 'delivery_models.dart';
import 'delivery_providers.dart';
import 'delivery_repository.dart';

/// The people and courier services that carry delivery orders.
class RidersScreen extends ConsumerWidget {
  const RidersScreen({super.key});

  Future<void> _reload(WidgetRef ref) async {
    ref.invalidate(ridersListProvider);
    ref.invalidate(deliveryBoardProvider);
    try {
      await ref.read(ridersListProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, Rider? rider) async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final branches = ref.read(accessibleBranchesProvider).valueOrNull ?? const <Branch>[];
    final saved = await showAppSheet<bool>(
      context,
      title: rider == null ? 'Add a rider' : 'Edit rider',
      builder: (sheetContext) => _RiderForm(rider: rider, businessId: businessId, branches: branches),
    );
    if (saved == true) {
      await _reload(ref);
      if (context.mounted) showToast(context, rider == null ? 'Rider added.' : 'Rider saved.');
    }
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, Rider rider) async {
    if (rider.isActive) {
      final ok = await confirmAction(
        context,
        title: 'Switch off ${rider.name}?',
        message: 'They will no longer show when you choose a rider. Past deliveries keep their name.',
        confirmLabel: 'Switch off',
      );
      if (!ok) return;
    }
    try {
      await ref.read(deliveryRepositoryProvider).setRiderActive(rider.id, !rider.isActive);
      await _reload(ref);
    } catch (error) {
      if (context.mounted) showToast(context, friendlyError(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(ridersListProvider);
    final permissions = ref.watch(orderPermissionsProvider);
    final canManage = permissions.canManageDelivery;
    final load = {
      for (final r in ref.watch(deliveryBoardProvider).valueOrNull?.riders ?? const <Rider>[]) r.id: r,
    };
    final branches = ref.watch(accessibleBranchesProvider).valueOrNull ?? const <Branch>[];

    return AppPage(
      title: 'Riders',
      subtitle: 'Own riders and courier services',
      onRefresh: () => _reload(ref),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              onPressed: () => _edit(context, ref, null),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add rider'),
            )
          : null,
      body: AsyncValueView<List<Rider>>(
        value: async,
        onRetry: () => ref.invalidate(ridersListProvider),
        data: (riders) {
          if (riders.isEmpty) {
            return SizedBox(
              height: 420,
              child: EmptyState(
                icon: Icons.two_wheeler_rounded,
                title: 'No riders yet',
                message: 'Add your own riders or a courier service, then choose them on each delivery order.',
                actionLabel: canManage ? 'Add a rider' : null,
                onAction: canManage ? () => _edit(context, ref, null) : null,
              ),
            );
          }
          final active = [for (final r in riders) if (r.isActive) r];
          final off = [for (final r in riders) if (!r.isActive) r];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (active.isNotEmpty) ...[
                const SectionTitle('Working'),
                _RiderGroup(
                  riders: active,
                  load: load,
                  branches: branches,
                  canManage: canManage,
                  onEdit: (r) => _edit(context, ref, r),
                  onToggle: (r) => _toggle(context, ref, r),
                ),
              ],
              if (off.isNotEmpty) ...[
                const SizedBox(height: Sp.xl),
                const SectionTitle('Switched off'),
                _RiderGroup(
                  riders: off,
                  load: load,
                  branches: branches,
                  canManage: canManage,
                  onEdit: (r) => _edit(context, ref, r),
                  onToggle: (r) => _toggle(context, ref, r),
                ),
              ],
              const SizedBox(height: 96),
            ],
          );
        },
      ),
    );
  }
}

class _RiderGroup extends StatelessWidget {
  const _RiderGroup({
    required this.riders,
    required this.load,
    required this.branches,
    required this.canManage,
    required this.onEdit,
    required this.onToggle,
  });

  final List<Rider> riders;
  final Map<String, Rider> load;
  final List<Branch> branches;
  final bool canManage;
  final ValueChanged<Rider> onEdit;
  final ValueChanged<Rider> onToggle;

  String _where(Rider rider) {
    final id = rider.branchId;
    if (id == null) return 'All branches';
    for (final b in branches) {
      if (b.id == id) return b.name;
    }
    return 'One branch';
  }

  @override
  Widget build(BuildContext context) {
    return ListGroup(
      children: [
        for (final rider in riders)
          ListRow(
            leading: IconBadge(rider.isThirdParty ? Icons.local_shipping_outlined : Icons.two_wheeler_rounded),
            title: rider.name,
            subtitle: [
              if (rider.isThirdParty && (rider.providerName ?? '').isNotEmpty)
                rider.providerName!
              else
                RiderKind.label(rider.kind),
              if ((rider.phone ?? '').isNotEmpty) rider.phone!,
              _where(rider),
              if (rider.isActive && load[rider.id] != null) riderLoadText(load[rider.id]!),
            ].join(', '),
            trailing: canManage
                ? PopupMenuButton<String>(
                    tooltip: 'More',
                    onSelected: (value) => value == 'edit' ? onEdit(rider) : onToggle(rider),
                    itemBuilder: (context) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'toggle', child: Text(rider.isActive ? 'Switch off' : 'Switch on')),
                    ],
                  )
                : null,
            showChevron: false,
            onTap: canManage ? () => onEdit(rider) : null,
          ),
      ],
    );
  }
}

/// Add or edit one rider.
class _RiderForm extends ConsumerStatefulWidget {
  const _RiderForm({required this.rider, required this.businessId, required this.branches});

  final Rider? rider;
  final String businessId;
  final List<Branch> branches;

  @override
  ConsumerState<_RiderForm> createState() => _RiderFormState();
}

class _RiderFormState extends ConsumerState<_RiderForm> {
  late final TextEditingController _name = TextEditingController(text: widget.rider?.name ?? '');
  late final TextEditingController _phone = TextEditingController(text: widget.rider?.phone ?? '');
  late final TextEditingController _provider = TextEditingController(text: widget.rider?.providerName ?? '');
  late final TextEditingController _note = TextEditingController(text: widget.rider?.note ?? '');
  late String _kind = widget.rider?.kind ?? RiderKind.own;
  late String? _branchId = widget.rider?.branchId;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _provider, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final problem = riderProblem(
      name: _name.text,
      phone: _phone.text,
      kind: _kind,
      provider: _provider.text,
    );
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await ref.read(deliveryRepositoryProvider).saveRider(
            id: widget.rider?.id,
            businessId: widget.businessId,
            branchId: _branchId,
            name: _name.text,
            phone: _phone.text,
            kind: _kind,
            providerName: _provider.text,
            note: _note.text,
          );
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
    final palette = context.palette;
    return Padding(
      padding: EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.xl + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice<String>(
            label: 'Kind',
            value: _kind,
            options: const [
              ChoiceOption(value: RiderKind.own, label: 'Own rider', icon: Icons.two_wheeler_rounded),
              ChoiceOption(value: RiderKind.thirdParty, label: 'Courier service', icon: Icons.local_shipping_outlined),
            ],
            onChanged: (value) => setState(() => _kind = value),
          ),
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: _kind == RiderKind.own ? 'Name' : 'Courier or rider name',
            controller: _name,
            textCapitalization: TextCapitalization.words,
            prefixIcon: Icons.person_outline_rounded,
          ),
          const SizedBox(height: Sp.md),
          AppTextField(
            label: 'Mobile number',
            optional: true,
            controller: _phone,
            keyboardType: TextInputType.phone,
            prefixIcon: Icons.phone_outlined,
            hint: '01XXXXXXXXX',
          ),
          if (_kind == RiderKind.thirdParty) ...[
            const SizedBox(height: Sp.md),
            AppTextField(
              label: 'Courier service',
              controller: _provider,
              textCapitalization: TextCapitalization.words,
              prefixIcon: Icons.local_shipping_outlined,
              hint: 'For example Pathao or RedX',
            ),
          ],
          if (widget.branches.length > 1) ...[
            const SizedBox(height: Sp.md),
            SelectField<String?>(
              label: 'Works for',
              value: _branchId,
              options: [
                const SelectOption<String?>(value: null, label: 'All branches'),
                for (final b in widget.branches) SelectOption<String?>(value: b.id, label: b.name),
              ],
              onChanged: (value) => setState(() => _branchId = value),
            ),
          ],
          const SizedBox(height: Sp.md),
          AppTextField(
            label: 'Note',
            optional: true,
            controller: _note,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
          ),
          if (_error != null) ...[
            const SizedBox(height: Sp.sm),
            Text(_error!, style: context.textStyles.bodySmall?.copyWith(color: palette.danger)),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(
            label: widget.rider == null ? 'Add rider' : 'Save',
            expand: true,
            loading: _saving,
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}
