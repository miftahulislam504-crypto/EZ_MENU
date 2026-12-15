import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/widgets.dart';
import '../../ordering/order_labels.dart';
import '../../ordering/order_models.dart';
import '../../scheduled/widgets/when_picker.dart';
import '../../staff/assign_sheet.dart';
import '../../staff/team.dart';
import '../../tables/table_logic.dart';
import '../../tables/table_models.dart';
import '../../tables/tables_providers.dart';
import '../../tables/widgets/count_stepper.dart';
import '../../tables/widgets/session_sheets.dart';
import '../staff_order_flow.dart';
import '../staff_order_logic.dart';

/// Where the order goes and who it is for: type, table, customer, delivery
/// address, time, who looks after it.
class StaffOrderDetails extends ConsumerStatefulWidget {
  const StaffOrderDetails({
    super.key,
    required this.branchId,
    required this.draft,
    required this.options,
    required this.onChange,
  });

  final String branchId;
  final StaffOrderDraft draft;
  final OrderOptions? options;
  final void Function(StaffOrderDraft Function(StaffOrderDraft draft) change) onChange;

  @override
  ConsumerState<StaffOrderDetails> createState() => _StaffOrderDetailsState();
}

class _StaffOrderDetailsState extends ConsumerState<StaffOrderDetails> {
  late final TextEditingController _name = TextEditingController(text: widget.draft.name);
  late final TextEditingController _phone = TextEditingController(text: widget.draft.phone);
  late final TextEditingController _note = TextEditingController(text: widget.draft.note);
  late final TextEditingController _district = TextEditingController(text: widget.draft.district);
  late final TextEditingController _thana = TextEditingController(text: widget.draft.thana);
  late final TextEditingController _area = TextEditingController(text: widget.draft.area);
  late final TextEditingController _address = TextEditingController(text: widget.draft.address);
  late final TextEditingController _instructions = TextEditingController(text: widget.draft.instructions);

  @override
  void dispose() {
    for (final c in [_name, _phone, _note, _district, _thana, _area, _address, _instructions]) {
      c.dispose();
    }
    super.dispose();
  }

  void _change(StaffOrderDraft Function(StaffOrderDraft draft) change) => widget.onChange(change);

  Future<void> _pickTable() async {
    final board = ref.read(tableBoardProvider).valueOrNull;
    final tables = [...?board?.tables]..sort((a, b) => naturalCompare(a.name, b.name));
    final picked = await showPickTableSheet(
      context,
      title: 'Choose a table',
      tables: tables,
      emptyMessage: 'This branch has no tables yet. Add tables in the Tables tab.',
      hint: 'A table that is already seated gets the new dishes on its bill.',
    );
    if (picked != null) _change((d) => d.copyWith(tableId: picked.id));
  }

  Future<void> _pickTime() async {
    final picked = await pickWhen(context, initial: widget.draft.scheduledFor, helpText: 'Order for which day');
    if (picked != null) _change((d) => d.copyWith(scheduledFor: picked));
  }

  Future<void> _pickStaff() async {
    final choice = await showAssignStaffSheet(
      context,
      branchId: widget.branchId,
      title: 'Put someone in charge',
      currentUserId: widget.draft.assignedTo,
    );
    if (choice != null) _change((d) => d.copyWith(assignedTo: choice.userId));
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final options = widget.options;
    final palette = context.palette;
    final board = ref.watch(tableBoardProvider).valueOrNull;
    final team = ref.watch(teamProvider).valueOrNull ?? const <TeamMember>[];
    final tableName = _tableName(board, draft.tableId);
    final zones = options?.zones ?? const <DeliveryZone>[];
    final choices = staffTypeChoices(options);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FormSection(
          title: 'Order details',
          children: [
            if (choices.length > 1)
              SegmentedChoice<OrderType>(
                label: 'Order type',
                value: draft.type,
                options: [
                  for (final type in choices)
                    ChoiceOption<OrderType>(
                      value: type,
                      label: orderTypeLabel(type.wire, bangla: false),
                      icon: _typeIcon(type),
                    ),
                ],
                onChanged: (type) => _change((d) => d.copyWith(type: type)),
              ),
            if (draft.isDineIn) ...[
              _PickRow(
                icon: Icons.table_restaurant_outlined,
                label: 'Table',
                value: tableName ?? 'Choose a table',
                placeholder: tableName == null,
                onTap: _pickTable,
              ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Guests', style: context.textStyles.titleSmall),
                        Text(
                          'Optional. Leave at 0 if you do not know.',
                          style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                  CountStepper(
                    value: draft.guests ?? 0,
                    min: 0,
                    max: 200,
                    label: 'Guests',
                    onChanged: (value) => _change((d) => d.copyWith(guests: value == 0 ? null : value)),
                  ),
                ],
              ),
            ] else ...[
              AppTextField(
                label: 'Customer name',
                optional: !draft.isDelivery,
                controller: _name,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                prefixIcon: Icons.person_outline_rounded,
                onChanged: (value) => _change((d) => d.copyWith(name: value)),
              ),
              AppTextField(
                label: 'Mobile number',
                optional: !draft.isDelivery,
                controller: _phone,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                prefixIcon: Icons.phone_outlined,
                hint: '01XXXXXXXXX',
                onChanged: (value) => _change((d) => d.copyWith(phone: value)),
              ),
            ],
          ],
        ),
        if (draft.isDelivery) ...[
          const SizedBox(height: Sp.lg),
          FormSection(
            title: 'Delivery address',
            children: [
              if (zones.isNotEmpty)
                SelectField<String>(
                  label: 'Delivery area',
                  value: draft.zoneId,
                  options: [
                    for (final zone in zones)
                      SelectOption<String>(
                        value: zone.id,
                        label: zone.nameEn ?? zone.nameBn ?? 'Area',
                        subtitle: zone.charge > 0 ? 'Charge ${zone.charge.toStringAsFixed(0)}' : 'Free delivery',
                      ),
                  ],
                  onChanged: (value) => _change((d) => d.copyWith(zoneId: value)),
                ),
              AppTextField(
                label: 'Address',
                controller: _address,
                minLines: 2,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                prefixIcon: Icons.place_outlined,
                onChanged: (value) => _change((d) => d.copyWith(address: value)),
              ),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Area',
                      optional: true,
                      controller: _area,
                      textCapitalization: TextCapitalization.words,
                      onChanged: (value) => _change((d) => d.copyWith(area: value)),
                    ),
                  ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: AppTextField(
                      label: 'Thana',
                      optional: true,
                      controller: _thana,
                      textCapitalization: TextCapitalization.words,
                      onChanged: (value) => _change((d) => d.copyWith(thana: value)),
                    ),
                  ),
                ],
              ),
              AppTextField(
                label: 'District',
                optional: true,
                controller: _district,
                textCapitalization: TextCapitalization.words,
                onChanged: (value) => _change((d) => d.copyWith(district: value)),
              ),
              AppTextField(
                label: 'Instructions for the rider',
                optional: true,
                controller: _instructions,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (value) => _change((d) => d.copyWith(instructions: value)),
              ),
            ],
          ),
        ],
        const SizedBox(height: Sp.lg),
        FormSection(
          title: 'Handling',
          children: [
            if (!draft.isDineIn)
              _PickRow(
                icon: Icons.schedule_rounded,
                label: 'When',
                value: draft.scheduledFor == null
                    ? 'As soon as possible'
                    : formatWhen(draft.scheduledFor!, bangla: false),
                placeholder: draft.scheduledFor == null,
                onTap: _pickTime,
                trailing: draft.scheduledFor == null
                    ? null
                    : IconButton(
                        tooltip: 'Clear the time',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => _change((d) => d.copyWith(scheduledFor: null)),
                      ),
              ),
            AppTextField(
              label: 'Note for the order',
              optional: true,
              controller: _note,
              maxLength: 500,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (value) => _change((d) => d.copyWith(note: value)),
            ),
            SwitchRow(
              title: 'Cook this first',
              subtitle: 'Shown at the top of the kitchen screen.',
              value: draft.priority,
              onChanged: (value) => _change((d) => d.copyWith(priority: value)),
            ),
            _PickRow(
              icon: Icons.badge_outlined,
              label: 'In charge',
              value: teamName(team, draft.assignedTo) ?? 'Nobody yet',
              placeholder: draft.assignedTo == null,
              onTap: _pickStaff,
              trailing: draft.assignedTo == null
                  ? null
                  : IconButton(
                      tooltip: 'Take them off',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => _change((d) => d.copyWith(assignedTo: null)),
                    ),
            ),
          ],
        ),
      ],
    );
  }

  static String? _tableName(TableBoard? board, String? id) {
    if (board == null || id == null) return null;
    for (final t in board.tables) {
      if (t.id == id) return t.name;
    }
    return null;
  }

  static IconData _typeIcon(OrderType type) {
    switch (type) {
      case OrderType.dineIn:
        return Icons.restaurant_rounded;
      case OrderType.takeaway:
        return Icons.shopping_bag_outlined;
      case OrderType.delivery:
        return Icons.delivery_dining_rounded;
    }
  }
}

/// A tappable row that shows a chosen value and opens a picker.
class _PickRow extends StatelessWidget {
  const _PickRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
    this.placeholder = false,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool placeholder;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(Rad.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(Rad.control),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Rad.control),
            border: Border.all(color: palette.line),
          ),
          child: Row(
            children: [
              Icon(icon, color: palette.muted),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: context.textStyles.bodySmall?.copyWith(color: palette.muted)),
                    Text(
                      value,
                      style: context.textStyles.bodyLarge?.copyWith(color: placeholder ? palette.muted : null),
                    ),
                  ],
                ),
              ),
              ?trailing,
              if (trailing == null) Icon(Icons.chevron_right_rounded, color: palette.muted),
            ],
          ),
        ),
      ),
    );
  }
}
