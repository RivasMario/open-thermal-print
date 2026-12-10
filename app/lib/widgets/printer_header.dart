import 'package:flutter/material.dart';

import '../printer.dart';
import '../protocol.dart';
import '../theme.dart';

/// Elevated tactile printer status pill displayed at the top of the workspace.
class PrinterStatusBanner extends StatelessWidget {
  const PrinterStatusBanner({
    super.key,
    required this.link,
    required this.scanning,
    required this.busy,
    required this.queueCount,
    required this.onTap,
    required this.onScan,
    required this.onDisconnect,
    this.onQueueTap,
  });

  final PrinterLink? link;
  final bool scanning;
  final bool busy;
  final int queueCount;
  final VoidCallback onTap;
  final VoidCallback onScan;
  final VoidCallback onDisconnect;
  final VoidCallback? onQueueTap;

  @override
  Widget build(BuildContext context) {
    final activeLink = link;
    if (activeLink == null) {
      return _buildCard(context, status: null);
    }
    return ValueListenableBuilder<PrinterStatus?>(
      valueListenable: activeLink.status,
      builder: (context, status, _) => _buildCard(context, status: status),
    );
  }

  Widget _buildCard(BuildContext context, {required PrinterStatus? status}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final activeLink = link;
    final connected = activeLink != null;

    final dotColor = connected
        ? (status?.hasWarning == true
            ? AppPalette.amber
            : (isDark ? AppPalette.sageSoft : AppPalette.sage))
        : (scanning || busy
            ? cs.secondary
            : cs.outline);

    final dialectLabel = activeLink == null
        ? null
        : (activeLink.dialect == Dialect.mxw ? 'MXW01' : 'Classic');

    return Material(
      color: connected
          ? cs.primaryContainer.withValues(alpha: isDark ? 0.42 : 0.45)
          : cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: connected
              ? cs.primary.withValues(alpha: 0.35)
              : cs.outlineVariant,
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
          child: Row(
            children: [
              // Animated status dot / spinner
              _StatusIndicator(
                color: dotColor,
                spinning: scanning || (busy && !connected),
                connected: connected,
              ),
              const SizedBox(width: 12),

              // Name, dialect, battery/status badges
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            connected ? activeLink.name : 'No printer connected',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (dialectLabel != null) ...[
                          const SizedBox(width: 6),
                          _HeaderBadge(
                            label: dialectLabel,
                            backgroundColor: cs.primary.withValues(alpha: 0.14),
                            foregroundColor: cs.primary,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!connected)
                          Text(
                            scanning ? 'Scanning nearby Bluetooth printers…' : 'Bluetooth-only · Tap Scan to pair',
                            style: theme.textTheme.bodySmall,
                          )
                        else ...[
                          if (status?.battery != null)
                            _HeaderBadge(
                              icon: _batteryIcon(status!.battery!),
                              label: '${status.battery}%',
                              backgroundColor: cs.surface.withValues(alpha: 0.75),
                              foregroundColor: cs.onSurface,
                            ),
                          if (status?.warning != null)
                            _HeaderBadge(
                              icon: Icons.warning_amber_rounded,
                              label: status!.warning!,
                              backgroundColor: cs.errorContainer,
                              foregroundColor: cs.onErrorContainer,
                            )
                          else
                            Text(
                              busy ? 'Printing…' : 'Ready to print',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: isDark ? AppPalette.sageSoft : AppPalette.sage,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                        if (queueCount > 0)
                          InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: onQueueTap,
                            child: _HeaderBadge(
                              icon: Icons.layers_rounded,
                              label: '$queueCount queued',
                              backgroundColor: cs.secondaryContainer,
                              foregroundColor: cs.onSecondaryContainer,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              // Quick action button
              if (!connected)
                FilledButton.tonalIcon(
                  onPressed: (scanning || busy) ? onTap : onScan,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  icon: Icon(
                    scanning ? Icons.bluetooth_searching_rounded : Icons.bluetooth_rounded,
                    size: 16,
                  ),
                  label: Text(scanning ? 'Scanning' : 'Scan'),
                )
              else
                IconButton(
                  tooltip: 'Disconnect printer',
                  onPressed: busy ? null : onDisconnect,
                  icon: const Icon(Icons.link_off_rounded, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _batteryIcon(int pct) {
    if (pct >= 85) return Icons.battery_full_rounded;
    if (pct >= 60) return Icons.battery_5_bar_rounded;
    if (pct >= 35) return Icons.battery_3_bar_rounded;
    if (pct >= 15) return Icons.battery_2_bar_rounded;
    return Icons.battery_alert_rounded;
  }
}

class _StatusIndicator extends StatelessWidget {
  const _StatusIndicator({
    required this.color,
    required this.spinning,
    required this.connected,
  });

  final Color color;
  final bool spinning;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    if (spinning) {
      return SizedBox(
        width: 24,
        height: 24,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: CircularProgressIndicator(strokeWidth: 2.4, color: color),
        ),
      );
    }
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: connected ? 0.2 : 0.14),
      ),
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          width: connected ? 11 : 9,
          height: connected ? 11 : 9,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
          ),
        ),
      ),
    );
  }
}

class _HeaderBadge extends StatelessWidget {
  const _HeaderBadge({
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
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 12, color: foregroundColor),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: foregroundColor,
              ),
            ),
          ],
        ),
      );
}
