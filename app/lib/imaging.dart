import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Print head width in dots for 58 mm mini printers (203 DPI ≈ 8 dots/mm).
const int headWidth = 384;

/// Nominal vertical & horizontal resolution in dots per millimetre.
const double dotsPerMm = 8.0;

/// Standard mini thermal paper roll width in millimetres.
const int paperWidthMm = 58;

/// Printable head width in millimetres (384 / 8).
const int printWidthMm = 48;

/// Estimate paper length in millimetres for a given number of dot rows.
double rowsToMm(int rows) => rows <= 0 ? 0.0 : rows / dotsPerMm;

/// Format a row count as a concise human-readable paper length in millimetres.
String formatPaperLength(int rows) {
  if (rows <= 0) return '0 mm';
  final mm = rowsToMm(rows);
  if (mm < 10) return '${mm.toStringAsFixed(1)} mm';
  return '${mm.round()} mm';
}

/// Dithering algorithms for 1-bit 203 DPI thermal printing.
enum DitherMode {
  atkinson,
  floydSteinberg,
  threshold,
}

extension DitherModeInfo on DitherMode {
  String get label => switch (this) {
        DitherMode.atkinson => 'Atkinson',
        DitherMode.floydSteinberg => 'Floyd-Steinberg',
        DitherMode.threshold => 'Threshold',
      };

  String get shortLabel => switch (this) {
        DitherMode.atkinson => 'Atkinson',
        DitherMode.floydSteinberg => 'Floyd',
        DitherMode.threshold => 'Sharp',
      };

  String get description => switch (this) {
        DitherMode.atkinson => 'Crisp highlights & clean portraits on thermal paper',
        DitherMode.floydSteinberg => 'Smooth tonal gradients for detailed photos',
        DitherMode.threshold => 'Pure black & white cutoff for line art and text',
      };
}

/// A 1-bit image ready to send: [rows] x 48 bytes, 1 = black.
class Bitmap {
  Bitmap(this.width, this.rows, this.bytes);
  final int width;
  final int rows;
  final Uint8List bytes;
}

/// Scale to the head width, convert to grayscale and convert to 1-bit.
///
/// If [ditherMode] is omitted, [dither] selects between [DitherMode.floydSteinberg]
/// and [DitherMode.threshold] for backwards compatibility.
/// Returns the preview image (black/white) and the packed bitmap.
(img.Image, Bitmap) prepare(
  img.Image src, {
  double gamma = 1.0,
  double contrast = 1.0,
  bool lsbFirst = true,
  bool dither = true,
  DitherMode? ditherMode,
}) {
  final mode = ditherMode ?? (dither ? DitherMode.floydSteinberg : DitherMode.threshold);
  final scaled = img.copyResize(src, width: headWidth, interpolation: img.Interpolation.average);
  final w = scaled.width, h = scaled.height;
  final lum = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = scaled.getPixel(x, y);
      final a = p.a / 255.0;
      // Transparent pixels become white paper.
      final l = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b) * a + 255 * (1 - a);
      var v = 255.0 * _pow(l / 255.0, gamma);
      if (contrast != 1.0) {
        v = ((v - 128.0) * contrast + 128.0).clamp(0.0, 255.0);
      }
      lum[y * w + x] = v;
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
      if (mode != DitherMode.threshold) {
        final err = old - (black ? 0 : 255);
        switch (mode) {
          case DitherMode.floydSteinberg:
            if (x + 1 < w) lum[i + 1] += err * 7 / 16;
            if (y + 1 < h) {
              if (x > 0) lum[i + w - 1] += err * 3 / 16;
              lum[i + w] += err * 5 / 16;
              if (x + 1 < w) lum[i + w + 1] += err * 1 / 16;
            }
          case DitherMode.atkinson:
            final e = err / 8.0;
            if (x + 1 < w) lum[i + 1] += e;
            if (x + 2 < w) lum[i + 2] += e;
            if (y + 1 < h) {
              if (x > 0) lum[i + w - 1] += e;
              lum[i + w] += e;
              if (x + 1 < w) lum[i + w + 1] += e;
            }
            if (y + 2 < h) {
              lum[i + 2 * w] += e;
            }
          case DitherMode.threshold:
            break;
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
