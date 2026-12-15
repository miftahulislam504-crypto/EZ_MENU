import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import 'print_agent.dart';
import 'print_agent_logic.dart';
import 'print_queue_screen.dart';
import 'printer_edit_screen.dart';
import 'printing_logic.dart';
import 'printing_models.dart';
import 'printing_providers.dart';
import 'printing_repository.dart';
import 'printing_widgets.dart';

const List<String> _operatePerms = [Perm.kitchenOperate, Perm.ordersOperate, Perm.operationsManage];

/// The printers of a branch, the switch that makes this device print for the
/// branch, and a plain account of which connections this version can send to.
class PrintersScreen extends ConsumerWidget {
  const PrintersScreen({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    try {
      await ref.refresh(printersProvider.future);
    } catch (_) {
      // The view shows the error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(accessProfileProvider);
    final canManage = access.has(Perm.operationsManage);
    if (!access.hasAny(_operatePerms)) {
      return const AppPage(
        title: 'Printers',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot use printers',
          message: 'Ask the owner to give you the kitchen or orders permission.',
        ),
      );
    }
    final branch = ref.watch(selectedBranchProvider);
    final async = ref.watch(printersProvider);
    return AppPage(
      title: 'Printers',
      subtitle: branch == null ? null : (branch.nameEn ?? branch.nameBn),
      scroll: false,
      actions: [
        IconButton(
          tooltip: 'Print queue',
          icon: const Icon(Icons.format_list_bulleted_rounded),
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(builder: (_) => const PrintQueueScreen()),
          ),
        ),
      ],
      floatingActionButton: (branch == null || !canManage)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openEdit(context, ref, null),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add printer'),
            ),
      body: AsyncValueView<PrintersView?>(
        value: async,
        onRetry: () => _refresh(ref),
        loading: const SkeletonList(rows: 4),
        data: (view) {
          if (branch == null || view == null) {
            return const EmptyState(
              icon: Icons.storefront_outlined,
              title: 'No branch to show',
              message: 'Printers belong to a branch.',
            );
          }
          final now = DateTime.now();
          return RefreshIndicator(
            onRefresh: () => _refresh(ref),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 96),
              children: [
                _DeviceCard(branchId: branch.id),
                const SizedBox(height: Sp.lg),
                ListGroup(
                  title: 'Printers',
                  children: [
                    if (view.printers.isEmpty)
                      ListRow(
                        leading: const IconBadge(Icons.print_outlined),
                        title: 'No printers yet',
                        subtitle: canManage
                            ? 'Add the printers of this branch so kitchen tickets and receipts print by themselves.'
                            : 'Ask the owner or a manager to add the printers of this branch.',
                        showChevron: canManage,
                        onTap: canManage ? () => _openEdit(context, ref, null) : null,
                      ),
                    for (final printer in view.printers) _printerRow(context, ref, printer, canManage, now),
                  ],
                ),
                const SizedBox(height: Sp.lg),
                const _LimitsCard(),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _printerRow(BuildContext context, WidgetRef ref, Printer printer, bool canManage, DateTime now) {
    final status = printerStatus(printer);
    final details = <String>[
      printerSummary(printer),
      if (printerCheckText(printer, now) != null) printerCheckText(printer, now)!,
      if (printer.waitingJobs > 0) '${printer.waitingJobs} waiting',
      if (printer.failedJobs > 0) '${printer.failedJobs} failed',
    ];
    return ListRow(
      leading: IconBadge(printerKindIcon(printer.kind)),
      title: printer.name,
      subtitle: details.join('. '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusPill(status.label, tone: pillToneOf(status.tone)),
          PopupMenuButton<String>(
            tooltip: 'Printer actions',
            onSelected: (value) => _onMenu(context, ref, printer, value),
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: 'test',
                enabled: printer.isActive && connectionSendsFromApp(printer.connection),
                child: const Text('Send test page'),
              ),
              if (canManage) ...[
                const PopupMenuItem<String>(value: 'edit', child: Text('Edit')),
                PopupMenuItem<String>(
                  value: 'active',
                  child: Text(printer.isActive ? 'Turn off' : 'Turn on'),
                ),
                const PopupMenuItem<String>(value: 'delete', child: Text('Delete')),
              ],
            ],
          ),
        ],
      ),
      onTap: canManage ? () => _openEdit(context, ref, printer.id) : null,
    );
  }

  Future<void> _onMenu(BuildContext context, WidgetRef ref, Printer printer, String value) async {
    switch (value) {
      case 'test':
        await _testPrint(context, ref, printer);
      case 'edit':
        await _openEdit(context, ref, printer.id);
      case 'active':
        final changed = await runWithToast(
          context,
          () => ref.read(printingRepositoryProvider).setPrinterActive(printer.id, !printer.isActive),
          onError: friendlyError,
          successMessage: printer.isActive ? 'Printer turned off.' : 'Printer turned on.',
        );
        if (changed) await _refresh(ref);
      case 'delete':
        final go = await confirmAction(
          context,
          title: 'Delete ${printer.name}?',
          message: 'Its print queue and print history are deleted too. Past orders are not changed.',
          confirmLabel: 'Delete printer',
          destructive: true,
        );
        if (!go || !context.mounted) return;
        final ok = await runWithToast(
          context,
          () => ref.read(printingRepositoryProvider).deletePrinter(printer.id),
          onError: friendlyError,
          successMessage: 'Printer deleted.',
        );
        if (ok) await _refresh(ref);
    }
  }

  Future<void> _openEdit(BuildContext context, WidgetRef ref, String? printerId) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => PrinterEditScreen(printerId: printerId)),
    );
    if (changed == true) await _refresh(ref);
  }

  Future<void> _testPrint(BuildContext context, WidgetRef ref, Printer printer) async {
    final ok = await runWithToast(
      context,
      () async {
        await ref.read(printingRepositoryProvider).enqueueTestPrint(printer.id);
      },
      onError: friendlyError,
    );
    if (!ok) return;
    final running = ref.read(printAgentProvider).running;
    ref.invalidate(printersProvider);
    if (running) unawaited(ref.read(printAgentProvider.notifier).pollNow());
    if (!context.mounted) return;
    showToast(context, testQueuedText(running: running));
  }
}

/// What to tell the person after a test page was queued.
String testQueuedText({required bool running}) {
  if (running) return 'Test page queued. This device prints it within a few seconds.';
  if (!printAgentSupported) {
    return 'Test page queued. A browser cannot print it. It prints when the app is open on a device that has This device prints turned on.';
  }
  return 'Test page queued. Turn on This device prints for this branch, or open the app on another device that has it on.';
}

/// The switch that makes this device print for the branch, and its state.
class _DeviceCard extends ConsumerWidget {
  const _DeviceCard({required this.branchId});

  final String branchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!printAgentSupported) {
      return const FormSection(
        title: 'This device',
        children: [
          PrintNotice(printAgentWebNote, warning: true, icon: Icons.language_rounded),
        ],
      );
    }
    final saved = ref.watch(printSwitchProvider);
    final status = ref.watch(printAgentProvider);
    final on = saved.isOn(branchId);
    final String pill;
    final PillTone tone;
    if (!on) {
      pill = 'Off';
      tone = PillTone.neutral;
    } else if (!status.running) {
      pill = 'Starting';
      tone = PillTone.info;
    } else if (status.offline) {
      pill = 'Offline';
      tone = PillTone.danger;
    } else {
      pill = 'Running';
      tone = PillTone.success;
    }
    return FormSection(
      title: 'This device',
      gap: Sp.md,
      children: [
        SwitchRow(
          title: 'This device prints for this branch',
          subtitle: printAgentDeviceNote,
          value: on,
          onChanged: saved.loaded ? (value) => ref.read(printSwitchProvider.notifier).setOn(branchId, value) : null,
        ),
        if (on)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StatusPill(pill, tone: tone),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(
                  printAgentStatusText(status, DateTime.now()),
                  style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// What each connection can and cannot do in this version, said plainly.
class _LimitsCard extends StatelessWidget {
  const _LimitsCard();

  IconData _icon(String connection) {
    switch (connection) {
      case 'network':
        return Icons.wifi_rounded;
      case 'bluetooth':
        return Icons.bluetooth_rounded;
      case 'usb':
        return Icons.usb_rounded;
    }
    return Icons.language_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return ListGroup(
      title: 'How each connection works',
      children: [
        for (final connection in printerConnections)
          ListRow(
            leading: IconBadge(_icon(connection)),
            title: connectionLabel(connection),
            subtitle: connectionNote(connection),
          ),
      ],
    );
  }
}
