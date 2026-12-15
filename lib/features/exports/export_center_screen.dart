import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/access.dart';
import '../../core/session/session_providers.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../growth/growth_providers.dart';
import '../insights/widgets/insight_widgets.dart' show InsightNote;
import '../reports/reports_repository.dart' show reportFilterProvider;
import '../reports/widgets/report_parts.dart' show ReportFilterBar;
import 'export_datasets.dart';
import 'export_files.dart';
import 'export_progress.dart';
import 'export_save.dart';
import 'export_service.dart';
import 'export_table.dart' show groupedNumber;

IconData _datasetIcon(ExportDataset d) => switch (d) {
      ExportDataset.orders => Icons.receipt_long_outlined,
      ExportDataset.orderItems => Icons.list_alt_outlined,
      ExportDataset.tax => Icons.account_balance_outlined,
      ExportDataset.sales => Icons.payments_outlined,
      ExportDataset.dishes => Icons.restaurant_menu_rounded,
      ExportDataset.payments => Icons.credit_card_outlined,
      ExportDataset.customers => Icons.groups_outlined,
    };

/// One place to download the data: choose what, the period and branch, and a file type. Long ledgers
/// are read a page at a time with a progress bar and a Cancel button.
class ExportCenterScreen extends ConsumerStatefulWidget {
  const ExportCenterScreen({super.key});

  @override
  ConsumerState<ExportCenterScreen> createState() => _ExportCenterScreenState();
}

class _ExportCenterScreenState extends ConsumerState<ExportCenterScreen> {
  ExportDataset _dataset = ExportDataset.orders;
  ExportFormat _format = ExportFormat.xlsx;

  bool _running = false;
  double _fraction = 0;
  String _label = '';
  ExportCancelToken? _cancel;
  ExportResult? _result;
  String? _error;

  Future<void> _run() async {
    final businessId = ref.read(currentBusinessIdProvider);
    if (businessId == null) return;
    final filter = ref.read(reportFilterProvider);
    final period = filter.period;
    final branches = ref.read(accessibleBranchesProvider).valueOrNull ?? const [];
    var branchLabel = 'All branches';
    for (final b in branches) {
      if (b.id == filter.branchId) branchLabel = b.name;
    }
    final request = ExportRequest(
      dataset: _dataset,
      format: _format,
      from: period.from,
      to: period.to,
      branchId: filter.branchId,
      branchLabel: branchLabel,
      currency: ref.read(businessCurrencyProvider),
    );
    final cancel = ExportCancelToken();
    setState(() {
      _running = true;
      _fraction = 0;
      _label = 'Starting';
      _cancel = cancel;
      _error = null;
      _result = null;
    });
    try {
      final result = await ref.read(exportServiceProvider).run(
        businessId,
        request,
        cancel: cancel,
        onProgress: (fraction, label) {
          if (!mounted) return;
          setState(() {
            _fraction = fraction;
            _label = label;
          });
        },
      );
      if (mounted) setState(() => _result = result);
    } on ExportCancelled {
      if (mounted) showToast(context, 'Export cancelled.');
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _cancel = null;
        });
      }
    }
  }

  @override
  void dispose() {
    // Stop a download that is still running when the person leaves the screen.
    _cancel?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(accessProfileProvider);
    if (!access.has(Perm.reportsView)) {
      return const AppPage(
        title: 'Export centre',
        body: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: 'You cannot export reports',
          message: 'Ask the owner to give you the reports permission.',
        ),
      );
    }
    final palette = context.palette;
    final text = context.textStyles;

    return AppPage(
      title: 'Export centre',
      subtitle: 'Download your data as CSV, Excel or PDF',
      maxWidth: 1000,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ReportFilterBar(),
          const SizedBox(height: Sp.lg),
          ListGroup(
            title: 'What to export',
            children: [
              for (final d in ExportDataset.values)
                ListRow(
                  title: d.label,
                  subtitle: d.description,
                  leading: IconBadge(_datasetIcon(d)),
                  trailing: Icon(
                    d == _dataset ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    color: d == _dataset ? context.colors.primary : palette.muted,
                  ),
                  onTap: _running ? null : () => setState(() => _dataset = d),
                ),
            ],
          ),
          FormSection(
            title: 'File type',
            children: [
              SegmentedChoice<ExportFormat>(
                value: _format,
                onChanged: (v) {
                  if (!_running) setState(() => _format = v);
                },
                options: [for (final f in ExportFormat.values) ChoiceOption(value: f, label: f.label)],
              ),
              Text(_format.hint, style: text.bodySmall?.copyWith(color: palette.muted)),
              if (_dataset.paged)
                InsightNote(
                  'A long period can hold many rows. Up to ${groupedNumber(exportMaxRows, decimals: 0)} rows are included, and the file says if some are left out.',
                ),
            ],
          ),
          if (_running)
            _ProgressCard(
              fraction: _fraction,
              label: _label,
              onCancel: () => _cancel?.cancel(),
            )
          else
            AppButton(
              label: 'Create ${_format.label} file',
              icon: Icons.file_download_outlined,
              expand: true,
              onPressed: _run,
            ),
          if (_error != null) ...[
            const SizedBox(height: Sp.lg),
            Text(_error!, style: text.bodyMedium?.copyWith(color: palette.danger)),
          ],
          if (_result != null && !_running) ...[
            const SizedBox(height: Sp.lg),
            _ResultCard(result: _result!),
          ],
        ],
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.fraction, required this.label, required this.onCancel});

  final double fraction;
  final String label;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: 'Export progress',
            value: '${(fraction * 100).round()} percent',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: fraction.clamp(0.0, 1.0).toDouble(), minHeight: 8),
            ),
          ),
          const SizedBox(height: Sp.md),
          Text(label, style: text.bodyMedium),
          const SizedBox(height: Sp.md),
          Align(
            alignment: Alignment.centerRight,
            child: AppButton(label: 'Cancel', kind: AppButtonKind.secondary, onPressed: onCancel),
          ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.result});

  final ExportResult result;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = context.textStyles;
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        color: context.colors.surface,
        borderRadius: BorderRadius.circular(Rad.panel),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBadge(Icons.check_rounded, color: palette.success, background: palette.successSoft),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your file is ready', style: text.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      '${result.fileName}, ${groupedNumber(result.rows, decimals: 0)} rows, ${fileSizeText(result.bytes.length)}',
                      style: text.bodySmall?.copyWith(color: palette.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              AppButton(label: 'Save', icon: Icons.download_rounded, onPressed: () => saveExportFile(context, result)),
              AppButton(label: 'Share', icon: Icons.ios_share_rounded, kind: AppButtonKind.secondary, onPressed: () => shareExportFile(context, result)),
              if (result.format == ExportFormat.pdf && result.rendered != null)
                AppButton(label: 'Print', icon: Icons.print_outlined, kind: AppButtonKind.secondary, onPressed: () => printExportPdf(context, result)),
            ],
          ),
          for (final n in result.notes) ...[
            const SizedBox(height: Sp.sm),
            InsightNote(n),
          ],
        ],
      ),
    );
  }
}
