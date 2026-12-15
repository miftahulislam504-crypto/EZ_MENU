import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'receipt_render.dart';

/// Puts a finished receipt picture on a PDF page: an 80 mm roll page as tall as
/// the receipt, or an A4 sheet with the receipt in a column at the top. The
/// picture is drawn by `receipt_render.dart` (so Bangla text is correct); this
/// file only places it.

const double _rollWidthMm = 80;
const double _a4ReceiptWidthMm = 110;

PdfPageFormat receiptPageFormat(RenderedReceipt receipt, ReceiptPaper paper) {
  switch (paper) {
    case ReceiptPaper.roll80:
      final width = _rollWidthMm * PdfPageFormat.mm;
      return PdfPageFormat(width, width * receipt.aspect, marginAll: 0);
    case ReceiptPaper.a4:
      return PdfPageFormat.a4;
  }
}

Future<Uint8List> buildReceiptPdf(
  RenderedReceipt receipt, {
  required ReceiptPaper paper,
  String title = 'Receipt',
}) async {
  final document = pw.Document(title: title, author: 'EZ Menu', creator: 'EZ Menu');
  final image = pw.MemoryImage(receipt.png);
  final format = receiptPageFormat(receipt, paper);

  switch (paper) {
    case ReceiptPaper.roll80:
      document.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.zero,
          build: (context) => pw.Image(image, fit: pw.BoxFit.fill),
        ),
      );
    case ReceiptPaper.a4:
      final margin = 15 * PdfPageFormat.mm;
      final boxWidth = _a4ReceiptWidthMm * PdfPageFormat.mm;
      final boxHeight = format.height - margin * 2;
      document.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.all(margin),
          build: (context) => pw.Align(
            alignment: pw.Alignment.topCenter,
            child: pw.SizedBox(
              width: boxWidth,
              height: boxHeight,
              child: pw.Align(
                alignment: pw.Alignment.topCenter,
                child: pw.Image(image, fit: pw.BoxFit.contain),
              ),
            ),
          ),
        ),
      );
  }
  return document.save();
}

/// Opens the system print dialog (or the browser print preview on the web).
Future<void> printReceiptPdf(
  Uint8List pdf, {
  required RenderedReceipt receipt,
  required ReceiptPaper paper,
  String name = 'Receipt',
}) async {
  await Printing.layoutPdf(
    name: name,
    format: receiptPageFormat(receipt, paper),
    onLayout: (format) async => pdf,
  );
}

/// Opens the share sheet with the PDF attached.
Future<void> shareReceiptPdf(Uint8List pdf, String fileName) async {
  await Printing.sharePdf(bytes: pdf, filename: '$fileName.pdf');
}
