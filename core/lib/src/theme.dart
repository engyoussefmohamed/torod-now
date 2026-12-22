import 'package:material_ui/material_ui.dart';

/// Navy does the work: buttons, titles, selection. Red is the brand's accent
/// and never a button, so on a money screen it can't be read as "danger".
abstract final class Brand {
  static const navy = Color(0xFF14284B);

  /// The dark end of navy gradients: the wallet card, the login top.
  static const navyDeep = Color(0xFF0A1730);
  static const red = Color(0xFFC8102E);
  static const ground = Color(0xFFF4F6FA);
  static const line = Color(0xFFDCE2EC);
  static const muted = Color(0xFF526079);

  // Text colour, then its background.
  static const good = (Color(0xFF14653C), Color(0xFFE3F4EA));
  static const held = (Color(0xFF7A4B00), Color(0xFFFFF1D1));
  static const bad = (Color(0xFF9B1C1C), Color(0xFFFCE8E8));
  static const calm = (navy, Color(0xFFE6ECF7));

  /// Soft lift for things that float: sheets, the action bar, map buttons.
  static const lift = [BoxShadow(color: Color(0x1A0A1730), blurRadius: 18, offset: Offset(0, 4))];
  static const liftUp = [BoxShadow(color: Color(0x1F0A1730), blurRadius: 20, offset: Offset(0, -4))];

  static const radius = 16.0;
  static const radiusSmall = 12.0;
  static const radiusLarge = 24.0;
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
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Brand.radius));
  const buttonText = TextStyle(
    fontFamily: 'packages/torod_core/IBMPlexSansArabic',
    fontSize: 16,
    fontWeight: FontWeight.w700,
  );
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(Brand.radius),
    borderSide: BorderSide(color: color, width: width),
  );
  final base = ThemeData(colorScheme: scheme, fontFamily: 'IBMPlexSansArabic', package: 'torod_core');
  final text = base.textTheme;
  return base.copyWith(
    scaffoldBackgroundColor: Brand.ground,
    textTheme: text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.25),
      headlineSmall: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700, height: 1.3),
      titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: text.bodyLarge?.copyWith(height: 1.45),
      bodyMedium: text.bodyMedium?.copyWith(height: 1.45),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: Brand.navy,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'packages/torod_core/IBMPlexSansArabic',
        fontSize: 19,
        fontWeight: FontWeight.w700,
        color: Brand.navy,
      ),
      shape: Border(bottom: BorderSide(color: Brand.line)),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Brand.radius + 4),
        side: const BorderSide(color: Brand.line),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      hoverColor: const Color(0xFFF7F9FC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: border(Brand.line, 1.5),
      enabledBorder: border(Brand.line, 1.5),
      focusedBorder: border(Brand.navy, 2),
      errorBorder: border(Brand.bad.$1, 1.5),
      focusedErrorBorder: border(Brand.bad.$1, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        shape: shape,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        shape: shape,
        textStyle: buttonText,
        side: const BorderSide(color: Brand.line, width: 1.5),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), textStyle: buttonText),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: Brand.navy,
      secondarySelectedColor: Brand.navy,
      checkmarkColor: Colors.white,
      showCheckmark: false,
      side: const BorderSide(color: Brand.line, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Brand.radiusSmall)),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      labelStyle: TextStyle(
        fontFamily: 'packages/torod_core/IBMPlexSansArabic',
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Colors.white : Brand.navy,
        ),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(Brand.radiusSmall)),
        ),
        side: const WidgetStatePropertyAll(BorderSide(color: Brand.line, width: 1.5)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Brand.navy : Colors.white,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Colors.white : Brand.navy,
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(
            fontFamily: 'packages/torod_core/IBMPlexSansArabic',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: Brand.line,
      dragHandleSize: Size(44, 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Brand.radiusLarge)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Brand.radiusLarge)),
      titleTextStyle: const TextStyle(
        fontFamily: 'packages/torod_core/IBMPlexSansArabic',
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: Brand.navy,
      ),
    ),
    dividerTheme: const DividerThemeData(color: Brand.line, space: 1, thickness: 1),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 68,
      indicatorColor: Brand.navy,
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(color: states.contains(WidgetState.selected) ? Colors.white : Brand.muted),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: 'packages/torod_core/IBMPlexSansArabic',
          fontSize: 12,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? Brand.navy : Brand.muted,
        ),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Brand.navy, linearTrackColor: Brand.line),
  );
}
