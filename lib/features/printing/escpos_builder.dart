import 'dart:typed_data';

import 'raster.dart';

/// ESC/POS is the command language of almost every receipt and kitchen
/// printer. This file only builds bytes; nothing here touches a socket.

/// Printable dots across a roll: 384 for 58 mm paper, 576 for 80 mm.
int dotsForPaper(int paperWidthMm) => paperWidthMm == 58 ? 384 : 576;

/// Characters across a roll in the normal printer font: 32 for 58 mm, 48 for 80 mm.
int charsForPaper(int paperWidthMm) => paperWidthMm == 58 ? 32 : 48;

enum EscAlign { left, center, right }

// ---- text encoding -------------------------------------------------------------------------

/// Code page 437, the one every ESC/POS printer has: the Latin letters with
/// accents and a few symbols, by their Unicode code point.
const Map<int, int> _cp437 = {
  0xC7: 0x80, 0xFC: 0x81, 0xE9: 0x82, 0xE2: 0x83, 0xE4: 0x84, 0xE0: 0x85, 0xE5: 0x86, 0xE7: 0x87,
  0xEA: 0x88, 0xEB: 0x89, 0xE8: 0x8A, 0xEF: 0x8B, 0xEE: 0x8C, 0xEC: 0x8D, 0xC4: 0x8E, 0xC5: 0x8F,
  0xC9: 0x90, 0xE6: 0x91, 0xC6: 0x92, 0xF4: 0x93, 0xF6: 0x94, 0xF2: 0x95, 0xFB: 0x96, 0xF9: 0x97,
  0xFF: 0x98, 0xD6: 0x99, 0xDC: 0x9A, 0xA2: 0x9B, 0xA3: 0x9C, 0xA5: 0x9D, 0xE1: 0xA0, 0xED: 0xA1,
  0xF3: 0xA2, 0xFA: 0xA3, 0xF1: 0xA4, 0xD1: 0xA5, 0xAA: 0xA6, 0xBA: 0xA7, 0xBF: 0xA8, 0xA1: 0xAD,
  0xAB: 0xAE, 0xBB: 0xAF, 0xDF: 0xE1, 0xB5: 0xE6, 0xB1: 0xF1, 0xF7: 0xF6, 0xB0: 0xF8,
};

/// Characters that have a plain ASCII stand-in.
const Map<int, String> _asciiStandIn = {
  0x2018: "'", 0x2019: "'", 0x201A: ',', 0x201C: '"', 0x201D: '"', 0x2013: '-', 0x2014: '-',
  0x2212: '-', 0x2026: '...', 0x00A0: ' ', 0x2009: ' ', 0x202F: ' ', 0x00D7: 'x', 0x2022: '*',
  0x09F3: 'Tk ', 0x20AC: 'EUR', 0x00B7: '.',
};

/// Zero-width characters that print as nothing.
bool _isInvisible(int rune) =>
    rune == 0x200B || rune == 0x200C || rune == 0x200D || rune == 0xFEFF || rune == 0x2060;

/// The ESC/POS bytes for one character, or null when the printer font has none.
List<int>? _encodeRune(int rune) {
  if (rune == 0x0A) return const [0x0A];
  if (rune == 0x09) return const [0x20, 0x20, 0x20, 0x20];
  if (rune >= 0x20 && rune <= 0x7E) return [rune];
  final cp = _cp437[rune];
  if (cp != null) return [cp];
  final stand = _asciiStandIn[rune];
  if (stand != null) return stand.codeUnits;
  // Bengali digits print as ASCII digits.
  if (rune >= 0x09E6 && rune <= 0x09EF) return [0x30 + rune - 0x09E6];
  if (_isInvisible(rune) || rune == 0x0D) return const <int>[];
  return null;
}

/// Turns text into printer bytes: ASCII and code page 437 pass, a few symbols
/// become their ASCII look-alikes, Bengali digits become digits, and anything
/// the printer font cannot draw (Bangla letters, for example) becomes `?`.
/// New lines stay as line feeds.
Uint8List encodePrinterText(String text) {
  final out = <int>[];
  for (final rune in text.runes) {
    out.addAll(_encodeRune(rune) ?? const [0x3F]);
  }
  return Uint8List.fromList(out);
}

/// True when every character of [text] can be printed in text mode. A false
/// answer means some letters would print as `?` and the picture mode is needed.
bool isPrinterTextSafe(String text) {
  for (final rune in text.runes) {
    if (_encodeRune(rune) == null) return false;
  }
  return true;
}

/// The text as it will look on paper in text mode: symbols replaced by their
/// ASCII stand-ins, Bengali digits as digits, and every letter the printer font
/// cannot draw as `?`. The result only holds characters that
/// [encodePrinterText] prints as they are, so its length is the printed width.
String printerSafeText(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    if (rune == 0x0A || (rune >= 0x20 && rune <= 0x7E) || _cp437.containsKey(rune)) {
      out.writeCharCode(rune);
      continue;
    }
    final bytes = _encodeRune(rune);
    if (bytes == null) {
      out.write('?');
    } else {
      out.write(String.fromCharCodes(bytes));
    }
  }
  return out.toString();
}

// ---- the builder ---------------------------------------------------------------------------

/// Builds a print job one command at a time.
///
/// ```dart
/// final bytes = (EscPosBuilder()
///       ..initialize()
///       ..align(EscAlign.center)
///       ..bold(true)
///       ..textLine('Order 1001')
///       ..cut())
///     .toBytes();
/// ```
class EscPosBuilder {
  final BytesBuilder _out = BytesBuilder();

  /// Resets the printer and selects code page 437. Starts every job.
  void initialize() {
    _out.add(const [0x1B, 0x40]);
    _out.add(const [0x1B, 0x74, 0x00]);
  }

  void align(EscAlign value) => _out.add([0x1B, 0x61, value.index]);

  void bold(bool on) => _out.add([0x1B, 0x45, on ? 1 : 0]);

  void underline(bool on) => _out.add([0x1B, 0x2D, on ? 1 : 0]);

  /// Character size, 1 to 8 times wider and taller than normal.
  void size({int width = 1, int height = 1}) {
    if (width < 1 || width > 8 || height < 1 || height > 8) {
      throw ArgumentError('Character size must be from 1 to 8 times.');
    }
    _out.add([0x1D, 0x21, ((width - 1) << 4) | (height - 1)]);
  }

  /// Normal size, or twice as wide and tall.
  void doubleSize(bool on) => on ? size(width: 2, height: 2) : size();

  /// Prints [value]. Unsupported characters become `?` (see [encodePrinterText]).
  void text(String value) => _out.add(encodePrinterText(value));

  /// Prints [value] and moves to the next line.
  void textLine(String value) {
    text(value);
    lineFeed();
  }

  void lineFeed([int count = 1]) {
    for (var i = 0; i < count; i++) {
      _out.addByte(0x0A);
    }
  }

  /// Moves the paper forward by [lines] text lines (0 to 255).
  void feed(int lines) {
    if (lines < 0 || lines > 255) throw ArgumentError('Feed must be from 0 to 255 lines.');
    if (lines == 0) return;
    _out.add([0x1B, 0x64, lines]);
  }

  /// Feeds [feedLines] lines so the last text clears the blade, then cuts.
  /// [partial] leaves a small hinge so the ticket does not fall.
  void cut({bool partial = true, int feedLines = 3}) {
    feed(feedLines);
    _out.add([0x1D, 0x56, partial ? 0x01 : 0x00]);
  }

  /// Pulses the cash drawer connected to the printer. [pin] is 0 or 1 (the
  /// drawer connector pin), the pulse lasts [onMs] and then rests for [offMs]
  /// (both rounded to the 2 ms steps of the command, at most 510 ms).
  void openDrawer({int pin = 0, int onMs = 100, int offMs = 500}) {
    if (pin != 0 && pin != 1) throw ArgumentError('The drawer pin is 0 or 1.');
    int steps(int ms) => (ms ~/ 2).clamp(1, 255);
    _out.add([0x1B, 0x70, pin, steps(onMs), steps(offMs)]);
  }

  /// Prints a 1-bit picture with GS v 0. Tall pictures go in bands of
  /// [bandRows] rows so printers with a small receive buffer keep up.
  void raster(Bitmap1 bitmap, {int bandRows = 128}) {
    if (bitmap.isEmpty) return;
    if (bandRows < 1) throw ArgumentError('A band holds at least one row.');
    final wb = bitmap.widthBytes;
    if (wb > 0xFFFF) throw ArgumentError('The picture is too wide to print.');
    for (var top = 0; top < bitmap.height; top += bandRows) {
      final rows = (bitmap.height - top) < bandRows ? bitmap.height - top : bandRows;
      _out.add([0x1D, 0x76, 0x30, 0x00, wb & 0xFF, wb >> 8, rows & 0xFF, rows >> 8]);
      _out.add(Uint8List.sublistView(bitmap.data, top * wb, (top + rows) * wb));
    }
  }

  /// Raw bytes, for a command this builder does not have.
  void raw(List<int> bytes) => _out.add(bytes);

  /// The job so far. The builder can keep growing afterwards.
  Uint8List toBytes() => _out.toBytes();

  int get length => _out.length;
}
