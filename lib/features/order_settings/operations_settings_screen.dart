import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/session/models.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/controllers.dart';
import '../../core/widgets/widgets.dart';
import '../orders/order_board_controller.dart';
import 'operations_models.dart';
import 'order_settings_models.dart' show FieldErrors;
import 'order_settings_repository.dart';
import 'widgets/settings_fields.dart';

/// The kitchen screen, scheduled orders and table service switches of a branch.
class OperationsSettingsScreen extends ConsumerWidget {
  const OperationsSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const title = 'Operations settings';
    final branch = ref.watch(selectedBranchProvider);
    if (branch == null) {
      return const AppPage(
        title: title,
        scroll: false,
        body: EmptyState(
          icon: Icons.storefront_outlined,
          title: 'No branch yet',
          message: 'Add a branch first. These settings belong to a branch.',
        ),
      );
    }
    final role = ref.watch(memberRoleProvider);
    if (role.isLoading) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!ref.watch(orderPermissionsProvider).canManageSettings) {
      return const SettingsLocked(
        title: title,
        message: 'Ask the owner or an admin to change how the kitchen, bookings and table service work.',
      );
    }
    return SettingsLoader<OperationsInput>(
      title: title,
      reloadKey: branch.id,
      load: () async {
        final row = await ref.read(orderSettingsRepositoryProvider).row(branch.id, OperationsInput.selectColumns);
        return OperationsInput.fromRow(row);
      },
      builder: (context, data, reload) => _OperationsForm(key: ValueKey(branch.id), branch: branch, data: data),
    );
  }
}

class _OperationsForm extends ConsumerStatefulWidget {
  const _OperationsForm({super.key, required this.branch, required this.data});

  final Branch branch;
  final OperationsInput data;

  @override
  ConsumerState<_OperationsForm> createState() => _OperationsFormState();
}

class _OperationsFormState extends ConsumerState<_OperationsForm> {
  final _c = ControllerBag();
  late bool _itemTracking;
  late bool _partialReady;
  late bool _canReschedule;
  late bool _callWaiter;
  late bool _requestBill;
  FieldErrors _errors = const {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final d = widget.data;
    _itemTracking = d.itemTracking;
    _partialReady = d.partialReady;
    _canReschedule = d.customerCanReschedule;
    _callWaiter = d.callWaiter;
    _requestBill = d.requestBill;
    _c.fill({
      'delayAfter': d.delayAfter,
      'scheduledLead': d.scheduledLead,
      'slotCapacity': d.slotCapacity,
      'changeCutoff': d.changeCutoff,
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  OperationsInput _input() => OperationsInput(
        itemTracking: _itemTracking,
        partialReady: _partialReady,
        delayAfter: _c['delayAfter'].text,
        scheduledLead: _c['scheduledLead'].text,
        slotCapacity: _c['slotCapacity'].text,
        customerCanReschedule: _canReschedule,
        changeCutoff: _c['changeCutoff'].text,
        callWaiter: _callWaiter,
        requestBill: _requestBill,
      );

  void _clearError(String key) {
    if (_errors.containsKey(key)) setState(() => _errors = {..._errors}..remove(key));
  }

  Future<void> _save() async {
    if (_saving) return;
    final input = _input();
    final errors = input.validate();
    if (errors.isNotEmpty) {
      setState(() => _errors = errors);
      showToast(context, 'Check the settings marked in red', isError: true);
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
      successMessage: 'Operations settings saved',
    );
    if (mounted) setState(() => _saving = false);
    if (ok) FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final warnings = _input().warnings();
    return AppPage(
      title: 'Operations settings',
      subtitle: widget.branch.name,
      bottomBar: StickyActionBar(
        child: AppButton(label: 'Save changes', expand: true, loading: _saving, onPressed: _save),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'Kitchen screen',
            subtitle: 'How tickets behave on the kitchen display.',
            children: [
              SwitchRow(
                title: 'Mark dishes one by one',
                subtitle: 'Cooks can start and finish each dish of a ticket, not only the whole order.',
                value: _itemTracking,
                onChanged: (on) => setState(() {
                  _itemTracking = on;
                  if (!on) _partialReady = false;
                }),
              ),
              if (_itemTracking)
                SwitchRow(
                  title: 'Let ready dishes go out first',
                  subtitle: 'Waiters see dishes that are ready before the rest of the order is done.',
                  value: _partialReady,
                  onChanged: (on) => setState(() => _partialReady = on),
                ),
              SettingsField.whole(
                label: 'Mark a ticket late after',
                controller: _c['delayAfter'],
                suffixText: 'min',
                errorText: _errors['delayAfter'],
                helper: 'Counted from when the order was accepted. Use 0 to follow each dish\'s preparation time.',
                onChanged: () => _clearError('delayAfter'),
              ),
              SettingsField.whole(
                label: 'Show scheduled orders on the kitchen screen',
                controller: _c['scheduledLead'],
                suffixText: 'min before',
                errorText: _errors['scheduledLead'],
                helper: 'A booking joins the kitchen queue this long before it is wanted. Use 0 to show it at the time.',
                onChanged: () => _clearError('scheduledLead'),
              ),
            ],
          ),
          FormSection(
            title: 'Scheduled orders',
            subtitle: 'Orders that guests book for a later time.',
            children: [
              SettingsField.whole(
                label: 'Orders per 15 minutes',
                controller: _c['slotCapacity'],
                suffixText: 'orders',
                errorText: _errors['slotCapacity'],
                helper: 'The kitchen takes no more than this many bookings in one quarter hour. Use 0 for no limit.',
                onChanged: () => _clearError('slotCapacity'),
              ),
              SwitchRow(
                title: 'Guests can change the time',
                subtitle: 'They can move a booking from the order page.',
                value: _canReschedule,
                onChanged: (on) => setState(() => _canReschedule = on),
              ),
              SettingsField.whole(
                label: 'Guests can change or cancel until',
                controller: _c['changeCutoff'],
                suffixText: 'min before',
                errorText: _errors['changeCutoff'],
                helper: 'Applies even after the restaurant accepted the order. Use 0 to allow it only before the order is accepted.',
                onChanged: () => _clearError('changeCutoff'),
              ),
            ],
          ),
          FormSection(
            title: 'Table service',
            subtitle: 'Buttons that guests see on the order page of a dine-in order.',
            children: [
              SwitchRow(
                title: 'Call a waiter',
                subtitle: 'The request appears under Tables > Requests.',
                value: _callWaiter,
                onChanged: (on) => setState(() => _callWaiter = on),
              ),
              SwitchRow(
                title: 'Request the bill',
                subtitle: 'Only shown once the table has something to pay.',
                value: _requestBill,
                onChanged: (on) => setState(() => _requestBill = on),
              ),
              for (final note in warnings) SettingsNote(note, warn: true),
            ],
          ),
        ],
      ),
    );
  }
}
