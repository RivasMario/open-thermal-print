import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Print head width in dots for 58 mm mini printers.
const int headWidth = 384;

/// A 1-bit image ready to send: [rows] x 48 bytes, 1 = black.
class Bitmap {
  Bitmap(this.width, this.rows, this.bytes);
  final int width;
  final int rows;
  final Uint8List bytes;
}

/// Scale to the head width, convert to grayscale and dither (Floyd-Steinberg).
/// Returns the preview image (black/white) and the packed bitmap.
(img.Image, Bitmap) prepare(img.Image src, {double gamma = 1.0, bool lsbFirst = true, bool dither = true}) {
  final scaled = img.copyResize(src, width: headWidth, interpolation: img.Interpolation.average);
  final w = scaled.width, h = scaled.height;
  final lum = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = scaled.getPixel(x, y);
      final a = p.a / 255.0;
      // Transparent pixels become white paper.
      final l = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b) * a + 255 * (1 - a);
      lum[y * w + x] = 255.0 * _pow(l / 255.0, gamma);
    }
  }
  final out = img.Image(width: w, height: h, numChannels: 1);
  final rowBytes = w ~/ 8;
  final bytes = Uint8List(rowBytes * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      final old = lum[i];
      final black = old < 128;
      if (dither) {
        final err = old - (black ? 0 : 255);
        if (x + 1 < w) lum[i + 1] += err * 7 / 16;
        if (y + 1 < h) {
          if (x > 0) lum[i + w - 1] += err * 3 / 16;
          lum[i + w] += err * 5 / 16;
          if (x + 1 < w) lum[i + w + 1] += err * 1 / 16;
        }
      }
      out.setPixelR(x, y, black ? 0 : 255);
      if (black) {
        final bit = lsbFirst ? (x % 8) : (7 - x % 8);
        bytes[y * rowBytes + x ~/ 8] |= 1 << bit;
      }
    }
  }
  return (out, Bitmap(w, h, bytes));
}

double _pow(double b, double e) => e == 1.0 ? b : math.pow(b.clamp(0.0, 1.0), e).toDouble();

/// Test pattern to confirm bit order: a left-pointing arrow, a ruler and text-free blocks.
img.Image testPattern() {
  final im = img.Image(width: headWidth, height: 160);
  img.fill(im, color: img.ColorRgb8(255, 255, 255));
  // Solid block on the LEFT edge only.
  img.fillRect(im, x1: 0, y1: 0, x2: 47, y2: 39, color: img.ColorRgb8(0, 0, 0));
  // Ruler: a tick every 8 dots, long tick every 64.
  for (var x = 0; x < headWidth; x += 8) {
    img.drawLine(im, x1: x, y1: 50, x2: x, y2: x % 64 == 0 ? 90 : 65, color: img.ColorRgb8(0, 0, 0));
  }
  // Arrow pointing left.
  for (var i = 0; i < 40; i++) {
    img.drawLine(im, x1: 100 + i, y1: 120 - i ~/ 2, x2: 100 + i, y2: 120 + i ~/ 2, color: img.ColorRgb8(0, 0, 0));
  }
  img.fillRect(im, x1: 140, y1: 114, x2: 300, y2: 126, color: img.ColorRgb8(0, 0, 0));
  return im;
}
