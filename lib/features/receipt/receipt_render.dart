import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:google_fonts/google_fonts.dart';

import 'receipt_doc.dart';

/// Draws a [ReceiptDoc] to a PNG with `dart:ui`.
///
/// Text is drawn by the Flutter engine, which shapes Bangla correctly (the PDF
/// library cannot), so the screen preview, the printed page and the saved
/// image are all this one picture. Thermal printers print black only, so the
/// "muted" text is a dark grey that stays readable.

/// A rendered receipt: the PNG and its size in pixels.
class RenderedReceipt {
  const RenderedReceipt({required this.png, required this.width, required this.height});

  final Uint8List png;
  final int width;
  final int height;

  /// Height over width, for placing the picture on a page.
  double get aspect => width == 0 ? 1 : height / width;
}

/// Paper the receipt is laid out for.
enum ReceiptPaper {
  /// 80 mm thermal roll, as in most counter printers.
  roll80('80 mm roll', 576),

  /// A normal A4 sheet, with the receipt in a column down the middle.
  a4('A4 page', 760);

  const ReceiptPaper(this.label, this.pixelWidth);

  final String label;

  /// Width of the picture in pixels.
  final int pixelWidth;
}

const Color _ink = Color(0xFF111111);
const Color _muted = Color(0xFF4A4A4A);
const String _fontFamily = 'Anek Bangla';

TextStyle _style(double size, FontWeight weight, Color color) => GoogleFonts.getFont(
      _fontFamily,
      textStyle: TextStyle(fontSize: size, fontWeight: weight, color: color, height: 1.28),
    );

/// One laid-out piece of the receipt, ready to paint at a given top edge.
class _Piece {
  _Piece(this.height, this.paint);

  final double height;
  final void Function(ui.Canvas canvas, double top) paint;
}

/// Draws [doc] at [paper] width. [logo] is the restaurant logo when it loaded.
Future<RenderedReceipt> renderReceipt(
  ReceiptDoc doc, {
  ReceiptPaper paper = ReceiptPaper.roll80,
  ui.Image? logo,
}) async {
  final width = paper.pixelWidth.toDouble();
  final unit = width / 380;
  final pad = width * 0.055;
  final contentWidth = width - pad * 2;
  final painters = <TextPainter>[];

  double sizeOf(ReceiptSize size) {
    switch (size) {
      case ReceiptSize.small:
        return 11.5 * unit;
      case ReceiptSize.normal:
        return 13.5 * unit;
      case ReceiptSize.large:
        return 16 * unit;
      case ReceiptSize.title:
        return 21 * unit;
    }
  }

  TextStyle styleFor(ReceiptSize size, {bool bold = false, bool muted = false}) =>
      _style(sizeOf(size), bold ? FontWeight.w700 : FontWeight.w500, muted ? _muted : _ink);

  // Fonts download on first use; wait so the first receipt is not drawn with a
  // fallback face.
  styleFor(ReceiptSize.normal);
  try {
    await GoogleFonts.pendingFonts();
  } catch (_) {}

  TextPainter layout(
    String text,
    TextStyle style, {
    required double maxWidth,
    TextAlign align = TextAlign.left,
    int maxLines = 4,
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

  TextAlign alignOf(ReceiptAlign align) {
    switch (align) {
      case ReceiptAlign.left:
        return TextAlign.left;
      case ReceiptAlign.center:
        return TextAlign.center;
      case ReceiptAlign.right:
        return TextAlign.right;
    }
  }

  final pieces = <_Piece>[];

  // ---- logo
  if (logo != null) {
    final side = 70 * unit;
    pieces.add(_Piece(side + 8 * unit, (canvas, top) {
      final rect = Rect.fromLTWH((width - side) / 2, top, side, side);
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(side * 0.16)));
      paintImage(
        canvas: canvas,
        rect: rect,
        image: logo,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
      );
      canvas.restore();
    }));
  }

  // ---- blocks
  for (final block in doc.blocks) {
    switch (block) {
      case ReceiptText():
        final painter = layout(
          block.text,
          styleFor(block.size, bold: block.bold, muted: block.muted),
          maxWidth: contentWidth,
          align: alignOf(block.align),
          fill: true,
        );
        pieces.add(_Piece(painter.height + 2 * unit, (canvas, top) => painter.paint(canvas, Offset(pad, top))));
      case ReceiptRow():
        final style = styleFor(block.size, bold: block.bold, muted: block.muted);
        final right = layout(block.right, style, maxWidth: contentWidth * 0.6, maxLines: 1);
        final leftWidth = contentWidth - right.width - (block.right.isEmpty ? 0 : 12 * unit);
        final left = layout(block.left, style, maxWidth: leftWidth, maxLines: 3);
        final height = left.height > right.height ? left.height : right.height;
        pieces.add(_Piece(height + 3 * unit, (canvas, top) {
          left.paint(canvas, Offset(pad, top));
          right.paint(canvas, Offset(pad + contentWidth - right.width, top));
        }));
      case ReceiptItem():
        final style = styleFor(ReceiptSize.normal);
        final boldStyle = styleFor(ReceiptSize.normal, bold: true);
        final quantityWidth = contentWidth * 0.15;
        final amount = layout(block.amount, style, maxWidth: contentWidth * 0.34, maxLines: 1);
        final nameWidth = contentWidth - quantityWidth - amount.width - 12 * unit;
        final quantity = layout(block.quantity, boldStyle, maxWidth: quantityWidth, maxLines: 1);
        final name = layout(block.name, boldStyle, maxWidth: nameWidth, maxLines: 3);
        final detailStyle = styleFor(ReceiptSize.small, muted: true);
        final details = [
          for (final line in block.details)
            layout(line, detailStyle, maxWidth: contentWidth - quantityWidth, maxLines: 3),
        ];
        var height = name.height > amount.height ? name.height : amount.height;
        for (final d in details) {
          height += d.height;
        }
        pieces.add(_Piece(height + 6 * unit, (canvas, top) {
          quantity.paint(canvas, Offset(pad, top));
          name.paint(canvas, Offset(pad + quantityWidth, top));
          amount.paint(canvas, Offset(pad + contentWidth - amount.width, top));
          var y = top + (name.height > amount.height ? name.height : amount.height);
          for (final d in details) {
            d.paint(canvas, Offset(pad + quantityWidth, y));
            y += d.height;
          }
        }));
      case ReceiptDivider():
        final dashed = block.dashed;
        pieces.add(_Piece(14 * unit, (canvas, top) {
          final y = top + 7 * unit;
          final paint = Paint()
            ..color = _ink
            ..strokeWidth = (dashed ? 1.2 : 1.8) * unit
            ..style = PaintingStyle.stroke;
          if (!dashed) {
            canvas.drawLine(Offset(pad, y), Offset(pad + contentWidth, y), paint);
            return;
          }
          final dash = 6 * unit;
          final gap = 4 * unit;
          var x = pad;
          while (x < pad + contentWidth) {
            final end = x + dash > pad + contentWidth ? pad + contentWidth : x + dash;
            canvas.drawLine(Offset(x, y), Offset(end, y), paint);
            x += dash + gap;
          }
        }));
      case ReceiptGap():
        pieces.add(_Piece(block.units * 7 * unit, (canvas, top) {}));
    }
  }

  final top = 18 * unit;
  final bottom = 26 * unit;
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
  final image = await picture.toImage(paper.pixelWidth, pixelHeight);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('The receipt could not be drawn.');
    return RenderedReceipt(
      png: bytes.buffer.asUint8List(),
      width: paper.pixelWidth,
      height: pixelHeight,
    );
  } finally {
    image.dispose();
    picture.dispose();
  }
}
