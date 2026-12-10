import 'package:flutter/material.dart';

/// Opens the store-ready About, Privacy, Appearance & Troubleshooting sheet.
Future<void> showAboutPrivacySheet(
  BuildContext context, {
  required ThemeMode themeMode,
  required ValueChanged<ThemeMode> onThemeModeChanged,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AboutPrivacySheet(
        initialThemeMode: themeMode,
        onThemeModeChanged: onThemeModeChanged,
      ),
    );

class _AboutPrivacySheet extends StatefulWidget {
  const _AboutPrivacySheet({
    required this.initialThemeMode,
    required this.onThemeModeChanged,
  });

  final ThemeMode initialThemeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<_AboutPrivacySheet> createState() => _AboutPrivacySheetState();
}

class _AboutPrivacySheetState extends State<_AboutPrivacySheet> {
  late ThemeMode _mode = widget.initialThemeMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.82,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
        children: [
          // App identity header
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: cs.primary,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(Icons.receipt_long_rounded, color: cs.onPrimary, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Open Thermal Print', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text('Version 1.0.0  ·  MIT License', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Offline & Privacy Promise Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.tertiaryContainer.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: cs.tertiary.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.verified_user_rounded, color: cs.tertiary, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      '100% Offline  ·  Bluetooth Only',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: cs.onTertiaryContainer,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _Bullet(
                  color: cs.onTertiaryContainer,
                  text: 'No internet permission requested in release builds — the app cannot phone home.',
                ),
                _Bullet(
                  color: cs.onTertiaryContainer,
                  text: 'Zero analytics, zero ad SDKs, zero accounts, and zero cloud servers.',
                ),
                _Bullet(
                  color: cs.onTertiaryContainer,
                  text: 'Your photos, notes, labels, and print history stay strictly on your device.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Appearance selector
          Text('Appearance', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_rounded, size: 18), label: Text('System')),
              ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_rounded, size: 18), label: Text('Light')),
              ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_rounded, size: 18), label: Text('Dark')),
            ],
            selected: {_mode},
            onSelectionChanged: (s) {
              final next = s.first;
              setState(() => _mode = next);
              widget.onThemeModeChanged(next);
            },
          ),
          const SizedBox(height: 20),

          // Supported printers
          Text('Supported Printer Families', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: cs.primaryContainer,
                    child: Icon(Icons.print_rounded, color: cs.onPrimaryContainer, size: 20),
                  ),
                  title: const Text('MXW01 / V5X family (22 21)'),
                  subtitle: const Text('58 mm BLE thermal printers with flow control and optional die-cut label gap learning.'),
                ),
                const Divider(indent: 16, endIndent: 16),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: cs.secondaryContainer,
                    child: Icon(Icons.pets_rounded, color: cs.onSecondaryContainer, size: 20),
                  ),
                  title: const Text('Classic mini printers (51 78)'),
                  subtitle: const Text('Common 203 DPI 58 mm "cat" pocket printers using standard 48-byte row frames.'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Troubleshooting
          Text('Troubleshooting Tips', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          const _TipTile(
            icon: Icons.layers_clear_outlined,
            title: 'Paper comes out blank',
            body: 'Thermal paper is only coated on one side. Scratch both sides firmly with a fingernail — '
                'the side that leaves a dark mark must face the print head.',
          ),
          const _TipTile(
            icon: Icons.bluetooth_searching_rounded,
            title: 'Printer not showing up in Scan',
            body: 'Make sure the printer is powered on (solid LED) and not already connected to another phone. '
                'Ensure Bluetooth and Nearby Devices permissions are granted in system settings.',
          ),
          const _TipTile(
            icon: Icons.grid_on_rounded,
            title: 'Print looks scrambled or mirrored',
            body: 'Print the Test pattern from the Create tab. The solid block and arrow should point LEFT. '
                'If not, toggle "Bit order: LSB first" in the Printer tab.',
          ),
          const _TipTile(
            icon: Icons.label_outline_rounded,
            title: 'Using die-cut label rolls (gap paper)',
            body: 'Load your label roll, open the Printer tab, and tap "Learn label gap" once per roll. '
                'Supported 22 21 printers will then stop automatically at each label gap.',
          ),
          const SizedBox(height: 16),

          // License footer
          Center(
            child: Text(
              'Open-source software · MIT License · Clean-room implementation',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(Icons.check_circle_outline_rounded, size: 16, color: color),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(fontSize: 13, height: 1.35, color: color),
              ),
            ),
          ],
        ),
      );
}

class _TipTile extends StatelessWidget {
  const _TipTile({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        leading: Icon(icon, color: cs.primary, size: 20),
        title: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        shape: const Border(),
        collapsedShape: const Border(),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(body, style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.45)),
          ),
        ],
      ),
    );
  }
}
