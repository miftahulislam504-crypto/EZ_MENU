import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import 'printing_logic.dart';
import 'printing_models.dart';
import 'printing_providers.dart';
import 'printing_repository.dart';
import 'printing_widgets.dart';

/// Lets staff send the kitchen ticket or the receipt of an order to one of the
/// printers of the branch. [kind] is `kitchen_ticket` or `receipt`.
Future<void> showPrintOnPrinterSheet(
  BuildContext context,
  WidgetRef ref, {
  required String orderId,
  required String branchId,
  required String kind,
}) {
  return showAppSheet<void>(
    context,
    title: kind == 'receipt' ? 'Print receipt' : 'Print kitchen ticket',
    builder: (sheetContext) => _PrintOnPrinterBody(orderId: orderId, branchId: branchId, kind: kind),
  );
}

class _PrintOnPrinterBody extends ConsumerWidget {
  const _PrintOnPrinterBody({required this.orderId, required this.branchId, required this.kind});

  final String orderId;
  final String branchId;
  final String kind;

  bool _fits(Printer p) =>
      kind == 'receipt' ? p.kind == 'receipt' : (p.kind == 'kitchen' || p.kind == 'bar');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(printersProvider);
    return AsyncValueView<PrintersView?>(
      value: async,
      onRetry: () => ref.refresh(printersProvider.future),
      loading: const SkeletonList(rows: 3),
      data: (view) {
        final printers = [...?view?.printers.where((p) => p.isActive)]
          ..sort((a, b) => (_fits(b) ? 1 : 0).compareTo(_fits(a) ? 1 : 0));
        if (printers.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(Sp.lg),
            child: EmptyState(
              icon: Icons.print_disabled_outlined,
              title: 'No printer is turned on',
              message: 'Add a printer in More, then Printers, or use the print button of your browser.',
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.lg),
          child: ListGroup(
            children: [
              for (final printer in printers)
                ListRow(
                  leading: IconBadge(printerKindIcon(printer.kind)),
                  title: printer.name,
                  subtitle: [
                    printerSummary(printer),
                    if (!connectionSendsFromApp(printer.connection)) connectionNote(printer.connection),
                  ].join('. '),
                  trailing: _fits(printer) ? const StatusPill('Suggested', tone: PillTone.success) : null,
                  onTap: () async {
                    final ok = await runWithToast(
                      context,
                      () => ref.read(printingRepositoryProvider).enqueuePrint(orderId, printer.id, kind),
                      onError: friendlyError,
                      successMessage: 'Sent to ${printer.name}.',
                    );
                    if (ok && context.mounted) Navigator.of(context).pop();
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}
