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

/// How a branch takes orders: which kinds, how they are accepted, minimums,
/// tax and service charge, scheduling, cancelling and the receipt wording.
class OrderSettingsScreen extends ConsumerWidget {
  const OrderSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const title = 'Order settings';
    final branch = ref.watch(selectedBranchProvider);
    if (branch == null) {
      return const AppPage(
        title: title,
        scroll: false,
        body: EmptyState(
          icon: Icons.storefront_outlined,
          title: 'No branch yet',
          message: 'Add a branch first. Order settings belong to a branch.',
        ),
      );
    }
    final role = ref.watch(memberRoleProvider);
    if (role.isLoading) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!ref.watch(orderPermissionsProvider).canManageSettings) {
      return const SettingsLocked(
        title: title,
        message: 'Ask the owner or an admin to change how this branch takes orders.',
      );
    }
    return SettingsLoader<OrderRulesInput>(
      title: title,
      reloadKey: branch.id,
      load: () async => OrderRulesInput.fromRow(
        await ref.read(orderSettingsRepositoryProvider).row(branch.id, OrderRulesInput.selectColumns),
      ),
      builder: (context, initial, reload) => _OrderRulesForm(
        key: ValueKey(branch.id),
        branch: branch,
        initial: initial,
      ),
    );
  }
}

class _OrderRulesForm extends ConsumerStatefulWidget {
  const _OrderRulesForm({super.key, required this.branch, required this.initial});

  final Branch branch;
  final OrderRulesInput initial;

  @override
  ConsumerState<_OrderRulesForm> createState() => _OrderRulesFormState();
}

class _OrderRulesFormState extends ConsumerState<_OrderRulesForm> {
  final _c = ControllerBag();
  FieldErrors _errors = const {};
  bool _saving = false;

  late bool _orderingEnabled;
  late bool _dineIn;
  late bool _takeaway;
  late bool _delivery;
  late String _acceptance;
  late String _taxMode;
  late List<String> _serviceTypes;
  late bool _allowScheduled;
  late bool _customerCanCancel;
  late bool _requireName;
  late bool _requirePhone;

  @override
  void initState() {
    super.initState();
    final r = widget.initial;
    _orderingEnabled = r.orderingEnabled;
    _dineIn = r.dineIn;
    _takeaway = r.takeaway;
    _delivery = r.delivery;
    _acceptance = r.acceptanceMode;
    _taxMode = r.taxMode;
    _serviceTypes = r.serviceTypes;
    _allowScheduled = r.allowScheduled;
    _customerCanCancel = r.customerCanCancel;
    _requireName = r.requireNameDineIn;
    _requirePhone = r.requirePhoneDineIn;
    _c.fill({
      'prepTime': r.prepTime,
      'minOrder': r.minOrder,
      'taxLabel': r.taxLabel,
      'taxRate': r.taxRate,
      'taxRegistration': r.taxRegistration,
      'serviceRate': r.serviceRate,
      'scheduleLead': r.scheduleLead,
      'scheduleMaxDays': r.scheduleMaxDays,
      'pendingAlertMin': r.pendingAlertMin,
      'headerEn': r.headerEn,
      'headerBn': r.headerBn,
      'footerEn': r.footerEn,
      'footerBn': r.footerBn,
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  OrderRulesInput _input() => OrderRulesInput(
        orderingEnabled: _orderingEnabled,
        dineIn: _dineIn,
        takeaway: _takeaway,
        delivery: _delivery,
        acceptanceMode: _acceptance,
        prepTime: _c['prepTime'].text,
        minOrder: _c['minOrder'].text,
        requireNameDineIn: _requireName,
        requirePhoneDineIn: _requirePhone,
        taxLabel: _c['taxLabel'].text,
        taxRate: _c['taxRate'].text,
        taxMode: _taxMode,
        taxRegistration: _c['taxRegistration'].text,
        serviceRate: _c['serviceRate'].text,
        serviceTypes: _serviceTypes,
        allowScheduled: _allowScheduled,
        scheduleLead: _c['scheduleLead'].text,
        scheduleMaxDays: _c['scheduleMaxDays'].text,
        customerCanCancel: _customerCanCancel,
        pendingAlertMin: _c['pendingAlertMin'].text,
        // Customer SMS and email need a provider connection, so these two
        // are not offered yet; whatever is stored stays as it is.
        notifySms: widget.initial.notifySms,
        notifyEmail: widget.initial.notifyEmail,
        headerEn: _c['headerEn'].text,
        headerBn: _c['headerBn'].text,
        footerEn: _c['footerEn'].text,
        footerBn: _c['footerBn'].text,
      );

  void _touch(String key) {
    if (_errors.containsKey(key)) setState(() => _errors = {..._errors}..remove(key));
  }

  Future<void> _save() async {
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
    final alertChanged = input.pendingAlertMin.trim() != widget.initial.pendingAlertMin.trim();
    final ok = await runWithToast(
      context,
      () => ref.read(orderSettingsRepositoryProvider).update(widget.branch.id, input.toUpdate()),
      onError: friendlyError,
      successMessage: 'Order settings saved',
    );
    if (ok && alertChanged) ref.invalidate(orderBoardProvider);
    if (mounted) setState(() => _saving = false);
    if (ok) FocusManager.instance.primaryFocus?.unfocus();
  }

  // ---- small builders --------------------------------------------------------------------------

  Widget _whole(String key, String label, {String? helper, String? suffix}) => SettingsField.whole(
        label: label,
        controller: _c[key],
        errorText: _errors[key],
        helper: helper,
        suffixText: suffix,
        onChanged: () => _touch(key),
      );

  Widget _amount(String key, String label, {String? helper, String? prefix, String? suffix}) =>
      SettingsField(
        label: label,
        controller: _c[key],
        errorText: _errors[key],
        helper: helper,
        prefixText: prefix,
        suffixText: suffix,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: () => _touch(key),
      );

  Widget _text(
    String key,
    String label, {
    String? helper,
    int? maxLength,
    int maxLines = 1,
    bool optional = true,
  }) =>
      SettingsField(
        label: label,
        controller: _c[key],
        errorText: _errors[key],
        helper: helper,
        maxLength: maxLength,
        maxLines: maxLines,
        optional: optional,
        textCapitalization: TextCapitalization.sentences,
        onChanged: () => _touch(key),
      );

  @override
  Widget build(BuildContext context) {
    final symbol = currencyHint();
    return AppPage(
      title: 'Order settings',
      subtitle: widget.branch.name,
      bottomBar: StickyActionBar(
        child: AppButton(
          label: 'Save changes',
          expand: true,
          loading: _saving,
          onPressed: _save,
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'Taking orders',
            subtitle: 'What customers can order from this branch.',
            children: [
              SwitchRow(
                title: 'Accept orders from customers',
                subtitle: 'Turn off to stop every new order. The menu stays visible.',
                value: _orderingEnabled,
                onChanged: (v) => setState(() {
                  _orderingEnabled = v;
                  _touch('types');
                }),
              ),
              OrderTypePicker(
                label: 'Order types',
                selected: _input().enabledTypes,
                enabled: _orderingEnabled,
                errorText: _errors['types'],
                helper: 'Dine-in orders come from table QR codes.',
                onChanged: (types) => setState(() {
                  _dineIn = types.contains('dine_in');
                  _takeaway = types.contains('takeaway');
                  _delivery = types.contains('delivery');
                  _touch('types');
                }),
              ),
              if (_delivery)
                Row(
                  children: [
                    const Expanded(
                      child: SettingsNote(
                        'Delivery areas, charges and delivery time are set in Delivery settings.',
                        icon: Icons.delivery_dining_outlined,
                      ),
                    ),
                    const SizedBox(width: Sp.sm),
                    AppButton(
                      label: 'Open',
                      kind: AppButtonKind.tonal,
                      onPressed: () => context.push(AppRoutes.deliverySettings),
                    ),
                  ],
                ),
            ],
          ),
          FormSection(
            title: 'Accepting and preparing',
            children: [
              SegmentedChoice<String>(
                label: 'How new orders are accepted',
                options: const [
                  ChoiceOption(value: 'manual', label: 'Staff accept', icon: Icons.touch_app_outlined),
                  ChoiceOption(value: 'auto', label: 'Automatically', icon: Icons.bolt_rounded),
                ],
                value: _acceptance,
                onChanged: (v) => setState(() => _acceptance = v),
              ),
              Text(
                _acceptance == 'auto'
                    ? 'Every new order is accepted at once and goes to the kitchen. You can still cancel it afterwards.'
                    : 'A new order waits until staff accept or decline it.',
                style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
              ),
              _whole(
                'prepTime',
                'Usual preparation time',
                suffix: 'min',
                helper: 'Customers see this as the estimate.',
              ),
              _whole(
                'pendingAlertMin',
                'Alert when a new order waits',
                suffix: 'min',
                helper: 'The order turns red on the board and the alert sounds again.',
              ),
              _amount(
                'minOrder',
                'Minimum order amount',
                prefix: '$symbol ',
                helper: 'Use 0 for no minimum.',
              ),
            ],
          ),
          FormSection(
            title: 'Dine-in details',
            subtitle: 'What a customer must enter when ordering from a table.',
            children: [
              SwitchRow(
                title: 'Ask for a name',
                value: _requireName,
                onChanged: (v) => setState(() => _requireName = v),
              ),
              SwitchRow(
                title: 'Ask for a mobile number',
                value: _requirePhone,
                onChanged: (v) => setState(() => _requirePhone = v),
              ),
            ],
          ),
          FormSection(
            title: 'Tax and service charge',
            subtitle: 'Added to every order automatically.',
            children: [
              _text('taxLabel', 'Tax name', maxLength: 20, optional: false, helper: 'For example VAT.'),
              _amount('taxRate', 'Tax rate', suffix: '%', helper: 'Use 0 if you do not charge tax.'),
              SegmentedChoice<String>(
                label: 'How tax is applied',
                options: const [
                  ChoiceOption(value: 'exclusive', label: 'Added on top'),
                  ChoiceOption(value: 'inclusive', label: 'Included in prices'),
                ],
                value: _taxMode,
                onChanged: (v) => setState(() => _taxMode = v),
              ),
              _text(
                'taxRegistration',
                'Tax registration number',
                helper: 'Printed on receipts.',
                maxLength: 60,
              ),
              _amount('serviceRate', 'Service charge', suffix: '%', helper: 'Use 0 for none.'),
              OrderTypePicker(
                label: 'Charge service on',
                selected: _serviceTypes,
                helper: 'Only these order types get the service charge.',
                onChanged: (types) => setState(() => _serviceTypes = types),
              ),
            ],
          ),
          FormSection(
            title: 'Orders for later',
            children: [
              SwitchRow(
                title: 'Allow scheduled orders',
                subtitle: 'Customers can pick a time later today or in the next few days.',
                value: _allowScheduled,
                onChanged: (v) => setState(() => _allowScheduled = v),
              ),
              if (_allowScheduled) ...[
                _whole(
                  'scheduleLead',
                  'Earliest time',
                  suffix: 'min from now',
                  helper: 'How much notice the kitchen needs.',
                ),
                _whole('scheduleMaxDays', 'How far ahead', suffix: 'days'),
              ],
            ],
          ),
          FormSection(
            title: 'Cancelling',
            children: [
              SwitchRow(
                title: 'Customers can cancel',
                subtitle: 'Only while the restaurant has not accepted the order yet.',
                value: _customerCanCancel,
                onChanged: (v) => setState(() => _customerCanCancel = v),
              ),
            ],
          ),
          FormSection(
            title: 'Receipt wording',
            subtitle: 'Printed at the top and bottom of every receipt.',
            children: [
              _text('headerEn', 'Top message (English)', maxLength: 200, maxLines: 2),
              _text('headerBn', 'Top message (Bangla)', maxLength: 200, maxLines: 2),
              _text('footerEn', 'Bottom message (English)', maxLength: 300, maxLines: 2),
              _text('footerBn', 'Bottom message (Bangla)', maxLength: 300, maxLines: 2),
              const SettingsNote(
                'Customers follow their order on a tracking page. SMS and email updates need a '
                'provider connection and come in a later release.',
                icon: Icons.notifications_none_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The currency sign of the business, for amount boxes.
  String currencyHint() {
    final business = ref.read(currentBusinessProvider).valueOrNull;
    return currencySymbol(business?.currency ?? 'BDT');
  }
}
