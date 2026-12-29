import 'package:material_ui/material_ui.dart';

/// Pure-white Apple-minimalist light theme (locked as V1.0 primary aesthetic)
/// with built-in Care / Accessibility high-contrast oversized mode for elderly,
/// children, and visually-impaired users.
class AppTheme {
  static const Color primaryIndigo = Color(0xFF4F46E5);
  static const Color surfaceCanvas = Color(0xFFF6F7FB);
  static const Color pureWhite = Color(0xFFFFFFFF);
  static const Color inkPrimary = Color(0xFF0F172A);
  static const Color inkSecondary = Color(0xFF475569);
  static const Color borderSubtle = Color(0xFFE2E8F0);
  static const Color flagOrange = Color(0xFFEA580C);
  static const Color emeraldHealth = Color(0xFF059669);
  static const Color roseHeart = Color(0xFFE11D48);
  static const Color skySpo2 = Color(0xFF0284C7);

  static ThemeData buildLightTheme({required bool careMode}) {
    final baseTextColor = careMode ? Colors.black : inkPrimary;
    final secondaryColor = careMode ? const Color(0xFF1E293B) : inkSecondary;

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: careMode ? pureWhite : surfaceCanvas,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primaryIndigo,
        brightness: Brightness.light,
        surface: pureWhite,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: pureWhite,
        foregroundColor: baseTextColor,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: baseTextColor,
          fontSize: careMode ? 24 : 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: pureWhite,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: careMode ? const Color(0xFF94A3B8) : borderSubtle,
            width: careMode ? 1.5 : 1,
          ),
        ),
      ),
      textTheme: TextTheme(
        headlineSmall: TextStyle(
          fontSize: careMode ? 26 : 21,
          fontWeight: FontWeight.w700,
          color: baseTextColor,
        ),
        titleMedium: TextStyle(
          fontSize: careMode ? 21 : 16,
          fontWeight: FontWeight.w600,
          color: baseTextColor,
        ),
        bodyLarge: TextStyle(
          fontSize: careMode ? 19 : 15,
          height: 1.5,
          color: baseTextColor,
        ),
        bodyMedium: TextStyle(
          fontSize: careMode ? 17 : 14,
          height: 1.45,
          color: secondaryColor,
        ),
        labelMedium: TextStyle(
          fontSize: careMode ? 15 : 12,
          fontWeight: FontWeight.w600,
          color: secondaryColor,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: Size(0, careMode ? 56 : 46),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: TextStyle(
            fontSize: careMode ? 18 : 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: Size(0, careMode ? 54 : 44),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          side: BorderSide(color: careMode ? Colors.black54 : borderSubtle),
          textStyle: TextStyle(
            fontSize: careMode ? 17 : 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: pureWhite,
        indicatorColor: primaryIndigo.withValues(alpha: 0.12),
        height: careMode ? 78 : 66,
        labelTextStyle: WidgetStateProperty.all(
          TextStyle(
            fontSize: careMode ? 14 : 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
