import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/env.dart';
import '../../core/session/models.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/utils/controllers.dart';
import '../../core/widgets/widgets.dart';
import '../ordering/order_labels.dart';
import '../orders/order_board_controller.dart';
import 'order_settings_models.dart';
import 'order_settings_repository.dart';
import 'widgets/settings_fields.dart';

class _PaymentData {
  const _PaymentData({required this.rules, required this.enabledTypes, required this.gateway});

  final PaymentRulesInput rules;
  final List<String> enabledTypes;
  final GatewayStatus gateway;
}

/// Which payment methods each order type accepts, whether customers can pay
/// online, and the payment gateway behind online payments.
class PaymentSettingsScreen extends ConsumerWidget {
  const PaymentSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const title = 'Payment settings';
    final branch = ref.watch(selectedBranchProvider);
    final businessId = ref.watch(currentBusinessIdProvider);
    if (branch == null || businessId == null) {
      return const AppPage(
        title: title,
        scroll: false,
        body: EmptyState(
          icon: Icons.storefront_outlined,
          title: 'No branch yet',
          message: 'Add a branch first. Payment settings belong to a branch.',
        ),
      );
    }
    final role = ref.watch(memberRoleProvider);
    if (role.isLoading) return const AppPage(title: title, scroll: false, body: LoadingView());
    if (!ref.watch(orderPermissionsProvider).canManageSettings) {
      return const SettingsLocked(
        title: title,
        message: 'Ask the owner or an admin to change payment methods and the payment gateway.',
      );
    }
    return SettingsLoader<_PaymentData>(
      title: title,
      reloadKey: branch.id,
      load: () async {
        final repo = ref.read(orderSettingsRepositoryProvider);
        final row = await repo.row(branch.id, PaymentRulesInput.selectColumns);
        final gateway = await repo.gatewayStatus(businessId);
        return _PaymentData(
          rules: PaymentRulesInput.fromRow(row),
          enabledTypes: PaymentRulesInput.enabledTypesOf(row),
          gateway: gateway,
        );
      },
      builder: (context, data, reload) => _PaymentForm(
        key: ValueKey(branch.id),
        branch: branch,
        businessId: businessId,
        data: data,
      ),
    );
  }
}

class _PaymentForm extends ConsumerStatefulWidget {
  const _PaymentForm({
    super.key,
    required this.branch,
    required this.businessId,
    required this.data,
  });

  final Branch branch;
  final String businessId;
  final _PaymentData data;

  @override
  ConsumerState<_PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends ConsumerState<_PaymentForm> {
  final _c = ControllerBag();
  late List<String> _cashTypes;
  late bool _online;
  late List<String> _requiredTypes;
  late GatewayStatus _gateway;
  FieldErrors _errors = const {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final r = widget.data.rules;
    _cashTypes = r.cashTypes;
    _online = r.onlineEnabled;
    _requiredTypes = r.onlineRequiredTypes;
    _gateway = widget.data.gateway;
    _c.fill({'advance': r.advancePercent});
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  List<String> get _types => widget.data.enabledTypes;

  PaymentRulesInput _input() => PaymentRulesInput(
        cashTypes: _cashTypes,
        onlineEnabled: _online,
        onlineRequiredTypes: _requiredTypes,
        advancePercent: _c['advance'].text,
      );

  void _toggle(List<String> list, String type, bool on, ValueChanged<List<String>> set) {
    final next = {...list};
    on ? next.add(type) : next.remove(type);
    setState(() {
      set([
        for (final key in orderTypeKeys)
          if (next.contains(key)) key,
      ]);
      _errors = const {};
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final input = _input();
    final errors = input.validate(enabledTypes: _types);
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
      successMessage: 'Payment settings saved',
    );
    if (mounted) setState(() => _saving = false);
    if (ok) FocusManager.instance.primaryFocus?.unfocus();
  }

  Future<void> _openGateway() async {
    final updated = await showAppSheet<GatewayStatus>(
      context,
      title: _gateway.configured ? 'Payment gateway' : 'Connect a payment gateway',
      builder: (_) => _GatewaySheet(businessId: widget.businessId, current: _gateway),
    );
    if (updated != null && mounted) {
      setState(() => _gateway = updated);
      showToast(context, 'Payment gateway saved');
    }
  }

  Future<void> _disconnect() async {
    final ok = await confirmAction(
      context,
      title: 'Disconnect the payment gateway?',
      message: 'Customers will not be able to pay online until you connect a gateway again. '
          'Your saved store password is removed.',
      confirmLabel: 'Disconnect',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final done = await runWithToast(
      context,
      () => ref.read(orderSettingsRepositoryProvider).disconnectGateway(widget.businessId),
      onError: friendlyError,
      successMessage: 'Payment gateway disconnected',
    );
    if (done && mounted) setState(() => _gateway = const GatewayStatus());
  }

  String _cashTitle(String type) {
    switch (type) {
      case 'dine_in':
        return 'Cash for dine-in';
      case 'takeaway':
        return 'Cash for takeaway';
      case 'delivery':
        return 'Cash on delivery';
    }
    return type;
  }

  String _cashHint(String type) {
    switch (type) {
      case 'dine_in':
        return 'The customer pays at the table or the counter.';
      case 'takeaway':
        return 'The customer pays when they pick the order up.';
      case 'delivery':
        return 'The customer pays the rider.';
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final input = _input();
    final warnings = input.warnings(gatewayReady: _gateway.configured && _gateway.isActive);
    final methodsError = _errors['methods'];

    return AppPage(
      title: 'Payment settings',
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
            title: 'Cash',
            subtitle: 'Where customers may choose to pay with cash.',
            children: [
              if (_types.isEmpty)
                const SettingsNote('Turn on an order type in Order settings first.', warn: true),
              for (final type in _types)
                SwitchRow(
                  title: _cashTitle(type),
                  subtitle: _cashHint(type),
                  value: _cashTypes.contains(type),
                  onChanged: (on) => _toggle(_cashTypes, type, on, (v) => _cashTypes = v),
                ),
              if (methodsError != null) SettingsNote(methodsError, danger: true),
            ],
          ),
          FormSection(
            title: 'Online payment',
            subtitle: 'Cards and mobile banking through your payment gateway.',
            children: [
              SwitchRow(
                title: 'Accept online payments',
                subtitle: 'Customers see a Pay online choice at checkout.',
                value: _online,
                onChanged: (on) => setState(() {
                  _online = on;
                  _errors = const {};
                }),
              ),
              if (_online) ...[
                for (final type in _types)
                  SwitchRow(
                    title: '${orderTypeName(type)}: must pay online',
                    subtitle: 'Customers cannot choose cash for these orders.',
                    value: _requiredTypes.contains(type),
                    onChanged: (on) => _toggle(_requiredTypes, type, on, (v) => _requiredTypes = v),
                  ),
                SettingsField.whole(
                  label: 'Advance payment',
                  controller: _c['advance'],
                  suffixText: '%',
                  errorText: _errors['advancePercent'],
                  helper: 'Lets a customer pay this share online now and the rest later. '
                      'Use 0 to turn the advance option off.',
                  onChanged: () {
                    if (_errors.containsKey('advancePercent')) {
                      setState(() => _errors = {..._errors}..remove('advancePercent'));
                    }
                  },
                ),
              ],
              for (final note in warnings) SettingsNote(note, warn: true),
            ],
          ),
          FormSection(
            title: 'Payment gateway',
            subtitle: 'Connect SSLCommerz to take online payments. An order is marked Paid only '
                'after the gateway confirms the payment.',
            children: [
              Row(
                children: [
                  StatusPill(
                    _gateway.configured ? 'Connected' : 'Not connected',
                    tone: _gateway.configured ? PillTone.success : PillTone.neutral,
                    icon: _gateway.configured ? Icons.check_circle_outline_rounded : null,
                  ),
                  if (_gateway.configured) ...[
                    const SizedBox(width: Sp.sm),
                    StatusPill(
                      _gateway.isLive ? 'Live' : 'Sandbox (testing)',
                      tone: _gateway.isLive ? PillTone.info : PillTone.warning,
                    ),
                  ],
                ],
              ),
              if (_gateway.configured) ...[
                Text(
                  'Store ID: ${_gateway.storeId ?? ''}'
                  '${_gateway.updatedAt == null ? '' : '   |   Updated ${formatWhen(_gateway.updatedAt!)}'}',
                  style: context.textStyles.bodyMedium?.copyWith(color: palette.muted),
                ),
                if (!_gateway.isLive)
                  const SettingsNote(
                    'Sandbox mode is for testing. No real money moves. Switch to Live when you are ready to take real payments.',
                    warn: true,
                  ),
              ],
              Row(
                children: [
                  Expanded(
                    child: AppButton(
                      label: _gateway.configured ? 'Edit connection' : 'Connect SSLCommerz',
                      icon: Icons.link_rounded,
                      kind: _gateway.configured ? AppButtonKind.secondary : AppButtonKind.primary,
                      onPressed: _openGateway,
                    ),
                  ),
                  if (_gateway.configured) ...[
                    const SizedBox(width: Sp.sm),
                    AppButton(
                      label: 'Disconnect',
                      kind: AppButtonKind.text,
                      onPressed: _disconnect,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---- connect or edit the gateway --------------------------------------------------------------------

class _GatewaySheet extends ConsumerStatefulWidget {
  const _GatewaySheet({required this.businessId, required this.current});

  final String businessId;
  final GatewayStatus current;

  @override
  ConsumerState<_GatewaySheet> createState() => _GatewaySheetState();
}

class _GatewaySheetState extends ConsumerState<_GatewaySheet> {
  late final TextEditingController _storeId = TextEditingController(text: widget.current.storeId ?? '');
  final _secret = TextEditingController();
  late String _mode = widget.current.configured ? widget.current.mode : 'sandbox';
  FieldErrors _errors = const {};
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _storeId.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final input = GatewayInput(mode: _mode, storeId: _storeId.text, secret: _secret.text);
    final errors = input.validate(alreadyConfigured: widget.current.configured);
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
      final status = await ref.read(orderSettingsRepositoryProvider).saveGateway(
            widget.businessId,
            mode: _mode,
            storeId: _storeId.text,
            secret: _secret.text,
          );
      if (mounted) Navigator.of(context).pop(status);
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
    final palette = context.palette;
    final ipn = gatewayIpnUrl(Env.supabaseUrl);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedChoice<String>(
            label: 'Mode',
            options: const [
              ChoiceOption(value: 'sandbox', label: 'Sandbox (testing)'),
              ChoiceOption(value: 'live', label: 'Live'),
            ],
            value: _mode,
            onChanged: (v) => setState(() => _mode = v),
          ),
          const SizedBox(height: Sp.lg),
          SettingsField(
            label: 'Store ID',
            controller: _storeId,
            errorText: _errors['storeId'],
            helper: 'From your SSLCommerz panel. Sandbox and live have different store IDs.',
            onChanged: () => setState(() => _errors = {..._errors}..remove('storeId')),
          ),
          const SizedBox(height: Sp.lg),
          SettingsField(
            label: 'Store password',
            controller: _secret,
            obscureText: true,
            errorText: _errors['secret'],
            optional: widget.current.configured,
            helper: widget.current.configured
                ? 'Leave empty to keep the saved password.'
                : 'It is stored on the server and is never shown again.',
            onChanged: () => setState(() => _errors = {..._errors}..remove('secret')),
          ),
          if (ipn.isNotEmpty) ...[
            const SizedBox(height: Sp.lg),
            const FieldLabel('IPN address'),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(
                color: context.colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(Rad.control),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      ipn,
                      style: context.textStyles.bodySmall,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy',
                    icon: const Icon(Icons.copy_rounded, size: 20),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: ipn));
                      if (context.mounted) showToast(context, 'Address copied');
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Set this as the IPN (notification) address in your SSLCommerz panel, so payments are '
              'confirmed even when the customer closes the page.',
              style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: Sp.md),
            SettingsNote(_error!, danger: true),
          ],
          const SizedBox(height: Sp.lg),
          AppButton(
            label: widget.current.configured ? 'Save connection' : 'Connect',
            expand: true,
            loading: _busy,
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}
