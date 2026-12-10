import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import 'imaging.dart';

/// One finger stroke, in pad coordinates (0..1 across the pad width).
class Stroke {
  Stroke(this.width);
  final double width;
  final points = <Offset>[];
}

/// Square drawing pad. Coordinates are stored normalised so the print scales cleanly.
class DoodlePad extends StatefulWidget {
  const DoodlePad({super.key, required this.strokes, required this.onChanged, this.penWidth = 6});
  final List<Stroke> strokes;
  final VoidCallback onChanged;
  final double penWidth;

  @override
  State<DoodlePad> createState() => _DoodlePadState();
}

class _DoodlePadState extends State<DoodlePad> {
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final side = box.maxWidth;
        Offset norm(Offset p) => Offset(p.dx / side, p.dy / side);
        return Container(
          width: side,
          height: side,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: Theme.of(context).colorScheme.outline),
            borderRadius: BorderRadius.circular(12),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: GestureDetector(
              onPanStart: (d) => setState(() => widget.strokes.add(Stroke(widget.penWidth / headWidth)..points.add(norm(d.localPosition)))),
              onPanUpdate: (d) => setState(() => widget.strokes.last.points.add(norm(d.localPosition))),
              onPanEnd: (_) => widget.onChanged(),
              child: CustomPaint(painter: _StrokePainter(widget.strokes), size: Size.square(side)),
            ),
          ),
        );
      });
}

class _StrokePainter extends CustomPainter {
  _StrokePainter(this.strokes);
  final List<Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) => drawStrokes(canvas, strokes, size.width);

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

void drawStrokes(Canvas c, List<Stroke> strokes, double side) {
  for (final s in strokes) {
    final p = Paint()
      ..color = Colors.black
      ..strokeWidth = s.width * side
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (s.points.length == 1) {
      c.drawCircle(s.points.first * side, s.width * side / 2, p..style = PaintingStyle.fill);
      continue;
    }
    final path = Path()..moveTo(s.points.first.dx * side, s.points.first.dy * side);
    for (final pt in s.points.skip(1)) {
      path.lineTo(pt.dx * side, pt.dy * side);
    }
    c.drawPath(path, p);
  }
}

/// Render strokes at print resolution (a [headWidth] square).
Future<img.Image> renderDoodle(List<Stroke> strokes) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, headWidth.toDouble(), headWidth.toDouble()), Paint()..color = Colors.white);
  drawStrokes(c, strokes, headWidth.toDouble());
  final pic = await rec.endRecording().toImage(headWidth, headWidth);
  final data = await pic.toByteData(format: ui.ImageByteFormat.rawRgba);
  return img.Image.fromBytes(width: headWidth, height: headWidth, bytes: data!.buffer, numChannels: 4);
}
