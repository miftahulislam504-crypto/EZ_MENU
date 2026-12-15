import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import '../menu/import_export_state.dart' show checkImportFile, decodeImportBytes, importFileExtensions;
import '../segments/segment_widgets.dart' show SegmentNote;
import 'integration_models.dart';
import 'integration_repository.dart';
import 'integrations_logic.dart';

/// Which dish is which product in the other system. A dish links to one product and a product to
/// one dish, so nothing is entered twice.
class IntegrationProductsScreen extends ConsumerStatefulWidget {
  const IntegrationProductsScreen({super.key, required this.connectionId, required this.connectionName});

  final String connectionId;
  final String connectionName;

  @override
  ConsumerState<IntegrationProductsScreen> createState() => _IntegrationProductsScreenState();
}

/// What the edit sheet returns: a link to save, or a request to remove the link.
class _LinkResult {
  const _LinkResult.save(this.productId, this.sku) : remove = false;
  const _LinkResult.remove()
      : productId = null,
        sku = null,
        remove = true;

  final String? productId;
  final String? sku;
  final bool remove;
}

class _IntegrationProductsScreenState extends ConsumerState<IntegrationProductsScreen> {
  static const int _pageSize = 50;

  final _search = TextEditingController();
  Timer? _debounce;
  String _filter = 'all';
  final List<ItemMapRow> _rows = [];
  int _total = 0;
  int _mapped = 0;
  int _unmapped = 0;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() => _load(reset: true));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  IntegrationRepository get _repo => ref.read(integrationRepositoryProvider);

  Future<void> _load({required bool reset}) async {
    final ticket = ++_request;
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final page = await _repo.listItemMap(
        widget.connectionId,
        search: _search.text,
        filter: _filter,
        limit: _pageSize,
        offset: reset ? 0 : _rows.length,
      );
      if (!mounted || ticket != _request) return;
      setState(() {
        if (reset) _rows.clear();
        _rows.addAll(page.items);
        _total = page.total;
        _mapped = page.mapped;
        _unmapped = page.unmapped;
        _loading = false;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || ticket != _request) return;
      setState(() {
        _error = error;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _load(reset: true));
  }

  // ---- edit one link ----

  Future<void> _edit(ItemMapRow row) async {
    final result = await showAppSheet<_LinkResult>(
      context,
      title: row.name,
      builder: (sheetContext) => _EditLinkForm(row: row),
    );
    if (result == null || !mounted) return;
    final ok = await runWithToast(
      context,
      () => result.remove
          ? _repo.deleteItemMap(widget.connectionId, row.itemId)
          : _repo.saveItemMap(widget.connectionId, row.itemId, result.productId ?? '', result.sku),
      onError: friendlyError,
      successMessage: result.remove ? 'Link removed' : 'Dish linked',
    );
    if (ok && mounted) await _load(reset: true);
  }

  // ---- files ----

  Future<void> _saveText(String name, String text, String done) async {
    await runWithToast(
      context,
      () async {
        await FileSaver.instance.saveFile(
          name: name,
          bytes: Uint8List.fromList(utf8.encode(text)),
          ext: 'csv',
          mimeType: MimeType.csv,
        );
      },
      onError: friendlyError,
      successMessage: done,
    );
  }

  Future<void> _downloadTemplate() => _saveText(mappingTemplateName, buildMappingTemplate(), 'Template saved');

  Future<void> _exportMapping() async {
    final all = <ItemMapRow>[];
    final ok = await runWithToast(
      context,
      () async {
        var offset = 0;
        while (true) {
          final page = await _repo.listItemMap(widget.connectionId, filter: 'all', limit: 200, offset: offset);
          all.addAll(page.items);
          offset += page.items.length;
          if (page.items.isEmpty || offset >= page.total) break;
        }
      },
      onError: friendlyError,
    );
    if (!ok || !mounted) return;
    await _saveText(mappingExportName(widget.connectionName, DateTime.now()), buildMappingExport(all), 'Mapping saved');
  }

  Future<void> _importFile() async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: importFileExtensions,
        withData: true,
      );
    } catch (error) {
      if (mounted) showToast(context, friendlyError(error), isError: true);
      return;
    }
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.first;
    final problem = checkImportFile(name: file.name, size: file.size);
    if (problem != null) {
      showToast(context, problem, isError: true);
      return;
    }
    final bytes = file.bytes;
    if (bytes == null) {
      showToast(context, 'The file could not be read. Try choosing it again.', isError: true);
      return;
    }
    final parse = parseMappingCsv(decodeImportBytes(bytes).text);
    if (!mounted) return;
    final overwrite = await showAppSheet<bool>(
      context,
      title: 'Import ${file.name}',
      builder: (sheetContext) => _ImportPreview(parse: parse),
    );
    if (overwrite == null || !mounted) return;
    await _runImport(parse.rows, overwrite: overwrite);
  }

  Future<void> _runImport(List<MappingRow> rows, {required bool overwrite}) async {
    final progress = ValueNotifier<int>(0);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('Importing'),
            content: ValueListenableBuilder<int>(
              valueListenable: progress,
              builder: (context, done, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(value: rows.isEmpty ? null : done / rows.length),
                  const SizedBox(height: Sp.md),
                  Text(importProgressText(done, rows.length)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    ImportReport? report;
    Object? failure;
    try {
      report = await _repo.importAll(
        widget.connectionId,
        rows,
        overwrite: overwrite,
        onProgress: (done, total) => progress.value = done,
      );
    } catch (error) {
      failure = error;
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    if (failure != null) {
      showToast(context, friendlyError(failure), isError: true);
      await _load(reset: true);
      return;
    }
    final done = report;
    if (done != null) {
      await showAppSheet<void>(
        context,
        title: 'Import finished',
        builder: (sheetContext) => _ImportResult(report: done),
      );
    }
    if (mounted) await _load(reset: true);
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppPage(
      title: 'Dish mapping',
      subtitle: widget.connectionName,
      actions: [
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: (value) {
            switch (value) {
              case 'import':
                _importFile();
              case 'template':
                _downloadTemplate();
              case 'export':
                _exportMapping();
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'import', child: Text('Import from a file')),
            PopupMenuItem(value: 'template', child: Text('Download the template')),
            PopupMenuItem(value: 'export', child: Text('Export the current mapping')),
          ],
        ),
      ],
      onRefresh: () => _load(reset: true),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SegmentNote(
            'Link each dish to its product in the other system. Orders then carry the product id, so nothing is created twice there.',
            icon: Icons.link_rounded,
          ),
          const SizedBox(height: Sp.md),
          Text(mappingProgressText(_mapped, _mapped + _unmapped), style: context.textStyles.titleSmall),
          const SizedBox(height: Sp.xs),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              minHeight: 6,
              value: (_mapped + _unmapped) == 0 ? 0 : _mapped / (_mapped + _unmapped),
              backgroundColor: palette.line,
            ),
          ),
          const SizedBox(height: Sp.lg),
          AppTextField(
            label: 'Search',
            controller: _search,
            hint: 'Dish name, SKU or product id',
            prefixIcon: Icons.search_rounded,
            onChanged: _onSearchChanged,
          ),
          const SizedBox(height: Sp.md),
          SegmentedChoice<String>(
            value: _filter,
            onChanged: (v) {
              setState(() => _filter = v);
              _load(reset: true);
            },
            options: [for (final f in mapFilters) ChoiceOption<String>(value: f.$1, label: f.$2)],
          ),
          const SizedBox(height: Sp.lg),
          if (_loading)
            const SkeletonList(rows: 6)
          else if (_error != null)
            ErrorState(message: friendlyError(_error), onRetry: () => _load(reset: true))
          else if (_rows.isEmpty)
            EmptyState(
              icon: Icons.restaurant_menu_rounded,
              title: _search.text.trim().isEmpty && _filter == 'all' ? 'No dishes yet' : 'No dishes match',
              message: _search.text.trim().isEmpty && _filter == 'all'
                  ? 'Add dishes to your menu first, then link them here.'
                  : 'Try another search or show all dishes.',
            )
          else ...[
            ListGroup(
              children: [
                for (final r in _rows)
                  ListRow(
                    leading: IconBadge(r.mapped ? Icons.link_rounded : Icons.link_off_rounded),
                    title: r.name,
                    subtitle: itemMapSubtitle(r),
                    trailing: StatusPill(r.mapped ? 'Linked' : 'Not linked', tone: r.mapped ? PillTone.success : PillTone.neutral),
                    onTap: () => _edit(r),
                  ),
              ],
            ),
            if (_rows.length < _total)
              Center(
                child: AppButton(
                  label: 'Show more',
                  kind: AppButtonKind.secondary,
                  loading: _loadingMore,
                  onPressed: () => _load(reset: false),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sheets
// ---------------------------------------------------------------------------

class _EditLinkForm extends StatefulWidget {
  const _EditLinkForm({required this.row});

  final ItemMapRow row;

  @override
  State<_EditLinkForm> createState() => _EditLinkFormState();
}

class _EditLinkFormState extends State<_EditLinkForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _product;
  late final TextEditingController _sku;

  @override
  void initState() {
    super.initState();
    _product = TextEditingController(text: widget.row.externalProductId ?? '');
    _sku = TextEditingController(text: widget.row.externalSku ?? '');
  }

  @override
  void dispose() {
    _product.dispose();
    _sku.dispose();
    super.dispose();
  }

  void _save() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(_LinkResult.save(_product.text.trim(), _sku.text.trim().isEmpty ? null : _sku.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              r.sku == null ? 'This dish has no SKU in EZ Menu.' : 'Your SKU: ${r.sku}',
              style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
            ),
            const SizedBox(height: Sp.lg),
            AppTextField(
              label: 'Product id in the other system',
              controller: _product,
              maxLength: 120,
              autofocus: !r.mapped,
              validator: (v) => validateExternalId(v),
            ),
            const SizedBox(height: Sp.md),
            AppTextField(
              label: 'SKU in the other system',
              controller: _sku,
              maxLength: 120,
              optional: true,
              validator: (v) => (v ?? '').trim().length > 120 ? 'Use up to 120 characters.' : null,
            ),
            const SizedBox(height: Sp.xl),
            AppButton(label: r.mapped ? 'Save link' : 'Link dish', expand: true, onPressed: _save),
            if (r.mapped) ...[
              const SizedBox(height: Sp.sm),
              AppButton(
                label: 'Remove link',
                expand: true,
                kind: AppButtonKind.text,
                onPressed: () => Navigator.of(context).pop(const _LinkResult.remove()),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What the file holds, and the choice to replace links that differ. Pops the overwrite choice.
class _ImportPreview extends StatefulWidget {
  const _ImportPreview({required this.parse});

  final MappingParse parse;

  @override
  State<_ImportPreview> createState() => _ImportPreviewState();
}

class _ImportPreviewState extends State<_ImportPreview> {
  bool _overwrite = false;

  @override
  Widget build(BuildContext context) {
    final parse = widget.parse;
    if (parse.fatal != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(parse.fatal!, style: context.textStyles.bodyMedium),
            const SizedBox(height: Sp.xl),
            AppButton(label: 'Close', kind: AppButtonKind.secondary, expand: true, onPressed: () => Navigator.of(context).pop()),
          ],
        ),
      );
    }
    final shown = parse.problems.take(6).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${parse.rows.length} ${parse.rows.length == 1 ? 'row is' : 'rows are'} ready to import.',
            style: context.textStyles.titleSmall,
          ),
          if (parse.blank > 0) ...[
            const SizedBox(height: Sp.xs),
            Text(
              '${parse.blank} ${parse.blank == 1 ? 'line has' : 'lines have'} no product id and will be skipped.',
              style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted),
            ),
          ],
          if (parse.problems.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            Text(
              '${parse.problems.length} ${parse.problems.length == 1 ? 'line cannot' : 'lines cannot'} be imported:',
              style: context.textStyles.bodyMedium,
            ),
            const SizedBox(height: Sp.xs),
            for (final line in shown) Text(line, style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
            if (parse.problems.length > shown.length)
              Text('and ${parse.problems.length - shown.length} more.', style: context.textStyles.bodySmall?.copyWith(color: context.palette.muted)),
          ],
          const SizedBox(height: Sp.lg),
          SwitchRow(
            title: 'Replace links that differ',
            subtitle: 'Off: a dish that is already linked to another product is left alone and reported.',
            value: _overwrite,
            onChanged: (v) => setState(() => _overwrite = v),
          ),
          const SizedBox(height: Sp.xl),
          AppButton(
            label: 'Import ${parse.rows.length} ${parse.rows.length == 1 ? 'row' : 'rows'}',
            expand: true,
            onPressed: parse.usable ? () => Navigator.of(context).pop(_overwrite) : null,
          ),
        ],
      ),
    );
  }
}

class _ImportResult extends StatelessWidget {
  const _ImportResult({required this.report});

  final ImportReport report;

  @override
  Widget build(BuildContext context) {
    final muted = context.textStyles.bodySmall?.copyWith(color: context.palette.muted);
    List<Widget> block(String title, List<ImportProblem> items, int count) {
      if (count == 0) return const [];
      final shown = items.take(10).toList();
      return [
        const SizedBox(height: Sp.lg),
        Text(title, style: context.textStyles.titleSmall),
        const SizedBox(height: Sp.xs),
        for (final p in shown) Text('Row ${p.row}: ${p.reason}', style: muted),
        if (count > shown.length) Text('and ${count - shown.length} more.', style: muted),
      ];
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final line in importSummaryLines(report))
            Padding(padding: const EdgeInsets.only(bottom: Sp.xs), child: Text(line, style: context.textStyles.bodyMedium)),
          ...block('Rows that did not match a dish', report.unmatched, report.unmatchedCount),
          ...block('Rows left alone', report.conflicts, report.conflictCount),
          const SizedBox(height: Sp.xl),
          AppButton(label: 'Done', expand: true, onPressed: () => Navigator.of(context).pop()),
        ],
      ),
    );
  }
}
