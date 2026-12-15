import 'dart:typed_data';

/// Picture printing for thermal printers: turns an RGBA picture into a 1-bit
/// bitmap that the ESC/POS raster command (GS v 0) can send. Pure Dart, no
/// Flutter, so the maths can be tested.

/// How grey is turned into black or white.
enum Dither {
  /// Every pixel darker than the threshold is black. Best for text.
  threshold,

  /// Floyd-Steinberg error diffusion. Best for logos and photographs.
  floydSteinberg,
}

/// A black and white picture, one bit per dot, rows packed from the left with
/// the most significant bit first. A set bit is a black dot (ink).
class Bitmap1 {
  Bitmap1({required this.width, required this.height, required this.data})
      : assert(width >= 0 && height >= 0),
        assert(data.length == ((width + 7) >> 3) * height);

  /// A white picture.
  factory Bitmap1.blank(int width, int height) =>
      Bitmap1(width: width, height: height, data: Uint8List(((width + 7) >> 3) * height));

  final int width;
  final int height;
  final Uint8List data;

  /// Bytes in one packed row.
  int get widthBytes => (width + 7) >> 3;

  bool get isEmpty => width == 0 || height == 0;

  /// True when the dot at ([x], [y]) is black. Out of range is white.
  bool isBlack(int x, int y) {
    if (x < 0 || y < 0 || x >= width || y >= height) return false;
    return (data[y * widthBytes + (x >> 3)] & (0x80 >> (x & 7))) != 0;
  }

  /// How many dots are black.
  int get blackCount {
    var count = 0;
    for (final byte in data) {
      var b = byte;
      while (b != 0) {
        count += b & 1;
        b >>= 1;
      }
    }
    return count;
  }

  /// A copy without the white rows at the bottom, keeping at least [keep]
  /// of them so the paper still advances past the last line.
  Bitmap1 trimBottom({int keep = 0}) {
    var last = height - 1;
    while (last >= 0) {
      var blank = true;
      final start = last * widthBytes;
      for (var i = 0; i < widthBytes; i++) {
        if (data[start + i] != 0) {
          blank = false;
          break;
        }
      }
      if (!blank) break;
      last--;
    }
    final rows = (last + 1 + keep).clamp(0, height);
    if (rows == height) return this;
    return Bitmap1(
      width: width,
      height: rows,
      data: Uint8List.sublistView(data, 0, rows * widthBytes),
    );
  }
}

/// Grey level (0 black, 255 white) of every pixel of an RGBA picture. Pixels
/// that are see-through count as paper, so they come out white.
Uint8List rgbaToLuminance(Uint8List rgba, int width, int height) {
  if (width < 0 || height < 0 || rgba.length < width * height * 4) {
    throw ArgumentError('The picture data is shorter than $width x $height pixels.');
  }
  final out = Uint8List(width * height);
  for (var i = 0, p = 0; i < out.length; i++, p += 4) {
    final r = rgba[p];
    final g = rgba[p + 1];
    final b = rgba[p + 2];
    final a = rgba[p + 3];
    final grey = (r * 299 + g * 587 + b * 114) ~/ 1000;
    out[i] = a == 255 ? grey : 255 - ((255 - grey) * a) ~/ 255;
  }
  return out;
}

/// Scales a grey picture to [targetWidth] dots wide, keeping the shape. Going
/// smaller averages the covered pixels (so thin strokes stay grey, not lost);
/// going larger repeats pixels.
({Uint8List luminance, int width, int height}) fitWidth(
  Uint8List luminance,
  int width,
  int height,
  int targetWidth,
) {
  if (width <= 0 || height <= 0 || targetWidth <= 0) {
    return (luminance: Uint8List(0), width: 0, height: 0);
  }
  if (width == targetWidth) return (luminance: luminance, width: width, height: height);
  final targetHeight = (height * targetWidth / width).round().clamp(1, 1 << 20);
  final out = Uint8List(targetWidth * targetHeight);
  final sx = width / targetWidth;
  final sy = height / targetHeight;
  for (var ty = 0; ty < targetHeight; ty++) {
    final y0 = (ty * sy).floor();
    final y1 = ((ty + 1) * sy).ceil().clamp(y0 + 1, height);
    for (var tx = 0; tx < targetWidth; tx++) {
      final x0 = (tx * sx).floor();
      final x1 = ((tx + 1) * sx).ceil().clamp(x0 + 1, width);
      var sum = 0;
      for (var y = y0; y < y1; y++) {
        final row = y * width;
        for (var x = x0; x < x1; x++) {
          sum += luminance[row + x];
        }
      }
      out[ty * targetWidth + tx] = sum ~/ ((y1 - y0) * (x1 - x0));
    }
  }
  return (luminance: out, width: targetWidth, height: targetHeight);
}

/// Turns grey pixels into a packed 1-bit [Bitmap1]. [threshold] is the grey
/// level below which a dot is black (0 to 255).
Bitmap1 luminanceToBitmap(
  Uint8List luminance,
  int width,
  int height, {
  int threshold = 128,
  Dither dither = Dither.threshold,
}) {
  if (luminance.length < width * height) {
    throw ArgumentError('The grey data is shorter than $width x $height pixels.');
  }
  final cut = threshold.clamp(0, 255);
  final widthBytes = (width + 7) >> 3;
  final packed = Uint8List(widthBytes * height);

  void setBlack(int x, int y) {
    packed[y * widthBytes + (x >> 3)] |= 0x80 >> (x & 7);
  }

  if (dither == Dither.threshold) {
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (luminance[y * width + x] < cut) setBlack(x, y);
      }
    }
  } else {
    // Floyd-Steinberg with two error rows.
    var current = List<double>.filled(width + 2, 0);
    var next = List<double>.filled(width + 2, 0);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final value = luminance[y * width + x] + current[x + 1];
        final black = value < cut;
        if (black) setBlack(x, y);
        final error = value - (black ? 0 : 255);
        current[x + 2] += error * 7 / 16;
        next[x] += error * 3 / 16;
        next[x + 1] += error * 5 / 16;
        next[x + 2] += error * 1 / 16;
      }
      final swap = current;
      current = next;
      next = swap;
      for (var i = 0; i < next.length; i++) {
        next[i] = 0;
      }
    }
  }
  return Bitmap1(width: width, height: height, data: packed);
}

/// The whole path: RGBA picture to a 1-bit bitmap exactly [targetWidth] dots
/// wide (384 for 58 mm paper, 576 for 80 mm). A picture narrower or wider than
/// the paper is scaled to it; a width that is not a multiple of 8 is padded
/// with white on the right.
Bitmap1 rasterFromRgba(
  Uint8List rgba,
  int width,
  int height, {
  required int targetWidth,
  int threshold = 128,
  Dither dither = Dither.threshold,
}) {
  final grey = rgbaToLuminance(rgba, width, height);
  final fitted = fitWidth(grey, width, height, targetWidth);
  if (fitted.width == 0) return Bitmap1.blank(targetWidth, 0);
  return luminanceToBitmap(
    fitted.luminance,
    fitted.width,
    fitted.height,
    threshold: threshold,
    dither: dither,
  );
}
