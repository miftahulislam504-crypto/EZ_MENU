import 'dart:typed_data';

import 'escpos_builder.dart';
import 'printing_models.dart';
import 'raster.dart';
import 'ticket_layout.dart';

/// Builds the bytes a printer receives for one job, following the settings of
/// the printer (paper, copies, cutter, cash drawer). Pure Dart.

EscAlign _escAlign(TicketAlign align) {
  switch (align) {
    case TicketAlign.left:
      return EscAlign.left;
    case TicketAlign.center:
      return EscAlign.center;
    case TicketAlign.right:
      return EscAlign.right;
  }
}

void _endOfCopy(EscPosBuilder b, Printer printer) {
  if (printer.cutPaper) {
    b.cut(partial: true, feedLines: 3);
  } else {
    b.feed(4);
  }
}

/// A job for a printer in text mode: the lines are made printer safe and
/// wrapped to the paper width (see [flattenForText]), then printed in the
/// printer font with bold and double size where the lines ask for it.
Uint8List buildTextJobBytes(List<TicketLine> lines, Printer printer) {
  final chars = charsForPaper(printer.paperWidthMm);
  final flat = flattenForText(lines, chars);
  final b = EscPosBuilder()..initialize();
  if (printer.openDrawer) b.openDrawer();
  for (var copy = 0; copy < printer.copies; copy++) {
    var align = TicketAlign.left;
    var bold = false;
    var large = false;
    b.align(EscAlign.left);
    for (final line in flat) {
      if (line.align != align) {
        align = line.align;
        b.align(_escAlign(align));
      }
      if (line.bold != bold) {
        bold = line.bold;
        b.bold(bold);
      }
      if (line.large != large) {
        large = line.large;
        b.doubleSize(large);
      }
      b.textLine(line.text);
    }
    if (align != TicketAlign.left) b.align(EscAlign.left);
    if (bold) b.bold(false);
    if (large) b.doubleSize(false);
    _endOfCopy(b, printer);
  }
  return b.toBytes();
}

/// A job for a printer in picture mode: [bitmap] is the drawn page, already
/// as wide as the paper (see rasterFromRgba with [dotsForPaper]).
Uint8List buildImageJobBytes(Bitmap1 bitmap, Printer printer) {
  final page = bitmap.trimBottom(keep: 12);
  final b = EscPosBuilder()..initialize();
  if (printer.openDrawer) b.openDrawer();
  for (var copy = 0; copy < printer.copies; copy++) {
    b.align(EscAlign.left);
    b.raster(page);
    _endOfCopy(b, printer);
  }
  return b.toBytes();
}
