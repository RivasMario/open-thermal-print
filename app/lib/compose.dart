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
    out = img.copyResize(out, width: headWidth, interpolation: img.Interpolation.average);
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
Future<img.Image> renderTearRuler({int lengthMm = 40}) {
  final h = lengthMm * 8;
  return _paint(headWidth, h, (c) {
    final p = Paint()
      ..color = Colors.black
      ..strokeWidth = 2;
    for (var mm = 0; mm <= lengthMm; mm++) {
      final y = (h - mm * 8).toDouble().clamp(1, h - 1).toDouble();
      final long = mm % 5 == 0;
      c.drawLine(Offset(0, y), Offset(long ? 110 : 52, y), p);
      c.drawLine(Offset(headWidth - (long ? 110.0 : 52.0), y), Offset(headWidth.toDouble(), y), p);
      if (long && mm > 0 && mm < lengthMm) {
        final tp = TextPainter(
          text: TextSpan(text: '${mm}mm', style: const TextStyle(color: Colors.black, fontSize: 22, fontWeight: FontWeight.w700)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(c, Offset((headWidth - tp.width) / 2, y - tp.height / 2));
      }
    }
    final top = TextPainter(
      text: const TextSpan(
        text: 'TEAR AT BLADE',
        style: TextStyle(color: Colors.black, fontSize: 18, fontWeight: FontWeight.w800),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    top.paint(c, Offset((headWidth - top.width) / 2, 6));
  });
}

// ---------------- Templates ----------------

enum NoteTemplate { sticky, giftTag, nameBadge, dateStamp, receipt }

extension NoteTemplateLabel on NoteTemplate {
  String get label => switch (this) {
        NoteTemplate.sticky => 'Sticky note',
        NoteTemplate.giftTag => 'Gift tag',
        NoteTemplate.nameBadge => 'Name badge',
        NoteTemplate.dateStamp => 'Dated note',
        NoteTemplate.receipt => 'Receipt',
      };
}

/// Templated notes drawn from scratch (no vendor art).
Future<img.Image> renderNote(NoteTemplate t, String title, String body, {DateTime? now}) async {
  const w = headWidth;
  final date = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final dateText = '${date.year}-${two(date.month)}-${two(date.day)}  ${two(date.hour)}:${two(date.minute)}';
  final stroke = Paint()
    ..color = Colors.black
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3;
  final fill = Paint()..color = Colors.black;

  switch (t) {
    case NoteTemplate.sticky:
      final tt = _layout(title, const TextStyleOpts(size: 34, bold: true), w - 48);
      final bt = _layout(body, const TextStyleOpts(size: 28), w - 48);
      final h = (tt.height + bt.height + 70).ceil();
      return _paint(w, h, (c) {
        // Folded-corner note outline.
        final path = Path()
          ..moveTo(10, 10)
          ..lineTo(w - 50, 10)
          ..lineTo(w - 10, 50)
          ..lineTo(w - 10, h - 10)
          ..lineTo(10, h - 10)
          ..close();
        c.drawPath(path, stroke);
        c.drawPath(Path()..moveTo(w - 50, 10)..lineTo(w - 50, 50)..lineTo(w - 10, 50), stroke);
        tt.paint(c, const Offset(24, 22));
        c.drawLine(Offset(24, 30 + tt.height), Offset(w - 60, 30 + tt.height), stroke..strokeWidth = 2);
        bt.paint(c, Offset(24, 42 + tt.height));
      });
    case NoteTemplate.giftTag:
      final tt = _layout('To: $title', const TextStyleOpts(size: 32, bold: true), w - 120);
      final bt = _layout(body.isEmpty ? '' : 'From: $body', const TextStyleOpts(size: 28), w - 120);
      final h = (tt.height + bt.height + 60).clamp(150, 600).ceil();
      return _paint(w, h, (c) {
        final r = RRect.fromLTRBR(70, 8, w - 8.0, h - 8.0, const Radius.circular(18));
        c.drawRRect(r, stroke);
        // Tag point and string hole.
        c.drawPath(Path()..moveTo(70, 8)..lineTo(10, h / 2)..lineTo(70, h - 8.0), stroke);
        c.drawCircle(Offset(46, h / 2), 10, stroke);
        tt.paint(c, Offset(90, (h - tt.height - bt.height) / 2));
        bt.paint(c, Offset(90, (h - tt.height - bt.height) / 2 + tt.height + 6));
      });
    case NoteTemplate.nameBadge:
      final hello = _layout('HELLO my name is', const TextStyleOpts(size: 30, bold: true, align: TextAlign.center), w - 24);
      var size = 80.0;
      TextPainter nt;
      do {
        nt = _layout(title, TextStyleOpts(size: size, bold: true, align: TextAlign.center), w - 40);
        size -= 4;
      } while (nt.height > 200 && size > 24);
      final sub = _layout(body, const TextStyleOpts(size: 26, align: TextAlign.center), w - 40);
      final h = (hello.height + nt.height + sub.height + 70).ceil();
      return _paint(w, h, (c) {
        c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), hello.height + 20), fill);
        final inv = TextPainter(
          text: TextSpan(text: 'HELLO my name is', style: const TextStyleOpts(size: 30, bold: true).toStyle().copyWith(color: Colors.white)),
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.center,
        )..layout(minWidth: w - 24, maxWidth: w - 24);
        inv.paint(c, const Offset(12, 10));
        nt.paint(c, Offset(20, hello.height + 36));
        sub.paint(c, Offset(20, hello.height + nt.height + 46));
        c.drawRect(Rect.fromLTWH(2, 2, w - 4, h - 4), stroke);
      });
    case NoteTemplate.dateStamp:
      final dt = _layout(dateText, const TextStyleOpts(size: 24, font: FontChoice.mono), w - 24);
      final tt = _layout(title, const TextStyleOpts(size: 34, bold: true), w - 24);
      final bt = _layout(body, const TextStyleOpts(size: 28), w - 24);
      final h = (dt.height + tt.height + bt.height + 50).ceil();
      return _paint(w, h, (c) {
        dt.paint(c, const Offset(12, 8));
        c.drawLine(Offset(12, 14 + dt.height), Offset(w - 12.0, 14 + dt.height), stroke..strokeWidth = 2);
        tt.paint(c, Offset(12, 22 + dt.height));
        bt.paint(c, Offset(12, 30 + dt.height + tt.height));
      });
    case NoteTemplate.receipt:
      final head = _layout(title.isEmpty ? 'RECEIPT' : title.toUpperCase(),
          const TextStyleOpts(size: 34, bold: true, align: TextAlign.center, font: FontChoice.mono), w - 24);
      final lines = body.split('\n').where((l) => l.trim().isNotEmpty).toList();
      final rows = [for (final l in lines) _receiptRow(l, w - 24)];
      final dt = _layout(dateText, const TextStyleOpts(size: 22, align: TextAlign.center, font: FontChoice.mono), w - 24);
      var h = head.height + 30 + dt.height + 20;
      for (final r in rows) {
        h += r.height + 6;
      }
      return _paint(w, h.ceil() + 20, (c) {
        head.paint(c, const Offset(12, 6));
        var y = head.height + 12;
        final dash = Paint()..strokeWidth = 2;
        for (var x = 12.0; x < w - 12; x += 12) {
          c.drawLine(Offset(x, y), Offset(x + 6, y), dash);
        }
        y += 10;
        for (final r in rows) {
          r.paint(c, Offset(12, y));
          y += r.height + 6;
        }
        for (var x = 12.0; x < w - 12; x += 12) {
          c.drawLine(Offset(x, y + 4), Offset(x + 6, y + 4), dash);
        }
        dt.paint(c, Offset(12, y + 14));
      });
  }
}

/// "Item  12.00" lines: text before the last space-separated token on the left, the token right-aligned.
TextPainter _receiptRow(String line, double width) {
  final parts = line.trim().split(RegExp(r'\s+'));
  final hasAmount = parts.length > 1 && RegExp(r'^[\$€£]?\d+([.,]\d+)?$').hasMatch(parts.last);
  final left = hasAmount ? parts.sublist(0, parts.length - 1).join(' ') : line.trim();
  final right = hasAmount ? parts.last : '';
  const style = TextStyle(color: Colors.black, fontSize: 26, fontFamily: 'monospace');
  // Pad with spaces so the amount lands on the right edge (monospace).
  final cols = (width / 15.6).floor();
  final pad = (cols - left.length - right.length).clamp(1, 200);
  final text = right.isEmpty ? left : '$left${' ' * pad}$right';
  return TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout(maxWidth: width);
}

/// A big icon "sticker" with an optional caption.
Future<img.Image> renderSticker(IconData icon, String caption, {bool outline = false}) async {
  final glyph = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(fontSize: 260, fontFamily: icon.fontFamily, package: icon.fontPackage, color: Colors.black),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final cap = caption.trim().isEmpty
      ? null
      : _layout(caption.trim(), const TextStyleOpts(size: 40, bold: true, align: TextAlign.center), headWidth - 24);
  final h = (glyph.height + (cap?.height ?? 0) + 24).ceil();
  return _paint(headWidth, h, (c) {
    glyph.paint(c, Offset((headWidth - glyph.width) / 2, 8));
    cap?.paint(c, Offset(12, glyph.height + 12));
    if (outline) {
      c.drawRRect(RRect.fromLTRBR(2, 2, headWidth - 2.0, h - 2.0, const Radius.circular(24)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4);
    }
  });
}

/// Photos stacked in [columns] columns, each cell keeping its aspect ratio.
img.Image renderCollage(List<img.Image> photos, {int columns = 2, int gap = 6}) {
  final cellW = (headWidth - gap * (columns - 1)) ~/ columns;
  final cells = [for (final p in photos) img.copyResize(p, width: cellW, interpolation: img.Interpolation.average)];
  final rowsH = <int>[];
  for (var i = 0; i < cells.length; i += columns) {
    rowsH.add(cells.sublist(i, (i + columns).clamp(0, cells.length)).map((c) => c.height).reduce((a, b) => a > b ? a : b));
  }
  final h = rowsH.fold<int>(0, (a, b) => a + b) + gap * (rowsH.length - 1);
  final out = img.Image(width: headWidth, height: h.clamp(1, 20000));
  img.fill(out, color: img.ColorRgb8(255, 255, 255));
  var y = 0;
  for (var r = 0; r < rowsH.length; r++) {
    for (var col = 0; col < columns; col++) {
      final i = r * columns + col;
      if (i >= cells.length) break;
      img.compositeImage(out, cells[i], dstX: col * (cellW + gap), dstY: y + (rowsH[r] - cells[i].height) ~/ 2);
    }
    y += rowsH[r] + gap;
  }
  return out;
}

/// Unpack a printer bitmap back into a black-and-white image (for history thumbnails).
img.Image bitmapToImage(Bitmap b, {bool lsbFirst = true}) {
  final out = img.Image(width: b.width, height: b.rows, numChannels: 1);
  final rb = b.width ~/ 8;
  for (var y = 0; y < b.rows; y++) {
    for (var x = 0; x < b.width; x++) {
      final byte = b.bytes[y * rb + x ~/ 8];
      final bit = lsbFirst ? x % 8 : 7 - x % 8;
      out.setPixelR(x, y, (byte >> bit) & 1 == 1 ? 0 : 255);
    }
  }
  return out;
}
