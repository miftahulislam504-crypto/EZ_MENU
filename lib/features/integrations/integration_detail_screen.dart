import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/env.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/widgets.dart';
import '../segments/segment_widgets.dart' show SegmentNote;
import 'integration_events_screen.dart';
import 'integration_models.dart';
import 'integration_products_screen.dart';
import 'integration_providers.dart';
import 'integration_repository.dart';
import 'integration_widgets.dart';
import 'integrations_logic.dart';

/// One connection: whether it works, who owns what, what is sent, the keys, the branch links and
/// the links to the dish mapping and the event list.
class IntegrationDetailScreen extends ConsumerStatefulWidget {
  const IntegrationDetailScreen({super.key, required this.connectionId});

  final String connectionId;

  @override
  ConsumerState<IntegrationDetailScreen> createState() => _IntegrationDetailScreenState();
}

class _IntegrationDetailScreenState extends ConsumerState<IntegrationDetailScreen> {
  /// Changes when the connection is reloaded, so the settings form starts again from what is stored.
  int _version = 0;

  Future<void> _reload() async {
    ref.invalidate(integrationDetailProvider(widget.connectionId));
    ref.invalidate(integrationListProvider);
    try {
      await ref.read(integrationDetailProvider(widget.connectionId).future);
    } catch (_) {
      // The view shows the error.
    }
    if (mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(integrationDetailProvider(widget.connectionId));
    final loaded = async.valueOrNull;
    return AppPage(
      title: loaded?.connection.name ?? 'Connection',
      subtitle: loaded == null ? null : providerLabel(loaded.connection.provider),
      onRefresh: _reload,
      body: AsyncValueView<IntegrationDetail>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonList(rows: 5),
        data: (detail) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _StatusSection(detail: detail, onChanged: _reload),
            const SizedBox(height: Sp.lg),
            _LinksSection(detail: detail, onChanged: _reload),
            _SettingsSection(key: ValueKey('settings-${detail.connection.id}-$_version'), detail: detail, onChanged: _reload),
            _CredentialsSection(key: ValueKey('keys-${detail.connection.id}-$_version'), detail: detail, onChanged: _reload),
            _InboundSection(detail: detail, onChanged: _reload),
            _BranchesSection(detail: detail, onChanged: _reload),
            _RemoveSection(detail: detail),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Status
// ---------------------------------------------------------------------------

class _StatusSection extends ConsumerStatefulWidget {
  const _StatusSection({required this.detail, required this.onChanged});

  final IntegrationDetail detail;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_StatusSection> createState() => _StatusSectionState();
}

class _StatusSectionState extends ConsumerState<_StatusSection> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    final ok = await runWithToast(context, action, onError: friendlyError, successMessage: done);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.detail;
    final c = detail.connection;
    final now = DateTime.now();
    final repo = ref.read(integrationRepositoryProvider);
    final checklist = c.isLive ? const <String>[] : connectChecklist(detail);
    final blocked = checklist.any(checklistBlocks);
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconBadge(providerIcon(c.provider)),
                  const SizedBox(width: Sp.md),
                  Expanded(child: Text(c.name, style: context.textStyles.titleMedium)),
                  HealthPill(c.health),
                ],
              ),
              const SizedBox(height: Sp.md),
              Text(healthSentence(c, now), style: context.textStyles.bodyMedium),
              if (c.lastError != null && c.status != 'paused') ...[
                const SizedBox(height: Sp.sm),
                Text(
                  'Last error: ${c.lastError}',
                  style: context.textStyles.bodySmall?.copyWith(color: palette.danger),
                ),
              ],
              const SizedBox(height: Sp.lg),
              EventCountStrip(c.counts),
              if (detail.lastSync != null) ...[
                const SizedBox(height: Sp.md),
                Text(
                  'Last activity: ${syncKindLabel(detail.lastSync!.kind)}, ${syncStatusLabel(detail.lastSync!.status).toLowerCase()}, '
                  '${timeAgo(detail.lastSync!.at, now)}.',
                  style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: Sp.md),
        if (checklist.isNotEmpty) ...[
          for (final line in checklist)
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.xs),
              child: SegmentNote(line, icon: Icons.checklist_rounded, warning: true),
            ),
          const SizedBox(height: Sp.sm),
        ],
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            if (c.status == 'connected')
              AppButton(
                label: 'Pause',
                icon: Icons.pause_rounded,
                kind: AppButtonKind.secondary,
                loading: _busy,
                onPressed: () => _run(() => repo.setStatus(c.id, 'paused'), 'Paused'),
              )
            else
              AppButton(
                label: c.status == 'error' ? 'Switch on again' : 'Switch on',
                icon: Icons.power_settings_new_rounded,
                loading: _busy,
                onPressed: blocked ? null : () => _run(() => repo.setStatus(c.id, 'connected'), 'Switched on'),
              ),
            AppButton(
              label: 'Send a test event',
              icon: Icons.science_outlined,
              kind: AppButtonKind.tonal,
              onPressed: c.isLive && !_busy
                  ? () => _run(() => repo.sendTest(c.id), 'Test event queued. It is sent within a minute.')
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Links to the other screens
// ---------------------------------------------------------------------------

class _LinksSection extends StatelessWidget {
  const _LinksSection({required this.detail, required this.onChanged});

  final IntegrationDetail detail;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    final c = detail.connection;
    final needs = c.counts.needAttention;
    return ListGroup(
      title: 'Work with this connection',
      children: [
        ListRow(
          leading: const IconBadge(Icons.link_rounded),
          title: 'Dish mapping',
          subtitle: mappingProgressText(detail.itemsMapped, detail.itemsTotal),
          onTap: () async {
            await Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => IntegrationProductsScreen(connectionId: c.id, connectionName: c.name),
              ),
            );
            await onChanged();
          },
        ),
        ListRow(
          leading: const IconBadge(Icons.outbox_rounded),
          title: 'Events and history',
          subtitle: needs > 0
              ? '$needs ${needs == 1 ? 'event needs' : 'events need'} attention'
              : '${c.counts.sent} sent, ${c.counts.pending} waiting',
          onTap: () async {
            await Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => IntegrationEventsScreen(connectionId: c.id, connectionName: c.name),
              ),
            );
            await onChanged();
          },
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Settings: address, who owns what, what is sent
// ---------------------------------------------------------------------------

class _SettingsSection extends ConsumerStatefulWidget {
  const _SettingsSection({super.key, required this.detail, required this.onChanged});

  final IntegrationDetail detail;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_SettingsSection> createState() => _SettingsSectionState();
}

class _SettingsSectionState extends ConsumerState<_SettingsSection> {
  final _form = GlobalKey<FormState>();
  late IntegrationDraft _draft;
  late final TextEditingController _name;
  late final TextEditingController _url;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _draft = IntegrationDraft.from(widget.detail.connection);
    _name = TextEditingController(text: _draft.name);
    _url = TextEditingController(text: _draft.baseUrl ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  bool _pushValue(String key) {
    switch (key) {
      case 'orders':
        return _draft.pushOrders;
      case 'payments':
        return _draft.pushPayments;
      case 'invoices':
        return _draft.pushInvoices;
      case 'cancellations':
        return _draft.pushCancellations;
    }
    return false;
  }

  void _setPush(String key, bool value) {
    setState(() {
      switch (key) {
        case 'orders':
          _draft = _draft.copyWith(pushOrders: value);
        case 'payments':
          _draft = _draft.copyWith(pushPayments: value);
        case 'invoices':
          _draft = _draft.copyWith(pushInvoices: value);
        case 'cancellations':
          _draft = _draft.copyWith(pushCancellations: value);
      }
    });
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final url = _url.text.trim();
    final draft = _draft.copyWith(name: _name.text.trim(), baseUrl: url, clearBaseUrl: url.isEmpty);
    setState(() => _saving = true);
    final ok = await runWithToast(
      context,
      () => ref.read(integrationRepositoryProvider).save(businessId, draft),
      onError: friendlyError,
      successMessage: 'Saved',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final styles = context.textStyles;
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormSection(
            title: 'Connection',
            children: [
              AppTextField(
                label: 'Name',
                controller: _name,
                maxLength: 80,
                validator: validateConnectionName,
                textCapitalization: TextCapitalization.sentences,
              ),
              AppTextField(
                label: 'Web address of the other system',
                controller: _url,
                hint: 'https://pos.example.com/ez-menu',
                helper: 'EZ Menu sends events here. It must start with https:// and use a public domain name.',
                optional: true,
                keyboardType: TextInputType.url,
                validator: validateBaseUrl,
              ),
            ],
          ),
          FormSection(
            title: 'Who owns what',
            children: [
              SegmentedChoice<String>(
                label: 'Dish prices',
                value: _draft.masterMenuPrice,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(masterMenuPrice: v)),
                options: const [
                  ChoiceOption<String>(value: 'ez_menu', label: 'EZ Menu'),
                  ChoiceOption<String>(value: 'external', label: 'The other system'),
                ],
              ),
              Text(priceOwnerExplain(_draft.masterMenuPrice), style: styles.bodySmall?.copyWith(color: palette.muted)),
              SegmentedChoice<String>(
                label: 'Stock and availability',
                value: _draft.masterStock,
                onChanged: (v) => setState(() => _draft = _draft.copyWith(masterStock: v)),
                options: const [
                  ChoiceOption<String>(value: 'none', label: 'Not synced'),
                  ChoiceOption<String>(value: 'external', label: 'The other system'),
                ],
              ),
              Text(stockOwnerExplain(_draft.masterStock), style: styles.bodySmall?.copyWith(color: palette.muted)),
              if (_draft.masterStock == 'external') ...[
                SwitchRow(
                  title: 'Close a dish at zero',
                  subtitle: autoSoldOutExplain(_draft.stockAutoSoldOut),
                  value: _draft.stockAutoSoldOut,
                  onChanged: (v) => setState(() => _draft = _draft.copyWith(stockAutoSoldOut: v)),
                ),
                SwitchRow(
                  title: 'Reopen a dish when stock returns',
                  subtitle: autoRestockExplain(_draft.stockAutoRestock),
                  value: _draft.stockAutoRestock,
                  onChanged: (v) => setState(() => _draft = _draft.copyWith(stockAutoRestock: v)),
                ),
              ],
            ],
          ),
          FormSection(
            title: 'What EZ Menu sends',
            children: [
              for (final option in pushOptions)
                SwitchRow(
                  title: option.title,
                  subtitle: option.hint,
                  value: _pushValue(option.key),
                  onChanged: (v) => _setPush(option.key, v),
                ),
            ],
          ),
          AppButton(label: 'Save settings', expand: true, loading: _saving, onPressed: _save),
          const SizedBox(height: Sp.xl),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Credentials: written, never read back
// ---------------------------------------------------------------------------

class _CredentialsSection extends ConsumerStatefulWidget {
  const _CredentialsSection({super.key, required this.detail, required this.onChanged});

  final IntegrationDetail detail;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_CredentialsSection> createState() => _CredentialsSectionState();
}

class _CredentialsSectionState extends ConsumerState<_CredentialsSection> {
  final _apiKey = TextEditingController();
  final _secret = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _apiKey.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final id = widget.detail.connection.id;
    setState(() => _saving = true);
    final ok = await runWithToast(
      context,
      () => ref.read(integrationRepositoryProvider).saveCredentials(id, apiKey: _apiKey.text, signingSecret: _secret.text),
      onError: friendlyError,
      successMessage: 'Credentials saved',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      _apiKey.clear();
      _secret.clear();
      await widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;
    return FormSection(
      title: 'Credentials',
      children: [
        SegmentNote(
          'Saved keys are never shown again. Leave a field empty to keep what is stored.',
          icon: Icons.lock_outline_rounded,
        ),
        AppTextField(
          label: 'API key of the other system',
          controller: _apiKey,
          obscureText: true,
          optional: true,
          hint: d.hasApiKey ? 'A key is saved' : 'Not set',
          helper: 'Sent as a bearer token with every event.',
          onChanged: (_) => setState(() {}),
          validator: (v) => validateSecret(v, what: 'API key'),
        ),
        AppTextField(
          label: 'Signing secret',
          controller: _secret,
          obscureText: true,
          optional: true,
          hint: d.hasSigningSecret ? 'A secret is saved' : 'Not set',
          helper: 'Used to sign each event, so the other system can check it came from EZ Menu. Header: x-ez-signature.',
          onChanged: (_) => setState(() {}),
          validator: (v) => validateSecret(v, what: 'signing secret'),
        ),
        AppButton(
          label: 'Save credentials',
          kind: AppButtonKind.secondary,
          loading: _saving,
          onPressed: credentialsReady(_apiKey.text, _secret.text) ? _save : null,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Inbound key
// ---------------------------------------------------------------------------

class _InboundSection extends ConsumerStatefulWidget {
  const _InboundSection({required this.detail, required this.onChanged});

  final IntegrationDetail detail;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_InboundSection> createState() => _InboundSectionState();
}

class _InboundSectionState extends ConsumerState<_InboundSection> {
  bool _busy = false;

  Future<void> _create() async {
    final c = widget.detail.connection;
    if (c.hasInboundKey) {
      final yes = await confirmAction(
        context,
        title: 'Create a new key',
        message: 'The current key stops working at once. Give the new key to the other system, or it cannot send prices or stock.',
        confirmLabel: 'Create new key',
        destructive: true,
      );
      if (!yes || !mounted) return;
    }
    setState(() => _busy = true);
    String? key;
    final ok = await runWithToast(
      context,
      () async {
        key = await ref.read(integrationRepositoryProvider).rotateInboundKey(c.id);
      },
      onError: friendlyError,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    final shown = key;
    if (ok && shown != null) {
      await showInboundKeyDialog(context, shown);
      if (mounted) await widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.detail.connection;
    final url = integrationInboundUrl(Env.supabaseUrl);
    return FormSection(
      title: 'Calls from the other system',
      children: [
        Text(
          'The other system uses this key to read your menu, and to send prices or stock counts when it owns them. '
          'Send it in the x-ez-key header.',
          style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
        ),
        InfoLine(label: 'Inbound key', value: inboundKeyMask(c.inboundKeyHint)),
        if (url.isNotEmpty) InfoLine(label: 'Address', value: url, copyable: true),
        AppButton(
          label: c.hasInboundKey ? 'Create a new key' : 'Create a key',
          icon: Icons.vpn_key_outlined,
          kind: AppButtonKind.secondary,
          loading: _busy,
          onPressed: _create,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Branch links
// ---------------------------------------------------------------------------

class _BranchesSection extends ConsumerWidget {
  const _BranchesSection({required this.detail, required this.onChanged});

  final IntegrationDetail detail;
  final Future<void> Function() onChanged;

  Future<void> _edit(BuildContext context, WidgetRef ref, BranchMapRow b) async {
    final value = await showTextPrompt(
      context,
      title: 'Link ${b.name}',
      label: 'Branch id in the other system',
      initial: b.externalBranchId,
      hint: 'For example BR-001',
      message: 'Leave it empty to remove the link. Orders of a branch that is not linked are held back and shown as skipped.',
      allowEmpty: true,
      maxLength: 120,
      maxLines: 1,
    );
    if (value == null || !context.mounted) return;
    var retryable = 0;
    final ok = await runWithToast(
      context,
      () async {
        retryable = await ref.read(integrationRepositoryProvider).saveBranchMap(detail.connection.id, b.branchId, value);
      },
      onError: friendlyError,
      successMessage: value.trim().isEmpty ? 'Link removed' : 'Branch linked',
    );
    if (!ok || !context.mounted) return;
    if (retryable > 0) {
      showToast(context, '$retryable held back ${retryable == 1 ? 'event' : 'events'} can be retried now. Open Events and history.');
    }
    await onChanged();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListGroup(
      title: 'Branch links',
      children: [
        if (detail.branches.isEmpty)
          const Padding(
            padding: EdgeInsets.all(Sp.lg),
            child: SegmentNote('Add a branch first, then link it to the same branch in the other system.'),
          ),
        for (final b in detail.branches)
          ListRow(
            leading: const IconBadge(Icons.storefront_outlined),
            title: b.name,
            subtitle: b.mapped ? 'Linked to ${b.externalBranchId}' : 'Not linked. Its orders are held back.',
            trailing: StatusPill(b.mapped ? 'Linked' : 'Not linked', tone: b.mapped ? PillTone.success : PillTone.warning),
            onTap: () => _edit(context, ref, b),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Remove
// ---------------------------------------------------------------------------

class _RemoveSection extends ConsumerStatefulWidget {
  const _RemoveSection({required this.detail});

  final IntegrationDetail detail;

  @override
  ConsumerState<_RemoveSection> createState() => _RemoveSectionState();
}

class _RemoveSectionState extends ConsumerState<_RemoveSection> {
  bool _busy = false;

  Future<void> _remove() async {
    final c = widget.detail.connection;
    final yes = await confirmAction(
      context,
      title: 'Remove this connection',
      message: 'Dish links, branch links, events and history of ${c.name} are deleted. Orders and menu stay as they are. '
          'Stock counts are kept and become manual counts.',
      confirmLabel: 'Remove connection',
      destructive: true,
    );
    if (!yes || !mounted) return;
    setState(() => _busy = true);
    final ok = await runWithToast(
      context,
      () => ref.read(integrationRepositoryProvider).delete(c.id),
      onError: friendlyError,
      successMessage: 'Connection removed',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      ref.invalidate(integrationListProvider);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: AppButton(
        label: 'Remove connection',
        icon: Icons.delete_outline_rounded,
        kind: AppButtonKind.danger,
        loading: _busy,
        onPressed: _remove,
      ),
    );
  }
}
