import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import 'print_agent.dart';
import 'printing_logic.dart';
import 'printing_models.dart';
import 'printing_providers.dart';
import 'printing_repository.dart';
import 'printing_widgets.dart';

/// Adds a printer, or changes one: its name and type, how it is reached, the
/// paper and how the ticket is drawn, the station it prints for and which order
/// events print by themselves. [printerId] null adds a printer.
class PrinterEditScreen extends ConsumerWidget {
  const PrinterEditScreen({super.key, this.printerId});

  final String? printerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = printerId == null ? 'Add printer' : 'Edit printer';
    if (!ref.watch(accessProfileProvider).has(Perm.operationsManage)) {
      return AppPage(
        title: title,
        body: const EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot change printers',
          message: 'Ask the owner or a manager to set up printers.',
        ),
      );
    }
    final branch = ref.watch(selectedBranchProvider);
    final async = ref.watch(printersProvider);
    return async.when(
      skipLoadingOnReload: true,
      data: (view) {
        if (branch == null || view == null) {
          return AppPage(
            title: title,
            body: const EmptyState(
              icon: Icons.storefront_outlined,
              title: 'No branch to show',
              message: 'Printers belong to a branch.',
            ),
          );
        }
        Printer? existing;
        if (printerId != null) {
          for (final p in view.printers) {
            if (p.id == printerId) existing = p;
          }
          if (existing == null) {
            return AppPage(
              title: title,
              body: const ErrorState(
                title: 'Printer not found',
                message: 'It may have been deleted. Go back to the list of printers.',
              ),
            );
          }
        }
        return _PrinterForm(
          key: ValueKey(printerId ?? 'new'),
          title: title,
          branchId: branch.id,
          stations: view.stations,
          existing: existing,
        );
      },
      loading: () => AppPage(title: title, body: const SkeletonList(rows: 6)),
      error: (error, _) => AppPage(
        title: title,
        body: ErrorState(message: friendlyError(error), onRetry: () => ref.invalidate(printersProvider)),
      ),
    );
  }
}

class _PrinterForm extends ConsumerStatefulWidget {
  const _PrinterForm({
    super.key,
    required this.title,
    required this.branchId,
    required this.stations,
    required this.existing,
  });

  final String title;
  final String branchId;
  final List<PrinterStation> stations;
  final Printer? existing;

  @override
  ConsumerState<_PrinterForm> createState() => _PrinterFormState();
}

class _PrinterFormState extends ConsumerState<_PrinterForm> {
  late PrinterDraft _d = widget.existing == null ? const PrinterDraft() : PrinterDraft.from(widget.existing!);
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  bool _saving = false;
  bool _checking = false;
  ({bool ok, String message})? _check;
  String? _error;

  String? _problem(String key) => _d.validate()[key];

  Future<void> _save() async {
    final inline = _formKey.currentState?.validate() ?? true;
    final problems = _d.validate();
    if (!inline || problems.isNotEmpty) {
      setState(() => _error = problems.isEmpty ? 'Check the highlighted fields.' : problems.values.first);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(printingRepositoryProvider).savePrinter(widget.branchId, _d);
      ref.invalidate(printersProvider);
      if (!mounted) return;
      showToast(context, 'Printer saved.');
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _delete() async {
    final printer = widget.existing;
    if (printer == null) return;
    final go = await confirmAction(
      context,
      title: 'Delete ${printer.name}?',
      message: 'Its print queue and print history are deleted too. Past orders are not changed.',
      confirmLabel: 'Delete printer',
      destructive: true,
    );
    if (!go || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(printingRepositoryProvider).deletePrinter(printer.id);
      ref.invalidate(printersProvider);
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

  Future<void> _test() async {
    final problems = _d.validate();
    if (problems.containsKey('host') || problems.containsKey('port')) {
      _formKey.currentState?.validate();
      return;
    }
    setState(() {
      _checking = true;
      _check = null;
    });
    final result = await checkPrinterFromThisDevice(
      ref,
      host: _d.host.trim(),
      port: _d.portNumber ?? 9100,
      printerId: widget.existing?.id,
    );
    if (!mounted) return;
    setState(() {
      _checking = false;
      _check = result;
    });
  }

  void _toggleEvent(String event, bool on) {
    final next = <String>[for (final e in _d.effectiveEvents) if (e != event) e];
    if (on) next.add(event);
    setState(() => _d = _d.copyWith(autoEvents: next));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final connection = _d.connection;
    final isReceipt = _d.kind == 'receipt';
    final events = eventsForKind(_d.kind);
    final active = _d.effectiveEvents;
    return AppPage(
      title: widget.title,
      subtitle: widget.existing == null ? 'Set up a printer for this branch' : widget.existing!.name,
      bottomBar: StickyActionBar(
        child: AppButton(
          label: widget.existing == null ? 'Add printer' : 'Save printer',
          icon: Icons.check_rounded,
          expand: true,
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ),
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FormSection(
              title: 'Printer',
              children: [
                AppTextField(
                  label: 'Name',
                  hint: 'Kitchen counter',
                  initialValue: _d.name,
                  textCapitalization: TextCapitalization.sentences,
                  validator: (_) => _problem('name'),
                  onChanged: (value) => _d = _d.copyWith(name: value),
                ),
                SelectField<String>(
                  label: 'Type',
                  value: _d.kind,
                  options: [
                    for (final kind in printerKinds)
                      SelectOption<String>(
                        value: kind,
                        label: printerKindLabel(kind),
                        subtitle: printerKindHint(kind),
                        icon: printerKindIcon(kind),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _d = value == 'receipt' ? _d.copyWith(kind: value, stationId: null) : _d.copyWith(kind: value);
                    });
                  },
                ),
                SwitchRow(
                  title: 'Printer is on',
                  subtitle: 'A printer that is off gets no jobs.',
                  value: _d.isActive,
                  onChanged: (value) => setState(() => _d = _d.copyWith(isActive: value)),
                ),
              ],
            ),
            const SizedBox(height: Sp.lg),
            FormSection(
              title: 'Connection',
              children: [
                SegmentedChoice<String>(
                  label: 'How the printer is reached',
                  value: connection,
                  options: [
                    for (final c in printerConnections)
                      ChoiceOption<String>(value: c, label: connectionShortLabel(c)),
                  ],
                  onChanged: (value) => setState(() {
                    _d = _d.copyWith(connection: value);
                    _check = null;
                  }),
                ),
                PrintNotice(
                  connectionNote(connection),
                  warning: connection != 'network',
                  icon: Icons.info_outline_rounded,
                ),
                if (connection == 'network') ...[
                  AppTextField(
                    label: 'Printer address',
                    hint: '192.168.1.50',
                    helper: 'The address of the printer on your network, without http:// and without the port.',
                    initialValue: _d.host,
                    keyboardType: TextInputType.url,
                    validator: (_) => _problem('host'),
                    onChanged: (value) {
                      _d = _d.copyWith(host: value);
                      if (_check != null) setState(() => _check = null);
                    },
                  ),
                  AppTextField(
                    label: 'Port',
                    hint: '9100',
                    helper: 'Most receipt printers use 9100.',
                    initialValue: _d.port,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    validator: (_) => _problem('port'),
                    onChanged: (value) {
                      _d = _d.copyWith(port: value);
                      if (_check != null) setState(() => _check = null);
                    },
                  ),
                  if (!printAgentSupported)
                    const PrintNotice(browserCannotSendMessage, warning: true, icon: Icons.language_rounded)
                  else ...[
                    AppButton(
                      label: 'Test connection',
                      icon: Icons.wifi_tethering_rounded,
                      kind: AppButtonKind.tonal,
                      expand: true,
                      loading: _checking,
                      onPressed: _checking ? null : _test,
                    ),
                    if (_check != null)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          StatusPill(
                            _check!.ok ? 'Reachable' : 'Not reachable',
                            tone: _check!.ok ? PillTone.success : PillTone.danger,
                          ),
                          const SizedBox(width: Sp.sm),
                          Expanded(child: Text(_check!.message, style: context.textStyles.bodySmall)),
                        ],
                      ),
                  ],
                ],
                if (connection == 'bluetooth')
                  AppTextField(
                    label: 'Bluetooth address',
                    hint: '00:11:22:AA:BB:CC',
                    helper: 'Six pairs of letters and numbers, as shown in the Bluetooth settings of the device.',
                    initialValue: _d.btAddress,
                    textCapitalization: TextCapitalization.characters,
                    validator: (_) => _problem('bt_address'),
                    onChanged: (value) => _d = _d.copyWith(btAddress: value),
                  ),
              ],
            ),
            const SizedBox(height: Sp.lg),
            FormSection(
              title: 'Paper and output',
              children: [
                SegmentedChoice<int>(
                  label: 'Paper width',
                  value: _d.paperWidthMm,
                  options: const [
                    ChoiceOption<int>(value: 58, label: '58 mm'),
                    ChoiceOption<int>(value: 80, label: '80 mm'),
                  ],
                  onChanged: (value) => setState(() => _d = _d.copyWith(paperWidthMm: value)),
                ),
                SegmentedChoice<String>(
                  label: 'How the ticket is drawn',
                  value: _d.renderMode,
                  options: const [
                    ChoiceOption<String>(value: 'image', label: 'Picture'),
                    ChoiceOption<String>(value: 'text', label: 'Plain text'),
                  ],
                  onChanged: (value) => setState(() => _d = _d.copyWith(renderMode: value)),
                ),
                Text(
                  _d.renderMode == 'image'
                      ? 'Prints the ticket as a picture, so Bangla letters print correctly. A little slower than plain text.'
                      : 'Faster and uses the font of the printer. Bangla letters and symbols that font does not have are replaced.',
                  style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                ),
                SelectField<int>(
                  label: 'Copies',
                  value: _d.copies,
                  options: [
                    for (var n = 1; n <= 5; n++)
                      SelectOption<int>(value: n, label: n == 1 ? '1 copy' : '$n copies'),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _d = _d.copyWith(copies: value));
                  },
                ),
                SwitchRow(
                  title: 'Cut the paper after printing',
                  value: _d.cutPaper,
                  onChanged: (value) => setState(() => _d = _d.copyWith(cutPaper: value)),
                ),
                SwitchRow(
                  title: 'Open the cash drawer',
                  subtitle: 'Sends the drawer signal before printing. Use it on the printer the drawer is plugged into.',
                  value: _d.openDrawer,
                  onChanged: (value) => setState(() => _d = _d.copyWith(openDrawer: value)),
                ),
              ],
            ),
            const SizedBox(height: Sp.lg),
            FormSection(
              title: 'What prints here',
              subtitle: connection == 'browser'
                  ? null
                  : 'Choose when this printer prints without anyone pressing a button.',
              children: [
                if (!isReceipt) ...[
                  SelectField<String>(
                    label: 'Station',
                    hint: 'All stations',
                    optional: true,
                    value: _d.stationId,
                    options: [
                      for (final s in widget.stations)
                        SelectOption<String>(
                          value: s.id,
                          label: s.name,
                          subtitle: s.isActive ? null : 'Turned off',
                        ),
                    ],
                    onChanged: (value) => setState(() => _d = _d.copyWith(stationId: value)),
                  ),
                  Text(
                    'A station printer prints only the dishes of that station. Leave it empty to print every dish.',
                    style: context.textStyles.bodySmall?.copyWith(color: palette.muted),
                  ),
                ],
                if (connection == 'browser')
                  const PrintNotice(
                    'A browser printer prints through the print dialog, so nothing prints automatically.',
                    icon: Icons.info_outline_rounded,
                  )
                else
                  for (final event in events)
                    SwitchRow(
                      title: printEventLabel(event),
                      subtitle: printEventHint(event),
                      value: active.contains(event),
                      onChanged: (value) => _toggleEvent(event, value),
                    ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: Sp.md),
              Text(_error!, style: context.textStyles.bodyMedium?.copyWith(color: palette.danger)),
            ],
            if (widget.existing != null) ...[
              const SizedBox(height: Sp.lg),
              AppButton(
                label: 'Delete printer',
                kind: AppButtonKind.text,
                expand: true,
                onPressed: _saving ? null : _delete,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
