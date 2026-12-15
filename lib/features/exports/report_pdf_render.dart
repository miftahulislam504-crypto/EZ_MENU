import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/theme/app_colors.dart';
import 'export_progress.dart';
import 'export_table.dart';
import 'report_pdf_layout.dart';

/// Draws the pages of a report to PNG with `dart:ui`.
///
/// The text is drawn by the Flutter engine, which shapes Bangla correctly. The PDF library cannot, so
/// `report_pdf.dart` only places these pictures. This is the same approach as the receipt and QR sheets.

/// The finished pages. [pageWidth] and [pageHeight] are in points, the size of the PDF page.
class RenderedReport {
  const RenderedReport({
    required this.pages,
    required this.pageWidth,
    required this.pageHeight,
    required this.truncated,
    required this.rowsShown,
    required this.rowsTotal,
  });

  final List<Uint8List> pages;
  final double pageWidth;
  final double pageHeight;
  final bool truncated;
  final int rowsShown;
  final int rowsTotal;
}

const String _fontFamily = 'Anek Bangla';

/// Pixels per point. 2 gives about 144 dots per inch, sharp on paper and small enough for 80 pages.
const double _pixelsPerPoint = 2;

class _Fonts {
  final Map<String, TextStyle> _cache = {};

  TextStyle _make(double size, FontWeight weight, Color color, {FontStyle fontStyle = FontStyle.normal}) {
    final key = '$size/${weight.value}/${color.toARGB32()}/${fontStyle.index}';
    return _cache.putIfAbsent(
      key,
      () => GoogleFonts.getFont(
        _fontFamily,
        textStyle: TextStyle(
          fontSize: size,
          fontWeight: weight,
          color: color,
          fontStyle: fontStyle,
          height: _lineFor(size),
        ),
      ),
    );
  }

  /// The line height is set in points by the layout, so the style asks for the same.
  static double _lineFor(double size) {
    if (size >= PdfMetrics.titleSize) return 1.2;
    if (size >= PdfMetrics.headingSize) return 1.25;
    if (size >= PdfMetrics.subtitleSize) return 14 / size;
    if (size == PdfMetrics.noteSize) return PdfMetrics.noteLineHeight / size;
    return PdfMetrics.lineHeight / size;
  }

  /// The style used to measure and draw text of [size] in regular or bold.
  TextStyle measure(double size, bool bold) =>
      _make(size, bold ? FontWeight.w700 : FontWeight.w400, AppColors.ink);

  TextStyle get title => _make(PdfMetrics.titleSize, FontWeight.w800, AppColors.leafDeep);
  TextStyle get subtitle => _make(PdfMetrics.subtitleSize, FontWeight.w500, AppColors.muted);
  TextStyle get heading => _make(PdfMetrics.headingSize, FontWeight.w700, AppColors.leafDeep);
  TextStyle get continued => _make(PdfMetrics.noteSize, FontWeight.w700, AppColors.muted);
  TextStyle get note => _make(PdfMetrics.noteSize, FontWeight.w400, AppColors.muted, fontStyle: FontStyle.italic);
  TextStyle get header => _make(PdfMetrics.headerSize, FontWeight.w700, AppColors.leafDeep);
  TextStyle get body => _make(PdfMetrics.bodySize, FontWeight.w400, AppColors.ink);
  TextStyle get bodyBold => _make(PdfMetrics.bodySize, FontWeight.w700, AppColors.ink);
  TextStyle get footer => _make(8, FontWeight.w500, AppColors.muted, fontStyle: FontStyle.normal);
}

double _paintText(
  ui.Canvas canvas,
  String text,
  TextStyle style, {
  required double x,
  required double y,
  required double width,
  TextAlign align = TextAlign.left,
  int maxLines = 1,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textAlign: align,
    textDirection: TextDirection.ltr,
    maxLines: maxLines,
    ellipsis: '...',
  )..layout(minWidth: width, maxWidth: width);
  painter.paint(canvas, Offset(x, y));
  final height = painter.height;
  painter.dispose();
  return height;
}

/// Counts the lines [text] needs at [width] with the real font.
LineCounter _lineCounter(_Fonts fonts) {
  return (String text, double width, double fontSize, bool bold) {
    if (text.isEmpty) return 1;
    final painter = TextPainter(
      text: TextSpan(text: text, style: fonts.measure(fontSize, bold)),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width < 1 ? 1 : width);
    final count = painter.computeLineMetrics().length;
    painter.dispose();
    return count < 1 ? 1 : count;
  };
}

Future<Uint8List> _finish(ui.PictureRecorder recorder, int width, int height) async {
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('The page could not be encoded.');
    return bytes.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

// ---- one page --------------------------------------------------------------------------------

void _paintPage(
  ui.Canvas canvas,
  PdfPage page, {
  required _Fonts fonts,
  required PdfPageSpec spec,
  required String bookTitle,
  required String generatedText,
  required int number,
  required int count,
  String? truncatedNote,
}) {
  canvas.drawRect(Rect.fromLTWH(0, 0, spec.width, spec.height), Paint()..color = const Color(0xFFFFFFFF));
  // A thin leaf band across the top edge.
  canvas.drawRect(Rect.fromLTWH(0, 0, spec.width, 5), Paint()..color = AppColors.leaf);

  for (final placed in page.blocks) {
    _paintBlock(canvas, placed.block, placed.y, fonts: fonts, spec: spec);
  }

  // Footer
  final lineY = spec.height - spec.margin - spec.footerHeight + 8;
  canvas.drawLine(
    Offset(spec.margin, lineY),
    Offset(spec.width - spec.margin, lineY),
    Paint()
      ..color = AppColors.line
      ..strokeWidth = 0.8,
  );
  final textY = lineY + 6;
  final third = spec.contentWidth / 3;
  _paintText(canvas, bookTitle, fonts.footer, x: spec.margin, y: textY, width: third * 1.4);
  if (generatedText.isNotEmpty) {
    _paintText(
      canvas,
      generatedText,
      fonts.footer,
      x: spec.margin + third * 1.4,
      y: textY,
      width: third * 0.8,
      align: TextAlign.center,
    );
  }
  _paintText(
    canvas,
    'Page $number of $count',
    fonts.footer,
    x: spec.margin + third * 2.2,
    y: textY,
    width: third * 0.8,
    align: TextAlign.right,
  );
  if (truncatedNote != null && number == count) {
    _paintText(
      canvas,
      truncatedNote,
      fonts.footer.copyWith(color: AppColors.chiliDeep, fontWeight: FontWeight.w700),
      x: spec.margin,
      y: textY - 16,
      width: spec.contentWidth,
    );
  }
}

void _paintBlock(
  ui.Canvas canvas,
  PdfBlock block,
  double y, {
  required _Fonts fonts,
  required PdfPageSpec spec,
}) {
  final left = spec.margin;
  final width = spec.contentWidth;
  switch (block.kind) {
    case PdfBlockKind.title:
      final panel = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, y, width, block.height - 6),
        const Radius.circular(12),
      );
      canvas.drawRRect(
        panel,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(left, y),
            Offset(left + width, y + block.height),
            const [Color(0xFFE2F0E8), Color(0xFFF7FAF6)],
          ),
      );
      canvas.drawRRect(
        panel,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = const Color(0xFFFFFFFF),
      );
      canvas.drawRRect(
        panel.deflate(0.4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = AppColors.line,
      );
      _paintText(canvas, block.text, fonts.title, x: left + 16, y: y + 10, width: width - 32);
      final detail = block.detail;
      if (detail != null) {
        _paintText(
          canvas,
          detail,
          fonts.subtitle,
          x: left + 16,
          y: y + 10 + 25,
          width: width - 32,
          maxLines: 3,
        );
      }
    case PdfBlockKind.note:
      _paintText(canvas, block.text, fonts.note, x: left, y: y + 1, width: width, maxLines: 4);
    case PdfBlockKind.heading:
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, y + 4, 3.5, 15), const Radius.circular(2)),
        Paint()..color = AppColors.leaf,
      );
      _paintText(canvas, block.text, fonts.heading, x: left + 11, y: y + 2, width: width - 11);
    case PdfBlockKind.continued:
      _paintText(canvas, block.text, fonts.continued, x: left, y: y + 3, width: width);
    case PdfBlockKind.header:
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(left, y, width, block.height),
          topLeft: const Radius.circular(6),
          topRight: const Radius.circular(6),
        ),
        Paint()..color = AppColors.leafSoft,
      );
      canvas.drawLine(
        Offset(left, y + block.height),
        Offset(left + width, y + block.height),
        Paint()
          ..color = AppColors.lineStrong
          ..strokeWidth = 0.9,
      );
      _paintCells(canvas, block, y, fonts.header, left, PdfMetrics.maxHeaderLines);
    case PdfBlockKind.row:
      if (block.stripe) {
        canvas.drawRect(
          Rect.fromLTWH(left, y, width, block.height),
          Paint()..color = const Color(0xFFF4F6F2),
        );
      }
      canvas.drawLine(
        Offset(left, y + block.height),
        Offset(left + width, y + block.height),
        Paint()
          ..color = AppColors.line
          ..strokeWidth = 0.6,
      );
      _paintCells(canvas, block, y, fonts.body, left, PdfMetrics.maxCellLines);
    case PdfBlockKind.totals:
      canvas.drawRect(
        Rect.fromLTWH(left, y, width, block.height),
        Paint()..color = const Color(0xFFEAF1EC),
      );
      canvas.drawLine(
        Offset(left, y),
        Offset(left + width, y),
        Paint()
          ..color = AppColors.lineStrong
          ..strokeWidth = 1,
      );
      _paintCells(canvas, block, y, fonts.bodyBold, left, PdfMetrics.maxCellLines);
    case PdfBlockKind.empty:
      _paintText(
        canvas,
        block.text,
        fonts.note,
        x: left,
        y: y + 8,
        width: width,
        align: TextAlign.center,
      );
  }
}

void _paintCells(ui.Canvas canvas, PdfBlock block, double y, TextStyle style, double left, int maxLines) {
  var x = left;
  for (var i = 0; i < block.cells.length; i++) {
    final cellWidth = block.widths[i];
    final text = block.cells[i];
    if (text.isNotEmpty) {
      _paintText(
        canvas,
        text,
        style,
        x: x + PdfMetrics.cellPadX,
        y: y + PdfMetrics.cellPadY,
        width: cellWidth - PdfMetrics.cellPadX * 2,
        align: block.numeric[i] ? TextAlign.right : TextAlign.left,
        maxLines: maxLines,
      );
    }
    x += cellWidth;
  }
}

// ---- the whole report -------------------------------------------------------------------------

/// Plans the pages and draws each one to a PNG. [onProgress] runs from 0 to 1 and [cancel] stops the work
/// between pages by throwing [ExportCancelled].
Future<RenderedReport> renderReportPages(
  ExportBook book, {
  String generatedText = '',
  PdfPageSpec spec = const PdfPageSpec(),
  int maxPages = 80,
  ExportProgress? onProgress,
  ExportCancelToken? cancel,
}) async {
  final fonts = _Fonts();
  // Touch every style once so the font starts to download, then wait for it. Without the wait the first
  // report would be drawn in a fallback face.
  fonts
    ..title
    ..subtitle
    ..heading
    ..continued
    ..note
    ..header
    ..body
    ..bodyBold
    ..footer;
  try {
    await GoogleFonts.pendingFonts();
  } catch (_) {}
  cancel?.check();

  onProgress?.call(0, 'Laying out pages');
  final plan = planReportPdf(book, _lineCounter(fonts), spec: spec, maxPages: maxPages);

  final width = (spec.width * _pixelsPerPoint).round();
  final height = (spec.height * _pixelsPerPoint).round();
  final pictures = <Uint8List>[];
  for (var i = 0; i < plan.pages.length; i++) {
    cancel?.check();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.scale(_pixelsPerPoint, _pixelsPerPoint);
    _paintPage(
      canvas,
      plan.pages[i],
      fonts: fonts,
      spec: spec,
      bookTitle: book.title,
      generatedText: generatedText,
      number: i + 1,
      count: plan.pages.length,
      truncatedNote: plan.truncatedNote,
    );
    pictures.add(await _finish(recorder, width, height));
    onProgress?.call((i + 1) / plan.pages.length, 'Drawing page ${i + 1} of ${plan.pages.length}');
    // Give the screen a turn between pages so it stays responsive.
    await Future<void>.delayed(Duration.zero);
  }

  return RenderedReport(
    pages: pictures,
    pageWidth: spec.width,
    pageHeight: spec.height,
    truncated: plan.truncated,
    rowsShown: plan.rowsShown,
    rowsTotal: plan.rowsTotal,
  );
}
