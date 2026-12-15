import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:google_fonts/google_fonts.dart';

import 'escpos_builder.dart' show dotsForPaper;
import 'raster.dart';
import 'ticket_layout.dart';

/// Draws ticket lines to a picture with `dart:ui`, the same way the receipt
/// screen draws a receipt (lib/features/receipt/receipt_render.dart): the
/// Flutter engine shapes Bangla correctly, which a printer font cannot. This is
/// the only printing file that uses `dart:ui`.
///
/// The picture is exactly as wide as the paper in dots (384 for 58 mm, 576 for
/// 80 mm), so it goes to the printer without scaling. Thermal printers print
/// black only, so "muted" text is a dark grey that survives the threshold.

/// A drawn ticket: RGBA bytes, four per pixel, row by row.
class RenderedTicket {
  const RenderedTicket({required this.rgba, required this.width, required this.height});

  final Uint8List rgba;
  final int width;
  final int height;
}

const Color _ink = Color(0xFF000000);
const Color _muted = Color(0xFF3A3A3A);
const String _fontFamily = 'Anek Bangla';

TextStyle _style(double size, FontWeight weight, Color color) => GoogleFonts.getFont(
      _fontFamily,
      textStyle: TextStyle(fontSize: size, fontWeight: weight, color: color, height: 1.25),
    );

/// One laid-out piece of the ticket, ready to paint at a given top edge.
class _Piece {
  _Piece(this.height, this.paint);

  final double height;
  final void Function(ui.Canvas canvas, double top) paint;
}

/// Draws [lines] for paper that is [paperWidthMm] wide.
Future<RenderedTicket> renderTicketLines(List<TicketLine> lines, {required int paperWidthMm}) async {
  final dots = dotsForPaper(paperWidthMm);
  final width = dots.toDouble();
  final wide = dots >= 576;
  final base = wide ? 24.0 : 21.0;
  final small = base * 0.86;
  final large = base * 1.55;
  final pad = wide ? 22.0 : 14.0;
  final contentWidth = width - pad * 2;
  final painters = <TextPainter>[];

  // Fonts download on first use; wait so the first ticket is not drawn with a
  // fallback face. Without a network the fallback face is used.
  _style(base, FontWeight.w500, _ink);
  try {
    await GoogleFonts.pendingFonts();
  } catch (_) {}

  TextPainter layout(
    String text,
    TextStyle style, {
    required double maxWidth,
    TextAlign align = TextAlign.left,
    int maxLines = 6,
    bool fill = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: maxLines,
      ellipsis: '...',
    )..layout(minWidth: fill ? maxWidth : 0, maxWidth: maxWidth);
    painters.add(painter);
    return painter;
  }

  TextStyle styleFor({bool bold = false, bool muted = false, bool isLarge = false, bool isSmall = false}) {
    final size = isLarge ? large : (isSmall ? small : base);
    return _style(size, bold ? FontWeight.w700 : FontWeight.w500, muted ? _muted : _ink);
  }

  TextAlign alignOf(TicketAlign align) {
    switch (align) {
      case TicketAlign.left:
        return TextAlign.left;
      case TicketAlign.center:
        return TextAlign.center;
      case TicketAlign.right:
        return TextAlign.right;
    }
  }

  final pieces = <_Piece>[];
  for (final line in lines) {
    switch (line.kind) {
      case TicketLineKind.text:
        final painter = layout(
          line.text,
          styleFor(bold: line.bold || line.large, muted: line.muted, isLarge: line.large),
          maxWidth: contentWidth,
          align: alignOf(line.align),
          fill: true,
        );
        pieces.add(_Piece(painter.height + 3, (canvas, top) => painter.paint(canvas, Offset(pad, top))));
      case TicketLineKind.row:
        final style = styleFor(bold: line.bold, muted: line.muted);
        final right = layout(line.right, style, maxWidth: contentWidth * 0.6, maxLines: 1);
        final leftWidth = contentWidth - right.width - (line.right.isEmpty ? 0 : 12);
        final left = layout(line.text, style, maxWidth: leftWidth, maxLines: 3);
        final height = left.height > right.height ? left.height : right.height;
        pieces.add(_Piece(height + 4, (canvas, top) {
          left.paint(canvas, Offset(pad, top));
          right.paint(canvas, Offset(pad + contentWidth - right.width, top));
        }));
      case TicketLineKind.item:
        final nameStyle = styleFor(bold: line.bold);
        final quantity = layout(line.quantity, styleFor(bold: true), maxWidth: contentWidth * 0.3, maxLines: 1);
        final quantityWidth = quantity.width + 12;
        final amount = layout(line.right, nameStyle, maxWidth: contentWidth * 0.34, maxLines: 1);
        final nameWidth = contentWidth - quantityWidth - amount.width - (line.right.isEmpty ? 0 : 12);
        final name = layout(line.text, nameStyle, maxWidth: nameWidth, maxLines: 4);
        final detailStyle = styleFor(muted: true, isSmall: true);
        final details = [
          for (final detail in line.details)
            layout(detail, detailStyle, maxWidth: contentWidth - quantityWidth, maxLines: 4),
        ];
        var height = name.height > amount.height ? name.height : amount.height;
        for (final d in details) {
          height += d.height;
        }
        pieces.add(_Piece(height + 8, (canvas, top) {
          quantity.paint(canvas, Offset(pad, top));
          name.paint(canvas, Offset(pad + quantityWidth, top));
          amount.paint(canvas, Offset(pad + contentWidth - amount.width, top));
          var y = top + (name.height > amount.height ? name.height : amount.height);
          for (final d in details) {
            d.paint(canvas, Offset(pad + quantityWidth, y));
            y += d.height;
          }
        }));
      case TicketLineKind.divider:
        final solid = line.solid;
        pieces.add(_Piece(16, (canvas, top) {
          final y = top + 8;
          final paint = Paint()
            ..color = _ink
            ..strokeWidth = solid ? 2.2 : 1.6
            ..style = PaintingStyle.stroke;
          if (solid) {
            canvas.drawLine(Offset(pad, y), Offset(pad + contentWidth, y), paint);
            return;
          }
          const dash = 7.0;
          const gap = 5.0;
          var x = pad;
          while (x < pad + contentWidth) {
            final end = x + dash > pad + contentWidth ? pad + contentWidth : x + dash;
            canvas.drawLine(Offset(x, y), Offset(end, y), paint);
            x += dash + gap;
          }
        }));
      case TicketLineKind.gap:
        pieces.add(_Piece(line.units * 10.0, (canvas, top) {}));
    }
  }

  const top = 14.0;
  const bottom = 20.0;
  var total = top + bottom;
  for (final piece in pieces) {
    total += piece.height;
  }

  final pixelHeight = total.ceil();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, Rect.fromLTWH(0, 0, width, pixelHeight.toDouble()));
  canvas.drawRect(Rect.fromLTWH(0, 0, width, pixelHeight.toDouble()), Paint()..color = const Color(0xFFFFFFFF));
  var y = top;
  for (final piece in pieces) {
    piece.paint(canvas, y);
    y += piece.height;
  }
  for (final painter in painters) {
    painter.dispose();
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(dots, pixelHeight);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bytes == null) throw StateError('The ticket could not be drawn.');
    return RenderedTicket(
      rgba: bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      width: dots,
      height: pixelHeight,
    );
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// [renderTicketLines] as a 1-bit picture, ready for `buildImageJobBytes`.
Future<Bitmap1> renderTicketBitmap(List<TicketLine> lines, {required int paperWidthMm}) async {
  final drawn = await renderTicketLines(lines, paperWidthMm: paperWidthMm);
  final grey = rgbaToLuminance(drawn.rgba, drawn.width, drawn.height);
  return luminanceToBitmap(grey, drawn.width, drawn.height);
}
