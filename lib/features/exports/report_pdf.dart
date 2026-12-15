import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'report_pdf_render.dart';

/// Puts the finished report pictures on PDF pages, one picture to a page. The pictures come from
/// `report_pdf_render.dart`, so Bangla text is correct; this file only places them.

PdfPageFormat reportPageFormat(RenderedReport report) =>
    PdfPageFormat(report.pageWidth, report.pageHeight, marginAll: 0);

Future<Uint8List> buildReportPdf(RenderedReport report, {String title = 'Report'}) async {
  final document = pw.Document(title: title, author: 'EZ Menu', creator: 'EZ Menu');
  final format = reportPageFormat(report);
  for (final png in report.pages) {
    final image = pw.MemoryImage(png);
    document.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (context) => pw.Image(image, fit: pw.BoxFit.fill),
      ),
    );
  }
  return document.save();
}

/// Opens the system print dialog (or the browser print preview on the web).
Future<void> printReportPdf(Uint8List pdf, {required RenderedReport report, String name = 'Report'}) async {
  await Printing.layoutPdf(
    name: name,
    format: reportPageFormat(report),
    onLayout: (format) async => pdf,
  );
}
