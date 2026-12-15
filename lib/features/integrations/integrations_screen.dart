import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../segments/segment_widgets.dart' show SegmentNote;
import 'integration_detail_screen.dart';
import 'integration_models.dart';
import 'integration_providers.dart';
import 'integration_repository.dart';
import 'integration_widgets.dart';
import 'integrations_logic.dart';

/// Connections to EZ POS, EZ ERP or your own software. Optional: EZ Menu works on its own.
class IntegrationsScreen extends ConsumerStatefulWidget {
  const IntegrationsScreen({super.key});

  @override
  ConsumerState<IntegrationsScreen> createState() => _IntegrationsScreenState();
}

class _IntegrationsScreenState extends ConsumerState<IntegrationsScreen> {
  Future<void> _reload() async {
    ref.invalidate(integrationListProvider);
    try {
      await ref.read(integrationListProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  Future<void> _open(Integration c) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => IntegrationDetailScreen(connectionId: c.id)),
    );
    if (mounted) await _reload();
  }

  Future<void> _add() async {
    final draft = await showAppSheet<IntegrationDraft>(
      context,
      title: 'Add a connection',
      builder: (sheetContext) => const _AddConnectionForm(),
    );
    if (draft == null || !mounted) return;
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    String? id;
    final ok = await runWithToast(
      context,
      () async {
        id = await ref.read(integrationRepositoryProvider).save(businessId, draft);
      },
      onError: friendlyError,
      successMessage: 'Connection added. Finish the setup to switch it on.',
    );
    if (!ok || !mounted) return;
    await _reload();
    final newId = id;
    if (newId != null && mounted) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => IntegrationDetailScreen(connectionId: newId)),
      );
      if (mounted) await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    if (!access.has(Perm.businessManage)) {
      return const AppPage(
        title: 'Integrations',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot manage integrations',
          message: 'Ask the owner to give you the permission to manage the business.',
        ),
      );
    }
    final async = ref.watch(integrationListProvider);
    return AppPage(
      title: 'Integrations',
      subtitle: 'Connect EZ POS, EZ ERP or your own software',
      onRefresh: _reload,
      actions: [
        IconButton(tooltip: 'Add a connection', icon: const Icon(Icons.add_rounded), onPressed: _add),
      ],
      body: AsyncValueView<IntegrationList?>(
        value: async,
        onRetry: _reload,
        loading: const SkeletonBox(height: 160, radius: 16),
        data: (data) {
          final all = data?.connections ?? const <Integration>[];
          final now = DateTime.now();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SegmentNote(
                'EZ Menu works fully on its own. A connection is optional. For every kind of data you choose which system owns it, '
                'so a change in one place never overwrites the other by surprise.',
                icon: Icons.shield_outlined,
              ),
              const SizedBox(height: Sp.lg),
              if (all.isEmpty)
                EmptyState(
                  icon: Icons.hub_outlined,
                  title: 'No connections yet',
                  message: 'Send finished orders, payments and invoices to EZ POS or EZ ERP, and take stock counts or prices back.',
                  actionLabel: 'Add a connection',
                  onAction: _add,
                )
              else
                ListGroup(
                  title: 'Connections',
                  children: [
                    for (final c in all)
                      ListRow(
                        leading: IconBadge(providerIcon(c.provider)),
                        title: c.name,
                        subtitle: '${providerLabel(c.provider)}\n${healthSentence(c, now)}',
                        trailing: HealthPill(c.health),
                        onTap: () => _open(c),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The sheet that asks what to connect to. It pops an [IntegrationDraft] with the answers.
class _AddConnectionForm extends StatefulWidget {
  const _AddConnectionForm();

  @override
  State<_AddConnectionForm> createState() => _AddConnectionFormState();
}

class _AddConnectionFormState extends State<_AddConnectionForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _url = TextEditingController();
  String _provider = 'ez_pos';

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      IntegrationDraft(
        provider: _provider,
        name: _name.text.trim(),
        baseUrl: _url.text.trim().isEmpty ? null : _url.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedChoice<String>(
              label: 'System',
              value: _provider,
              onChanged: (v) => setState(() => _provider = v),
              options: [
                for (final p in providerKinds)
                  ChoiceOption<String>(value: p.key, label: p.label, icon: providerIcon(p.key)),
              ],
            ),
            const SizedBox(height: Sp.sm),
            Text(
              providerHint(_provider),
              style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
            ),
            const SizedBox(height: Sp.lg),
            AppTextField(
              label: 'Name',
              controller: _name,
              hint: 'Main branch POS',
              maxLength: 80,
              validator: validateConnectionName,
              textCapitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: Sp.md),
            AppTextField(
              label: 'Web address of the other system',
              controller: _url,
              hint: 'https://pos.example.com/ez-menu',
              helper: 'It must start with https://. You can add it later.',
              optional: true,
              keyboardType: TextInputType.url,
              validator: validateBaseUrl,
            ),
            const SizedBox(height: Sp.xl),
            AppButton(label: 'Add connection', expand: true, onPressed: _submit),
          ],
        ),
      ),
    );
  }
}
