import 'dart:typed_data';

import 'package:ez_menu/features/printing/escpos_builder.dart';
import 'package:ez_menu/features/printing/raster.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> bytesOf(void Function(EscPosBuilder b) build) {
  final b = EscPosBuilder();
  build(b);
  return b.toBytes().toList();
}

void main() {
  group('paper sizes', () {
    test('dots and characters', () {
      expect(dotsForPaper(58), 384);
      expect(dotsForPaper(80), 576);
      expect(charsForPaper(58), 32);
      expect(charsForPaper(80), 48);
    });
  });

  group('commands', () {
    test('initialize resets and selects code page 437', () {
      expect(bytesOf((b) => b.initialize()), [0x1B, 0x40, 0x1B, 0x74, 0x00]);
    });

    test('text and line feed', () {
      expect(bytesOf((b) => b.text('Hi')), [0x48, 0x69]);
      expect(bytesOf((b) => b.textLine('Hi')), [0x48, 0x69, 0x0A]);
      expect(bytesOf((b) => b.lineFeed(3)), [0x0A, 0x0A, 0x0A]);
    });

    test('alignment', () {
      expect(bytesOf((b) => b.align(EscAlign.left)), [0x1B, 0x61, 0]);
      expect(bytesOf((b) => b.align(EscAlign.center)), [0x1B, 0x61, 1]);
      expect(bytesOf((b) => b.align(EscAlign.right)), [0x1B, 0x61, 2]);
    });

    test('bold and underline', () {
      expect(bytesOf((b) => b.bold(true)), [0x1B, 0x45, 1]);
      expect(bytesOf((b) => b.bold(false)), [0x1B, 0x45, 0]);
      expect(bytesOf((b) => b.underline(true)), [0x1B, 0x2D, 1]);
    });

    test('character size', () {
      expect(bytesOf((b) => b.doubleSize(true)), [0x1D, 0x21, 0x11]);
      expect(bytesOf((b) => b.doubleSize(false)), [0x1D, 0x21, 0x00]);
      expect(bytesOf((b) => b.size(width: 3, height: 2)), [0x1D, 0x21, 0x21]);
      expect(() => EscPosBuilder().size(width: 9), throwsA(isA<ArgumentError>()));
      expect(() => EscPosBuilder().size(height: 0), throwsA(isA<ArgumentError>()));
    });

    test('feed', () {
      expect(bytesOf((b) => b.feed(3)), [0x1B, 0x64, 3]);
      expect(bytesOf((b) => b.feed(0)), <int>[]);
      expect(() => EscPosBuilder().feed(256), throwsA(isA<ArgumentError>()));
      expect(() => EscPosBuilder().feed(-1), throwsA(isA<ArgumentError>()));
    });

    test('cut feeds first and then cuts', () {
      expect(bytesOf((b) => b.cut()), [0x1B, 0x64, 3, 0x1D, 0x56, 0x01]);
      expect(bytesOf((b) => b.cut(partial: false, feedLines: 0)), [0x1D, 0x56, 0x00]);
      expect(bytesOf((b) => b.cut(feedLines: 5)), [0x1B, 0x64, 5, 0x1D, 0x56, 0x01]);
    });

    test('cash drawer pulse', () {
      expect(bytesOf((b) => b.openDrawer()), [0x1B, 0x70, 0, 50, 250]);
      expect(bytesOf((b) => b.openDrawer(pin: 1, onMs: 200, offMs: 400)), [0x1B, 0x70, 1, 100, 200]);
      expect(bytesOf((b) => b.openDrawer(onMs: 9999, offMs: 0)), [0x1B, 0x70, 0, 255, 1]);
      expect(() => EscPosBuilder().openDrawer(pin: 2), throwsA(isA<ArgumentError>()));
    });

    test('raw bytes and length', () {
      final b = EscPosBuilder()..raw([1, 2, 3]);
      expect(b.length, 3);
      expect(b.toBytes().toList(), [1, 2, 3]);
    });

    test('the builder keeps growing after toBytes', () {
      final b = EscPosBuilder()..text('A');
      expect(b.toBytes().length, 1);
      b.text('B');
      expect(b.toBytes().toList(), [0x41, 0x42]);
    });
  });

  group('text encoding', () {
    test('plain ASCII passes unchanged', () {
      expect(encodePrinterText('Order 1001 - Table T4').toList(), 'Order 1001 - Table T4'.codeUnits);
    });

    test('accented letters use code page 437', () {
      expect(encodePrinterText('é').toList(), [0x82]);
      expect(encodePrinterText('ü').toList(), [0x81]);
      expect(encodePrinterText('ñ').toList(), [0xA4]);
    });

    test('symbols become their ASCII look-alikes', () {
      expect(String.fromCharCodes(encodePrinterText('‘a’ “b”')), "'a' \"b\"");
      expect(String.fromCharCodes(encodePrinterText('a–b')), 'a-b');
      expect(String.fromCharCodes(encodePrinterText('৳ 250')), 'Tk  250');
      expect(String.fromCharCodes(encodePrinterText('wait…')), 'wait...');
    });

    test('Bengali digits print as digits', () {
      expect(String.fromCharCodes(encodePrinterText('১২৩')), '123');
      expect(String.fromCharCodes(encodePrinterText('০৯')), '09');
    });

    test('Bangla letters become question marks', () {
      final bytes = encodePrinterText('বাংলা');
      expect(bytes.toList(), [0x3F, 0x3F, 0x3F, 0x3F, 0x3F]);
    });

    test('zero width characters and carriage returns print as nothing', () {
      expect(encodePrinterText('a\u200Bb\u200Dc\r').toList(), 'abc'.codeUnits);
    });

    test('tab becomes four spaces, new line stays', () {
      expect(encodePrinterText('\t').toList(), [0x20, 0x20, 0x20, 0x20]);
      expect(encodePrinterText('a\nb').toList(), [0x61, 0x0A, 0x62]);
    });

    test('isPrinterTextSafe', () {
      expect(isPrinterTextSafe('Beef burger 2 x'), isTrue);
      expect(isPrinterTextSafe('café'), isTrue);
      expect(isPrinterTextSafe('বাংলা'), isFalse);
      expect(isPrinterTextSafe(''), isTrue);
    });

    test('printerSafeText keeps the printed width', () {
      expect(printerSafeText('A বা B'), 'A ?? B');
      expect(printerSafeText('৳ 5'), 'Tk  5');
      expect(printerSafeText('x\u200By'), 'xy');
      final mixed = 'Tea দুধ – 5';
      expect(printerSafeText(mixed).length, encodePrinterText(mixed).length);
    });
  });

  group('raster', () {
    List<int> header(Bitmap1 bitmap, {int rows = -1}) {
      final out = bytesOf((b) => b.raster(bitmap));
      return out.sublist(0, 8);
    }

    test('58 mm header: GS v 0, mode 0, 48 bytes wide', () {
      final bitmap = Bitmap1.blank(384, 2);
      final out = bytesOf((b) => b.raster(bitmap));
      expect(out.sublist(0, 8), [0x1D, 0x76, 0x30, 0x00, 48, 0, 2, 0]);
      expect(out.length, 8 + 48 * 2);
    });

    test('80 mm header: 72 bytes wide', () {
      final bitmap = Bitmap1.blank(576, 3);
      final out = bytesOf((b) => b.raster(bitmap));
      expect(out.sublist(0, 8), [0x1D, 0x76, 0x30, 0x00, 72, 0, 3, 0]);
      expect(out.length, 8 + 72 * 3);
    });

    test('the picture bytes follow the header unchanged', () {
      final data = Uint8List.fromList([0xAA, 0x55]);
      final bitmap = Bitmap1(width: 8, height: 2, data: data);
      expect(bytesOf((b) => b.raster(bitmap)), [0x1D, 0x76, 0x30, 0x00, 1, 0, 2, 0, 0xAA, 0x55]);
    });

    test('tall pictures go in bands', () {
      final bitmap = Bitmap1.blank(384, 300);
      final out = bytesOf((b) => b.raster(bitmap));
      expect(out.length, 3 * 8 + 48 * 300);
      expect(out.sublist(0, 8), [0x1D, 0x76, 0x30, 0x00, 48, 0, 128, 0]);
      final second = 8 + 48 * 128;
      expect(out.sublist(second, second + 8), [0x1D, 0x76, 0x30, 0x00, 48, 0, 128, 0]);
      final third = second + 8 + 48 * 128;
      expect(out.sublist(third, third + 8), [0x1D, 0x76, 0x30, 0x00, 48, 0, 44, 0]);
    });

    test('a row count above 255 uses the high byte', () {
      final bitmap = Bitmap1.blank(8, 300);
      final out = bytesOf((b) => b.raster(bitmap, bandRows: 300));
      expect(out.sublist(0, 8), [0x1D, 0x76, 0x30, 0x00, 1, 0, 300 & 0xFF, 300 >> 8]);
    });

    test('an empty picture prints nothing and bad band size throws', () {
      expect(bytesOf((b) => b.raster(Bitmap1.blank(384, 0))), <int>[]);
      expect(() => EscPosBuilder().raster(Bitmap1.blank(8, 8), bandRows: 0), throwsA(isA<ArgumentError>()));
      expect(header(Bitmap1.blank(8, 1)).length, 8);
    });
  });

  group('a whole ticket', () {
    test('initialise, centre, bold, text, cut', () {
      final bytes = (EscPosBuilder()
            ..initialize()
            ..align(EscAlign.center)
            ..bold(true)
            ..textLine('Order 7')
            ..bold(false)
            ..cut())
          .toBytes()
          .toList();
      expect(bytes, [
        0x1B, 0x40, 0x1B, 0x74, 0x00, //
        0x1B, 0x61, 1, //
        0x1B, 0x45, 1, //
        ...'Order 7'.codeUnits, 0x0A, //
        0x1B, 0x45, 0, //
        0x1B, 0x64, 3, 0x1D, 0x56, 0x01,
      ]);
    });
  });
}
