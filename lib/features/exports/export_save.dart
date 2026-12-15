import 'package:file_saver/file_saver.dart';
import 'package:flutter/widgets.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';
import 'export_datasets.dart';
import 'export_service.dart';
import 'report_pdf.dart';

/// Saves the file to the device (a download on the web) and says so.
Future<bool> saveExportFile(BuildContext context, ExportResult result) {
  return runWithToast(
    context,
    () async {
      switch (result.format) {
        case ExportFormat.csv:
          await FileSaver.instance.saveFile(name: result.baseName, bytes: result.bytes, ext: 'csv', mimeType: MimeType.csv);
        case ExportFormat.pdf:
          await FileSaver.instance.saveFile(name: result.baseName, bytes: result.bytes, ext: 'pdf', mimeType: MimeType.pdf);
        case ExportFormat.xlsx:
          await FileSaver.instance.saveFile(
            name: result.baseName,
            bytes: result.bytes,
            ext: 'xlsx',
            mimeType: MimeType.custom,
            customMimeType: ExportFormat.xlsx.mimeType,
          );
      }
    },
    onError: friendlyError,
    successMessage: '${result.format.label} file saved.',
  );
}

/// Opens the share sheet with the file attached.
Future<void> shareExportFile(BuildContext context, ExportResult result) async {
  try {
    await Share.shareXFiles(
      [XFile.fromData(result.bytes, mimeType: result.format.mimeType, name: result.fileName)],
      subject: result.baseName,
      fileNameOverrides: [result.fileName],
    );
  } catch (_) {
    if (context.mounted) {
      showToast(context, 'Sharing is not available here. Use Save instead.', isError: true);
    }
  }
}

/// Opens the print dialog for a PDF export.
Future<void> printExportPdf(BuildContext context, ExportResult result) async {
  final rendered = result.rendered;
  if (rendered == null) return;
  try {
    await printReportPdf(result.bytes, report: rendered, name: result.baseName);
  } catch (_) {
    if (context.mounted) {
      showToast(context, 'Printing is not available here. Save the PDF and print it from there.', isError: true);
    }
  }
}
