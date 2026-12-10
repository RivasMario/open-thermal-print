import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:qr/qr.dart';

import 'imaging.dart';

/// Content sources. Each renders to a white-background RGBA image [headWidth] dots wide.

enum FontChoice { sans, serif, mono }

class TextStyleOpts {
  const TextStyleOpts({
    this.size = 32,
    this.bold = false,
    this.align = TextAlign.left,
    this.font = FontChoice.sans,
  });
  final double size;
  final bool bold;
  final TextAlign align;
  final FontChoice font;

  TextStyle toStyle() => TextStyle(
        color: Colors.black,
        fontSize: size,
        height: 1.15,
        fontWeight: bold ? FontWeight.w800 : FontWeight.w400,
        fontFamily: switch (font) { FontChoice.sans => null, FontChoice.serif => 'serif', FontChoice.mono => 'monospace' },
      );
}

Future<img.Image> _paint(int width, int height, void Function(Canvas c) draw) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), Paint()..color = Colors.white);
  draw(c);
  final pic = await rec.endRecording().toImage(width, height);
  final data = await pic.toByteData(format: ui.ImageByteFormat.rawRgba);
  return img.Image.fromBytes(width: width, height: height, bytes: data!.buffer, numChannels: 4);
}

TextPainter _layout(String text, TextStyleOpts o, double maxWidth) =>
    TextPainter(text: TextSpan(text: text, style: o.toStyle()), textDirection: TextDirection.ltr, textAlign: o.align)
      ..layout(minWidth: maxWidth, maxWidth: maxWidth);

/// Plain text, wrapped to the paper width.
Future<img.Image> renderText(String text, TextStyleOpts o) {
  const pad = 6.0;
  final tp = _layout(text, o, headWidth - 2 * pad);
  final h = tp.height.ceil() + 2 * pad.toInt();
  return _paint(headWidth, h, (c) => tp.paint(c, const Offset(pad, pad)));
}

/// Banner: text runs along the paper strip, as large as the paper width allows.
Future<img.Image> renderBanner(String text, {bool bold = true, FontChoice font = FontChoice.sans}) async {
  final oneLine = text.replaceAll('\n', ' ');
  // Size the font so the line height fills the paper width.
  final o = TextStyleOpts(size: headWidth * 0.78, bold: bold, font: font);
  final tp = TextPainter(text: TextSpan(text: oneLine, style: o.toStyle()), textDirection: TextDirection.ltr)..layout();
  final len = tp.width.ceil() + 24;
  // Draw rotated 90° clockwise: reading down the strip.
  return _paint(headWidth, len, (c) {
    c.translate(headWidth.toDouble(), 0);
    c.rotate(1.5707963267948966);
    tp.paint(c, Offset(12, (headWidth - tp.height) / 2));
  });
}

/// QR code with an optional caption.
Future<img.Image> renderQr(String data, {String caption = ''}) async {
  final qr = QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium);
  final q = QrImage(qr);
  const quiet = 4;
  final modules = q.moduleCount + 2 * quiet;
  final cell = (headWidth - 16) ~/ modules;
  final size = cell * modules;
  final cap = caption.trim().isEmpty ? null : _layout(caption.trim(), const TextStyleOpts(size: 26, align: TextAlign.center), headWidth - 12);
  final h = size + (cap == null ? 0 : cap.height.ceil() + 8);
  final x0 = (headWidth - size) / 2;
  return _paint(headWidth, h, (c) {
    final p = Paint()..color = Colors.black;
    for (var y = 0; y < q.moduleCount; y++) {
      for (var x = 0; x < q.moduleCount; x++) {
        if (q.isDark(y, x)) {
          c.drawRect(Rect.fromLTWH(x0 + (x + quiet) * cell, (y + quiet) * cell.toDouble(), cell.toDouble(), cell.toDouble()), p);
        }
      }
    }
    cap?.paint(c, Offset(6, size + 4));
  });
}

/// Checklist: one item per line, each with a box.
Future<img.Image> renderChecklist(String title, String items, {double size = 28}) async {
  final lines = items.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  final titleTp = title.trim().isEmpty ? null : _layout(title.trim(), TextStyleOpts(size: size * 1.25, bold: true), headWidth - 12);
  final box = size * 0.8;
  final itemTps = [for (final l in lines) _layout(l, TextStyleOpts(size: size), headWidth - 12 - box - 12)];
  var h = 8.0 + (titleTp == null ? 0 : titleTp.height + 10);
  for (final t in itemTps) {
    h += t.height + 8;
  }
  return _paint(headWidth, h.ceil() + 8, (c) {
    var y = 8.0;
    if (titleTp != null) {
      titleTp.paint(c, Offset(6, y));
      y += titleTp.height + 4;
      c.drawLine(Offset(6, y), Offset(headWidth - 6, y), Paint()..strokeWidth = 2);
      y += 6;
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    for (final t in itemTps) {
      c.drawRect(Rect.fromLTWH(6, y + (size * 1.15 - box) / 2, box, box), stroke);
      t.paint(c, Offset(6 + box + 12, y));
      y += t.height + 8;
    }
  });
}

/// Post-processing applied to any source before dithering.
img.Image decorate(img.Image src, {bool border = false, bool invert = false, int rotate = 0}) {
  var out = src;
  if (rotate != 0) {
    out = img.copyRotate(out, angle: rotate);
    out = img.copyResize(out, width: headWidth);
  }
  if (invert) out = img.invert(img.Image.from(out));
  if (border) {
    out = img.Image.from(out);
    img.drawRect(out, x1: 1, y1: 1, x2: out.width - 2, y2: out.height - 2, color: img.ColorRgb8(0, 0, 0), thickness: 4);
  }
  return out;
}

/// Remove blank rows from the top and bottom of a packed bitmap, keeping [keep] rows of margin.
Bitmap trimBlankRows(Bitmap b, {int keep = 4}) {
  final rb = b.width ~/ 8;
  bool blank(int r) {
    for (var i = r * rb; i < (r + 1) * rb; i++) {
      if (b.bytes[i] != 0) return false;
    }
    return true;
  }

  var top = 0, bottom = b.rows - 1;
  while (top < b.rows && blank(top)) {
    top++;
  }
  if (top == b.rows) return b;
  while (bottom > top && blank(bottom)) {
    bottom--;
  }
  top = (top - keep).clamp(0, b.rows - 1);
  bottom = (bottom + keep).clamp(0, b.rows - 1);
  final rows = bottom - top + 1;
  return Bitmap(b.width, rows, Uint8List.fromList(b.bytes.sublist(top * rb, (bottom + 1) * rb)));
}

/// Append [rows] blank rows (paper feed).
Bitmap feed(Bitmap b, int rows) {
  if (rows <= 0) return b;
  final rb = b.width ~/ 8;
  return Bitmap(b.width, b.rows + rows, Uint8List.fromList([...b.bytes, ...Uint8List(rows * rb)]));
}

/// Repeat the job [copies] times with [gap] blank rows between copies.
Bitmap repeat(Bitmap b, int copies, {int gap = 24}) {
  if (copies <= 1) return b;
  final rb = b.width ~/ 8;
  final out = <int>[];
  for (var i = 0; i < copies; i++) {
    out.addAll(b.bytes);
    if (i < copies - 1) out.addAll(Uint8List(gap * rb));
  }
  return Bitmap(b.width, out.length ~/ rb, Uint8List.fromList(out));
}

/// A label of [widthMm] x [heightMm] (8 dots per mm), centred on the print head.
/// Content: a photo fitted inside, or text with an optional QR code on the right.
Future<img.Image> renderLabel({
  required int widthMm,
  required int heightMm,
  required String text,
  String? qr,
  img.Image? photo,
  TextStyleOpts opts = const TextStyleOpts(),
}) async {
  final w = (widthMm * 8).clamp(8, headWidth);
  final h = heightMm * 8;
  final x0 = (headWidth - w) / 2;
  const pad = 10.0;

  ui.Image? photoUi;
  if (photo != null) {
    final scale = [(w - 2 * pad) / photo.width, (h - 2 * pad) / photo.height].reduce((a, b) => a < b ? a : b);
    final fitted = img.copyResize(photo, width: (photo.width * scale).round().clamp(1, w), interpolation: img.Interpolation.average);
    final rgba = fitted.convert(numChannels: 4);
    final buf = await ui.ImmutableBuffer.fromUint8List(rgba.getBytes(order: img.ChannelOrder.rgba));
    final desc = ui.ImageDescriptor.raw(buf, width: rgba.width, height: rgba.height, pixelFormat: ui.PixelFormat.rgba8888);
    photoUi = (await (await desc.instantiateCodec()).getNextFrame()).image;
  }

  QrImage? q;
  if (qr != null && qr.isNotEmpty && photoUi == null) {
    q = QrImage(QrCode(payload: QrPayload.fromString(qr), errorCorrectLevel: QrErrorCorrectLevel.medium));
  }
  final qrSize = q == null ? 0.0 : (h - 2 * pad).clamp(0, w * 0.45).toDouble();
  final textW = w - 2 * pad - (q == null ? 0 : qrSize + pad);

  // Shrink text until it fits the label height.
  var size = opts.size;
  TextPainter tp;
  do {
    tp = _layout(text, TextStyleOpts(size: size, bold: opts.bold, align: opts.align, font: opts.font), textW);
    size -= 2;
  } while (tp.height > h - 2 * pad && size > 10);

  return _paint(headWidth, h, (c) {
    if (photoUi != null) {
      c.drawImage(photoUi, Offset(x0 + (w - photoUi.width) / 2, (h - photoUi.height) / 2), Paint());
      return;
    }
    tp.paint(c, Offset(x0 + pad, (h - tp.height) / 2));
    if (q != null) {
      final cell = qrSize / q.moduleCount;
      final qx = x0 + w - pad - qrSize, qy = (h - qrSize) / 2;
      final p = Paint()..color = Colors.black;
      for (var y = 0; y < q.moduleCount; y++) {
        for (var x = 0; x < q.moduleCount; x++) {
          if (q.isDark(y, x)) c.drawRect(Rect.fromLTWH(qx + x * cell, qy + y * cell, cell + 0.5, cell + 0.5), p);
        }
      }
    }
  });
}

/// Shorten every blank run inside the content to at most [maxRun] rows.
Bitmap collapseBlankRuns(Bitmap b, {int maxRun = 24}) {
  final rb = b.width ~/ 8;
  final out = BytesBuilder();
  var run = 0;
  for (var r = 0; r < b.rows; r++) {
    final row = Uint8List.sublistView(b.bytes, r * rb, (r + 1) * rb);
    final blank = row.every((x) => x == 0);
    run = blank ? run + 1 : 0;
    if (!blank || run <= maxRun) out.add(row);
  }
  final bytes = out.takeBytes();
  return Bitmap(b.width, bytes.length ~/ rb, bytes);
}

/// Join bitmaps into one strip with [gap] blank rows between them.
Bitmap concat(List<Bitmap> parts, {int gap = 16}) {
  final rb = parts.first.width ~/ 8;
  final out = BytesBuilder();
  for (var i = 0; i < parts.length; i++) {
    out.add(parts[i].bytes);
    if (i < parts.length - 1) out.add(Uint8List(gap * rb));
  }
  final bytes = out.takeBytes();
  return Bitmap(parts.first.width, bytes.length ~/ rb, bytes);
}

/// Ruler for measuring the distance from the print head to the tear bar.
/// Numbers give millimetres from the END of the strip: tear it off and read the number at the torn edge.
Future<img.Image> renderTearRuler({int lengthMm = 30}) {
  final h = lengthMm * 8;
  return _paint(headWidth, h, (c) {
    final p = Paint()
      ..color = Colors.black
      ..strokeWidth = 2;
    for (var mm = 0; mm <= lengthMm; mm++) {
      final y = (h - mm * 8).toDouble().clamp(1, h - 1).toDouble();
      final long = mm % 5 == 0;
      c.drawLine(Offset(0, y), Offset(long ? 120 : 60, y), p);
      c.drawLine(Offset(headWidth - (long ? 120.0 : 60.0), y), Offset(headWidth.toDouble(), y), p);
      if (long && mm > 0) {
        final tp = TextPainter(
          text: TextSpan(text: '$mm', style: const TextStyle(color: Colors.black, fontSize: 26, fontWeight: FontWeight.w700)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(c, Offset((headWidth - tp.width) / 2, y - tp.height / 2));
      }
    }
  });
}
