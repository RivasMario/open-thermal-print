import 'package:flutter/material.dart';

/// Tactile stationery & thermal-paper color palette.
class AppPalette {
  const AppPalette._();

  // Brand inks & accents
  static const Color inkSlate = Color(0xFF1E3A4C);
  static const Color inkLight = Color(0xFF93C5DA);
  static const Color terracotta = Color(0xFFD96B43);
  static const Color terracottaSoft = Color(0xFFF09572);
  static const Color sage = Color(0xFF3A7D66);
  static const Color sageSoft = Color(0xFF7EC5AC);
  static const Color amber = Color(0xFFD48C2E);

  // Light mode stationery surfaces
  static const Color paperCanvas = Color(0xFFF6F2EA);
  static const Color paperCard = Color(0xFFFFFDF9);
  static const Color paperRecessed = Color(0xFFEBE5DA);
  static const Color paperBorder = Color(0xFFE1D9CA);
  static const Color inkText = Color(0xFF1B2329);
  static const Color inkMuted = Color(0xFF5D666C);

  // Dark mode warm charcoal surfaces
  static const Color charcoalCanvas = Color(0xFF161513);
  static const Color charcoalCard = Color(0xFF211F1C);
  static const Color charcoalRecessed = Color(0xFF2B2824);
  static const Color charcoalBorder = Color(0xFF38342E);
  static const Color creamText = Color(0xFFF3EFE8);
  static const Color creamMuted = Color(0xFFA9A298);

  // Thermal receipt paper sheet (always crisp white/ivory like real roll paper)
  static const Color thermalPaper = Color(0xFFFFFEFB);
  static const Color thermalRulerInk = Color(0xFF8B8478);
}

ThemeMode themeModeFromString(String? value) => switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

String themeModeToString(ThemeMode mode) => switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };

/// Builds the Material 3 light and dark themes for Open Thermal Print.
class AppTheme {
  const AppTheme._();

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final base = ColorScheme.fromSeed(
      seedColor: AppPalette.inkSlate,
      brightness: brightness,
    );

    final cs = isDark
        ? base.copyWith(
            primary: AppPalette.inkLight,
            onPrimary: const Color(0xFF0E2330),
            primaryContainer: const Color(0xFF1E3746),
            onPrimaryContainer: const Color(0xFFD4ECF7),
            secondary: AppPalette.terracottaSoft,
            onSecondary: const Color(0xFF3E1608),
            secondaryContainer: const Color(0xFF4F2617),
            onSecondaryContainer: const Color(0xFFFFDBCE),
            tertiary: AppPalette.sageSoft,
            onTertiary: const Color(0xFF0B2F23),
            tertiaryContainer: const Color(0xFF1D4437),
            onTertiaryContainer: const Color(0xFFC5EFE0),
            surface: AppPalette.charcoalCard,
            onSurface: AppPalette.creamText,
            surfaceContainerLowest: AppPalette.charcoalCanvas,
            surfaceContainerLow: AppPalette.charcoalCard,
            surfaceContainer: AppPalette.charcoalRecessed,
            surfaceContainerHigh: const Color(0xFF322E29),
            surfaceContainerHighest: const Color(0xFF3C3731),
            onSurfaceVariant: AppPalette.creamMuted,
            outline: const Color(0xFF565048),
            outlineVariant: AppPalette.charcoalBorder,
          )
        : base.copyWith(
            primary: AppPalette.inkSlate,
            onPrimary: Colors.white,
            primaryContainer: const Color(0xFFD6E7F0),
            onPrimaryContainer: const Color(0xFF0D2330),
            secondary: AppPalette.terracotta,
            onSecondary: Colors.white,
            secondaryContainer: const Color(0xFFFCE2D7),
            onSecondaryContainer: const Color(0xFF471A0A),
            tertiary: AppPalette.sage,
            onTertiary: Colors.white,
            tertiaryContainer: const Color(0xFFD5EDE3),
            onTertiaryContainer: const Color(0xFF0E3427),
            surface: AppPalette.paperCard,
            onSurface: AppPalette.inkText,
            surfaceContainerLowest: Colors.white,
            surfaceContainerLow: AppPalette.paperCard,
            surfaceContainer: AppPalette.paperRecessed,
            surfaceContainerHigh: const Color(0xFFE4DDD0),
            surfaceContainerHighest: const Color(0xFFDCD4C5),
            onSurfaceVariant: AppPalette.inkMuted,
            outline: const Color(0xFFB5AC9D),
            outlineVariant: AppPalette.paperBorder,
          );

    final borderColor = isDark ? AppPalette.charcoalBorder : AppPalette.paperBorder;
    final scaffoldBg = isDark ? AppPalette.charcoalCanvas : AppPalette.paperCanvas;
    final cardBg = isDark ? AppPalette.charcoalCard : AppPalette.paperCard;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: cs,
      scaffoldBackgroundColor: scaffoldBg,
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        foregroundColor: cs.onSurface,
        elevation: 0,
        scrolledUnderElevation: 1,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: cs.onSurface,
        ),
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: borderColor, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? AppPalette.charcoalRecessed : const Color(0xFFFAF7F1),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: cs.primary, width: 1.8),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
          side: BorderSide(color: borderColor),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: borderColor),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: cs.secondary,
        foregroundColor: cs.onSecondary,
        elevation: 3,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 68,
        indicatorColor: cs.primaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.primary : cs.onSurfaceVariant,
          );
        }),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dividerTheme: DividerThemeData(color: borderColor, thickness: 1, space: 1),
      sliderTheme: SliderThemeData(
        activeTrackColor: cs.secondary,
        thumbColor: cs.secondary,
        inactiveTrackColor: borderColor,
        trackHeight: 4,
      ),
      textTheme: TextTheme(
        titleMedium: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.2, color: cs.onSurface),
        titleSmall: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.1, color: cs.onSurface),
        bodySmall: TextStyle(color: cs.onSurfaceVariant),
      ),
    );
  }
}
