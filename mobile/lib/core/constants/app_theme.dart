import 'package:flutter/material.dart';

/// Flowance look: cool-white pages, deep indigo, rounded white cards.
/// The palette lives in this one block; screens use these names (or Theme.of).
class AppTheme {
  // Brand
  static const Color ink = Color(0xFF14162B);
  static const Color page = Color(0xFFF4F5FB);
  static const Color indigo = Color(0xFF4F4FD8);
  static const Color indigoLight = Color(0xFF6366F1);
  static const Color night = Color(0xFF0C0E1A);
  static const Color nightCard = Color(0xFF171A2E);
  static const Color nightLine = Color(0xFF2A2E4A);

  // Names kept so existing screens compile.
  static const Color primaryColor = indigo;
  static const Color primaryLightColor = indigoLight;
  static const Color primaryDarkColor = Color(0xFF3C3CC0);
  static const Color secondaryColor = Color(0xFF1E8E4A); // income / under budget
  static const Color secondaryLightColor = Color(0xFF4ADE80);
  static const Color secondaryDarkColor = Color(0xFF157A3C);
  static const Color accentColor = secondaryColor;
  static const Color backgroundColor = page;
  static const Color surfaceColor = Colors.white;
  static const Color errorColor = Color(0xFFC2362B); // expense / over budget
  static const Color warningColor = Color(0xFFE8931A);
  static const Color textPrimaryColor = ink;
  static const Color textSecondaryColor = Color(0xFF6B6F8A);
  static const Color textTertiaryColor = Color(0xFF8A8EA8);

  // Categories (same colours as the prototype)
  static const Color foodColor = Color(0xFFE8731A);
  static const Color transportColor = Color(0xFF4F5BD5);
  static const Color housingColor = Color(0xFF7C45D6);
  static const Color utilityColor = Color(0xFF7C45D6);
  static const Color entertainmentColor = Color(0xFFD63BC9);
  static const Color healthcareColor = Color(0xFF0E9E9C);
  static const Color shoppingColor = Color(0xFF1F9D4D);
  static const Color otherColor = Color(0xFF6B6F8A);

  static const LinearGradient headerGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [indigo, indigoLight],
  );

  static bool isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

  /// Thin divider / track colour.
  static Color rule(BuildContext c) =>
      isDark(c) ? nightLine : const Color(0xFFE6E8F4);

  /// Track behind progress bars.
  static Color track(BuildContext c) =>
      isDark(c) ? nightLine : const Color(0xFFECEEF8);

  static Color sub(BuildContext c) =>
      isDark(c) ? const Color(0xFFA3A8C6) : textSecondaryColor;

  static Color card(BuildContext c) => isDark(c) ? nightCard : Colors.white;

  /// Money text: green for income, red for expense.
  static Color money(BuildContext c, {required bool income}) => income
      ? (isDark(c) ? secondaryLightColor : secondaryColor)
      : (isDark(c) ? const Color(0xFFFF7A80) : errorColor);

  /// Amounts use fixed-width digits so columns line up.
  static TextStyle amount(BuildContext c,
          {double size = 16, Color? color, FontWeight weight = FontWeight.w800}) =>
      TextStyle(
        fontSize: size,
        fontWeight: weight,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static ThemeData _build(Brightness b) {
    final dark = b == Brightness.dark;
    final bg = dark ? night : page;
    final text = dark ? const Color(0xFFEDEEF8) : ink;
    final sub = dark ? const Color(0xFFA3A8C6) : textSecondaryColor;
    final line = dark ? nightLine : const Color(0xFFE6E8F4);
    final surface = dark ? nightCard : Colors.white;
    final r14 = BorderRadius.circular(14);
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: r14, borderSide: BorderSide(color: c, width: w));

    final base = ThemeData(brightness: b, fontFamily: 'PlusJakartaSans');
    final tt = base.textTheme.apply(bodyColor: text, displayColor: text).copyWith(
          displayLarge: TextStyle(fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: -1, color: text),
          displayMedium: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -0.5, color: text),
          displaySmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: text),
          headlineMedium: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: text),
          headlineSmall: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: text),
          titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: text),
          titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: text),
          titleSmall: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: sub),
          bodyLarge: TextStyle(fontSize: 16, color: text),
          bodyMedium: TextStyle(fontSize: 14, color: text),
          bodySmall: TextStyle(fontSize: 12.5, color: sub),
          labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: text),
          labelSmall: TextStyle(fontSize: 11.5, color: sub),
        ).apply(fontFamily: 'PlusJakartaSans');

    return base.copyWith(
      primaryColor: indigo,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme(
        brightness: b,
        primary: dark ? indigoLight : indigo,
        onPrimary: Colors.white,
        secondary: dark ? secondaryLightColor : secondaryColor,
        onSecondary: Colors.white,
        error: dark ? const Color(0xFFFF7A80) : errorColor,
        onError: Colors.white,
        surface: surface,
        onSurface: text,
      ),
      textTheme: tt,
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: tt.titleLarge,
        iconTheme: IconThemeData(color: text),
      ),
      bottomAppBarTheme: BottomAppBarTheme(
        color: surface,
        elevation: 8,
        height: 74,
        padding: EdgeInsets.zero,
        shape: const CircularNotchedRectangle(),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: indigo,
        foregroundColor: Colors.white,
        elevation: 4,
        shape: CircleBorder(),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: indigo,
          foregroundColor: Colors.white,
          disabledBackgroundColor: dark ? nightLine : const Color(0xFFDCDDEB),
          disabledForegroundColor: sub,
          elevation: 0,
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
          minimumSize: const Size(0, 52),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: dark ? indigoLight : indigo,
          side: BorderSide(color: dark ? indigoLight : indigo, width: 2),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
          minimumSize: const Size(0, 52),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: dark ? indigoLight : indigo,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      cardTheme: CardTheme(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
        border: border(line),
        enabledBorder: border(line),
        focusedBorder: border(indigo, 2),
        errorBorder: border(errorColor),
        focusedErrorBorder: border(errorColor, 2),
        labelStyle: TextStyle(color: sub),
        hintStyle: TextStyle(color: sub),
      ),
      dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
      listTileTheme: ListTileThemeData(iconColor: text, textColor: text),
      chipTheme: ChipThemeData(
        backgroundColor: surface,
        selectedColor: const Color(0xFFE6E7FB),
        side: BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: r14),
        labelStyle: TextStyle(color: text, fontWeight: FontWeight.w600),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          side: BorderSide.none,
          backgroundColor: dark ? nightLine : const Color(0xFFE9EBF6),
          foregroundColor: sub,
          selectedBackgroundColor: surface,
          selectedForegroundColor: text,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      ),
      dialogTheme: DialogTheme(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: indigo),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: dark ? const Color(0xFFEDEEF8) : ink,
        contentTextStyle: TextStyle(color: dark ? ink : Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  static final ThemeData lightTheme = _build(Brightness.light);
  static final ThemeData darkTheme = _build(Brightness.dark);
}
