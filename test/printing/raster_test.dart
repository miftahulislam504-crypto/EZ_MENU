import 'dart:typed_data';

import 'package:ez_menu/features/printing/raster.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List rgba(List<List<int>> pixels) => Uint8List.fromList([for (final p in pixels) ...p]);

void main() {
  group('Bitmap1', () {
    test('blank is white and sized in whole bytes', () {
      final b = Bitmap1.blank(10, 3);
      expect(b.widthBytes, 2);
      expect(b.data.length, 6);
      expect(b.blackCount, 0);
      expect(b.isEmpty, isFalse);
      expect(Bitmap1.blank(0, 5).isEmpty, isTrue);
    });

    test('isBlack reads the most significant bit first', () {
      final b = Bitmap1(width: 8, height: 1, data: Uint8List.fromList([0x81]));
      expect(b.isBlack(0, 0), isTrue);
      expect(b.isBlack(1, 0), isFalse);
      expect(b.isBlack(7, 0), isTrue);
      expect(b.isBlack(8, 0), isFalse);
      expect(b.isBlack(-1, 0), isFalse);
      expect(b.blackCount, 2);
    });

    test('trimBottom removes white rows but keeps some', () {
      final data = Uint8List.fromList([0xFF, 0x00, 0x00, 0x00]);
      final b = Bitmap1(width: 8, height: 4, data: data);
      expect(b.trimBottom().height, 1);
      expect(b.trimBottom(keep: 2).height, 3);
      expect(b.trimBottom(keep: 10).height, 4);
      expect(Bitmap1.blank(8, 4).trimBottom().height, 0);
    });
  });

  group('rgbaToLuminance', () {
    test('white, black, red and see-through', () {
      final grey = rgbaToLuminance(
        rgba([
          [255, 255, 255, 255],
          [0, 0, 0, 255],
          [255, 0, 0, 255],
          [0, 0, 0, 0],
          [0, 0, 0, 128],
        ]),
        5,
        1,
      );
      expect(grey[0], 255);
      expect(grey[1], 0);
      expect(grey[2], 76);
      expect(grey[3], 255);
      expect(grey[4], inInclusiveRange(125, 130));
    });

    test('short data is refused', () {
      expect(() => rgbaToLuminance(Uint8List(7), 2, 1), throwsA(isA<ArgumentError>()));
    });
  });

  group('fitWidth', () {
    test('the same width returns the picture unchanged', () {
      final grey = Uint8List.fromList([1, 2, 3, 4]);
      final fitted = fitWidth(grey, 2, 2, 2);
      expect(fitted.width, 2);
      expect(fitted.height, 2);
      expect(identical(fitted.luminance, grey), isTrue);
    });

    test('going smaller averages the pixels', () {
      final grey = Uint8List.fromList([0, 100, 200, 100, 0, 100, 200, 100]);
      final fitted = fitWidth(grey, 4, 2, 2);
      expect(fitted.width, 2);
      expect(fitted.height, 1);
      expect(fitted.luminance.toList(), [50, 150]);
    });

    test('a thin stroke stays grey instead of disappearing', () {
      final grey = Uint8List.fromList([255, 0, 255, 255]);
      final fitted = fitWidth(grey, 4, 1, 2);
      expect(fitted.luminance.toList(), [127, 255]);
    });

    test('going larger repeats pixels and keeps the shape', () {
      final grey = Uint8List.fromList([0, 255]);
      final fitted = fitWidth(grey, 2, 1, 4);
      expect(fitted.width, 4);
      expect(fitted.height, 2);
      expect(fitted.luminance.toList(), [0, 0, 255, 255, 0, 0, 255, 255]);
    });

    test('empty input gives an empty picture', () {
      expect(fitWidth(Uint8List(0), 0, 0, 10).width, 0);
      expect(fitWidth(Uint8List(4), 2, 2, 0).height, 0);
    });
  });

  group('luminanceToBitmap', () {
    test('threshold packs bits from the left', () {
      final bitmap = luminanceToBitmap(Uint8List.fromList([0, 255, 100, 200]), 4, 1);
      expect(bitmap.data.toList(), [0xA0]);
      expect(bitmap.width, 4);
    });

    test('the threshold moves the cut', () {
      final grey = Uint8List.fromList([100, 100]);
      expect(luminanceToBitmap(grey, 2, 1, threshold: 50).blackCount, 0);
      expect(luminanceToBitmap(grey, 2, 1, threshold: 200).blackCount, 2);
    });

    test('rows are padded to whole bytes', () {
      final bitmap = luminanceToBitmap(Uint8List(20), 10, 2);
      expect(bitmap.widthBytes, 2);
      expect(bitmap.data.length, 4);
      expect(bitmap.data.toList(), [0xFF, 0xC0, 0xFF, 0xC0]);
    });

    test('short data is refused', () {
      expect(() => luminanceToBitmap(Uint8List(3), 2, 2), throwsA(isA<ArgumentError>()));
    });
  });

  group('dithering', () {
    Uint8List flat(int value, int size) => Uint8List.fromList(List<int>.filled(size * size, value));

    test('mid grey becomes about half black with Floyd-Steinberg and none with a plain threshold', () {
      final grey = flat(128, 16);
      expect(luminanceToBitmap(grey, 16, 16).blackCount, 0);
      final dithered = luminanceToBitmap(grey, 16, 16, dither: Dither.floydSteinberg);
      expect(dithered.blackCount, inInclusiveRange(100, 156));
    });

    test('white stays white and black stays black', () {
      expect(luminanceToBitmap(flat(255, 8), 8, 8, dither: Dither.floydSteinberg).blackCount, 0);
      expect(luminanceToBitmap(flat(0, 8), 8, 8, dither: Dither.floydSteinberg).blackCount, 64);
    });

    test('lighter grey gives fewer black dots than darker grey', () {
      final light = luminanceToBitmap(flat(200, 16), 16, 16, dither: Dither.floydSteinberg).blackCount;
      final dark = luminanceToBitmap(flat(60, 16), 16, 16, dither: Dither.floydSteinberg).blackCount;
      expect(light, lessThan(dark));
      expect(light, inInclusiveRange(30, 90));
    });
  });

  group('rasterFromRgba', () {
    test('a picture narrower than the paper is scaled up to it', () {
      final black = rgba(List.generate(8, (_) => [0, 0, 0, 255]));
      final bitmap = rasterFromRgba(black, 8, 1, targetWidth: 16);
      expect(bitmap.width, 16);
      expect(bitmap.height, 2);
      expect(bitmap.blackCount, 32);
    });

    test('a 576 dot picture is scaled down to the 384 dots of 58 mm paper', () {
      final white = Uint8List.fromList(List<int>.filled(576 * 4 * 4, 255));
      final bitmap = rasterFromRgba(white, 576, 4, targetWidth: 384);
      expect(bitmap.width, 384);
      expect(bitmap.height, 3);
      expect(bitmap.widthBytes, 48);
      expect(bitmap.blackCount, 0);
    });

    test('a width that is not a multiple of 8 is padded on the right', () {
      final black = rgba(List.generate(10, (_) => [0, 0, 0, 255]));
      final bitmap = rasterFromRgba(black, 10, 1, targetWidth: 10);
      expect(bitmap.widthBytes, 2);
      expect(bitmap.data.toList(), [0xFF, 0xC0]);
    });

    test('an empty picture gives an empty bitmap of the paper width', () {
      final bitmap = rasterFromRgba(Uint8List(0), 0, 0, targetWidth: 384);
      expect(bitmap.height, 0);
      expect(bitmap.width, 384);
    });

    test('dark text on white survives the conversion', () {
      final pixels = <List<int>>[
        for (var i = 0; i < 64; i++) i % 8 < 2 ? [20, 20, 20, 255] : [250, 250, 250, 255],
      ];
      final bitmap = rasterFromRgba(rgba(pixels), 64, 1, targetWidth: 64);
      expect(bitmap.blackCount, 16);
      expect(bitmap.isBlack(0, 0), isTrue);
      expect(bitmap.isBlack(2, 0), isFalse);
    });
  });
}
