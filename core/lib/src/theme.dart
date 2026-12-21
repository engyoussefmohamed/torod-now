import 'package:material_ui/material_ui.dart';

/// Navy does the work: buttons, titles, selection. Red is the brand's accent
/// and never a button, so on a money screen it can't be read as "danger".
abstract final class Brand {
  static const navy = Color(0xFF14284B);
  static const red = Color(0xFFC8102E);
  static const ground = Color(0xFFF4F6FA);
  static const line = Color(0xFFDCE2EC);
  static const muted = Color(0xFF526079);

  // Text colour, then its background.
  static const good = (Color(0xFF14653C), Color(0xFFE3F4EA));
  static const held = (Color(0xFF7A4B00), Color(0xFFFFF1D1));
  static const bad = (Color(0xFF9B1C1C), Color(0xFFFCE8E8));
  static const calm = (navy, Color(0xFFE6ECF7));
}

ThemeData torodTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: Brand.navy,
    primary: Brand.navy,
    onPrimary: Colors.white,
    primaryContainer: Brand.calm.$2,
    onPrimaryContainer: Brand.navy,
    secondaryContainer: Brand.calm.$2,
    onSecondaryContainer: Brand.navy,
    surface: Colors.white,
    onSurface: Brand.navy,
    onSurfaceVariant: Brand.muted,
    outline: const Color(0xFF8390A8),
    outlineVariant: Brand.line,
    error: Brand.bad.$1,
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  const buttonText = TextStyle(
    fontFamily: 'packages/torod_core/IBMPlexSansArabic',
    fontSize: 16,
    fontWeight: FontWeight.w600,
  );
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: color, width: width),
  );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'IBMPlexSansArabic',
    package: 'torod_core',
    scaffoldBackgroundColor: Brand.ground,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: Brand.navy,
      surfaceTintColor: Colors.transparent,
      shape: Border(bottom: BorderSide(color: Brand.line)),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Brand.line),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: border(scheme.outline),
      enabledBorder: border(scheme.outline),
      focusedBorder: border(Brand.navy, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: shape,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: shape,
        textStyle: buttonText,
        side: BorderSide(color: scheme.outline),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), textStyle: buttonText),
    ),
    navigationBarTheme: const NavigationBarThemeData(backgroundColor: Colors.white),
  );
}
