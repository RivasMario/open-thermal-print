import 'dart:typed_data';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../imaging.dart';
import '../theme.dart';

/// Tactile 58 mm thermal receipt preview with serrated tear-off edges,
/// subtle paper-width ruler ticks, and paper-length / lines pills.
class ThermalReceiptPreview extends StatelessWidget {
  const ThermalReceiptPreview({
    super.key,
    required this.previewPng,
    required this.totalRows,
    this.savedRows = 0,
    this.isLabel = false,
    this.ditherLabel,
    this.onAddToQueue,
    this.onChangePhoto,
    this.onCameraPhoto,
    this.onClearPhoto,
  });

  final Uint8List previewPng;
  final int totalRows;
  final int savedRows;
  final bool isLabel;
  final String? ditherLabel;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onChangePhoto;
  final VoidCallback? onCameraPhoto;
  final VoidCallback? onClearPhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header strip
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Row(
              children: [
                Icon(Icons.receipt_long_rounded, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Text(
                  isLabel ? 'Label Preview' : 'Thermal Preview',
                  style: theme.textTheme.titleSmall,
                ),
                const Spacer(),
                if (ditherLabel != null)
                  _MetaPill(
                    label: ditherLabel!,
                    backgroundColor: cs.surfaceContainer,
                    foregroundColor: cs.onSurfaceVariant,
                  ),
                if (onClearPhoto != null) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Clear photo',
                    visualDensity: VisualDensity.compact,
                    onPressed: onClearPhoto,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ],
            ),
          ),

          // Quick photo swap bar above the photo preview
          if (onChangePhoto != null || onCameraPhoto != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                children: [
                  if (onChangePhoto != null)
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: onChangePhoto,
                        icon: const Icon(Icons.photo_library_outlined, size: 18),
                        label: const Text('Change photo'),
                      ),
                    ),
                  if (onChangePhoto != null && onCameraPhoto != null) const SizedBox(width: 8),
                  if (onCameraPhoto != null)
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: onCameraPhoto,
                        icon: const Icon(Icons.photo_camera_outlined, size: 18),
                        label: const Text('Camera'),
                      ),
                    ),
                ],
              ),
            ),

          // Recessed preview bed with realistic serrated paper sheet
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: CustomPaint(
                  painter: _SerratedPaperPainter(isDark: isDark),
                  child: ClipPath(
                    clipper: const _SerratedPaperClipper(),
                    child: Container(
                      color: AppPalette.thermalPaper,
                      padding: const EdgeInsets.fromLTRB(10, 14, 10, 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const _PaperWidthRuler(),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Image.memory(
                              previewPng,
                              fit: BoxFit.fitWidth,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.none,
                            ),
                          ),
                          const SizedBox(height: 10),
                          const _TearGuideLine(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Paper length / lines pills + Queue CTA
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _MetaPill(
                      icon: Icons.straighten_rounded,
                      label: '${formatPaperLength(totalRows)}  ·  $totalRows lines',
                      backgroundColor: cs.primaryContainer.withValues(alpha: 0.75),
                      foregroundColor: cs.onPrimaryContainer,
                    ),
                    if (savedRows >= 8 && !isLabel)
                      _MetaPill(
                        icon: Icons.eco_outlined,
                        label: 'Saved ${formatPaperLength(savedRows)}',
                        backgroundColor: cs.tertiaryContainer,
                        foregroundColor: cs.onTertiaryContainer,
                      ),
                  ],
                ),
                if (onAddToQueue != null && !isLabel)
                  FilledButton.tonalIcon(
                    onPressed: onAddToQueue,
                    icon: const Icon(Icons.playlist_add_rounded, size: 18),
                    label: const Text('Add to queue'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({
    this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData? icon;
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: foregroundColor),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: foregroundColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
}

class _PaperWidthRuler extends StatelessWidget {
  const _PaperWidthRuler();

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: const [
              Text(
                '${paperWidthMm}mm roll',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: AppPalette.thermalRulerInk,
                ),
              ),
              Text(
                '${printWidthMm}mm head · 203 dpi',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 9.5,
                  color: AppPalette.thermalRulerInk,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          const SizedBox(
            height: 8,
            child: CustomPaint(painter: _RulerTicksPainter()),
          ),
        ],
      );
}

class _RulerTicksPainter extends CustomPainter {
  const _RulerTicksPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final tickPaint = Paint()
      ..color = AppPalette.thermalRulerInk.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    final baselineY = size.height;
    canvas.drawLine(Offset(0, baselineY), Offset(size.width, baselineY), tickPaint);

    // 58 tick divisions (1 per mm), major tick every 10 mm, medium every 5 mm.
    const divisions = paperWidthMm;
    for (var i = 0; i <= divisions; i++) {
      final x = size.width * (i / divisions);
      final h = i % 10 == 0
          ? size.height
          : i % 5 == 0
              ? size.height * 0.65
              : size.height * 0.35;
      canvas.drawLine(Offset(x, baselineY - h), Offset(x, baselineY), tickPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _TearGuideLine extends StatelessWidget {
  const _TearGuideLine();

  @override
  Widget build(BuildContext context) => const SizedBox(
        height: 4,
        child: CustomPaint(painter: _DashedLinePainter()),
      );
}

class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = AppPalette.thermalRulerInk.withValues(alpha: 0.3)
      ..strokeWidth = 1;
    const dash = 4.0;
    const gap = 4.0;
    var x = 0.0;
    while (x < size.width) {
      canvas.drawLine(Offset(x, size.height / 2), Offset((x + dash).clamp(0, size.width), size.height / 2), p);
      x += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Builds a thermal receipt path with serrated zig-zag teeth along the top & bottom edges.
Path _buildSerratedPaperPath(Size size) {
  const toothHeight = 6.0;
  const targetToothWidth = 10.0;
  final teeth = (size.width / targetToothWidth).round().clamp(8, 60);
  final step = size.width / teeth;

  final path = Path()..moveTo(0, toothHeight);
  // Top serrated edge
  for (var i = 0; i < teeth; i++) {
    final midX = i * step + step / 2;
    final endX = (i + 1) * step;
    path.lineTo(midX, 0);
    path.lineTo(endX, toothHeight);
  }
  // Right edge
  path.lineTo(size.width, size.height - toothHeight);
  // Bottom serrated edge (right to left)
  for (var i = teeth - 1; i >= 0; i--) {
    final midX = i * step + step / 2;
    final endX = i * step;
    path.lineTo(midX, size.height);
    path.lineTo(endX, size.height - toothHeight);
  }
  path.close();
  return path;
}

class _SerratedPaperClipper extends CustomClipper<Path> {
  const _SerratedPaperClipper();

  @override
  Path getClip(Size size) => _buildSerratedPaperPath(size);

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _SerratedPaperPainter extends CustomPainter {
  const _SerratedPaperPainter({required this.isDark});
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final path = _buildSerratedPaperPath(size);
    canvas.drawShadow(
      path,
      Colors.black.withValues(alpha: isDark ? 0.6 : 0.22),
      6,
      true,
    );
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = isDark
          ? Colors.white.withValues(alpha: 0.14)
          : const Color(0xFFD5CCB9);
    canvas.drawPath(path, outline);
  }

  @override
  bool shouldRepaint(covariant _SerratedPaperPainter oldDelegate) => oldDelegate.isDark != isDark;
}
