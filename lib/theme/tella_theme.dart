import 'package:flutter/material.dart';

class TellaTokens {
  static const Color surfaceBase = Color(0xFF09090B);
  static const Color surfaceElevated = Color(0xFF121215);
  static const Color surfaceInteractive = Color(0xFF1A1A1F);
  static const Color hairline = Color(0x12FFFFFF); // ~7% white
  static const Color hairlineStrong = Color(0x21FFFFFF); // ~13% white

  static const Color textPrimary = Color(0xFFECECEF);
  static const Color textSecondary = Color(0xFF90909B);
  static const Color textMuted = Color(0xFF5C5C66);

  // Physical muted ink highlighters
  static const Color inkAmber = Color(0xFFE6C67C);
  static const Color inkRose = Color(0xFFD98A82);
  static const Color inkSlate = Color(0xFF8BB4DC);

  static const Color danger = Color(0xFFD98A82);

  static const double rControl = 10.0;
  static const double rCard = 14.0;
  static const double rSheet = 20.0;

  static Color? highlightColorById(String? id) {
    switch (id) {
      case 'amber':
        return inkAmber;
      case 'rose':
        return inkRose;
      case 'slate':
        return inkSlate;
      default:
        return null;
    }
  }
}

class TellaType {
  static TextStyle prose({
    double size = 16.0,
    double height = 1.65,
    Color color = TellaTokens.textPrimary,
    FontWeight weight = FontWeight.w400,
    bool italic = false,
  }) {
    return TextStyle(
      fontFamily: 'Literata',
      fontFamilyFallback: const ['serif'],
      fontSize: size,
      height: height,
      color: color,
      fontWeight: weight,
      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
    );
  }

  static TextStyle mono({
    double size = 11.5,
    Color color = TellaTokens.textMuted,
    FontWeight weight = FontWeight.w500,
    double letterSpacing = 0.2,
  }) {
    return TextStyle(
      fontFamily: 'monospace',
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: letterSpacing,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static TextStyle header({
    double size = 24.0,
    Color color = TellaTokens.textPrimary,
    FontWeight weight = FontWeight.w600,
  }) {
    return TextStyle(
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: -0.3,
      height: 1.15,
    );
  }
}

class TellaAccent {
  final String id;
  final String name;
  final String subtitle;
  final Color accent;
  final Color accentStrong;
  final Color accentSoft;
  final Color onAccent;
  final Color bgBase;
  final Color cardBase;

  const TellaAccent({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.accent,
    required this.accentStrong,
    required this.accentSoft,
    required this.onAccent,
    required this.bgBase,
    required this.cardBase,
  });
}

class TellaThemes {
  static const TellaAccent tella = TellaAccent(
    id: 'tella',
    name: 'Lavender',
    subtitle: 'Silver-lavender on OLED',
    accent: Color(0xFFC8B8DB),
    accentStrong: Color(0xFFB39EC9),
    accentSoft: Color(0xFF211E26),
    onAccent: Color(0xFF141118),
    bgBase: TellaTokens.surfaceBase,
    cardBase: TellaTokens.surfaceElevated,
  );

  static const TellaAccent ivory = TellaAccent(
    id: 'ivory',
    name: 'Ivory',
    subtitle: 'Warm paper ink',
    accent: Color(0xFFE5D9C3),
    accentStrong: Color(0xFFD0C0A4),
    accentSoft: Color(0xFF23201B),
    onAccent: Color(0xFF161410),
    bgBase: TellaTokens.surfaceBase,
    cardBase: TellaTokens.surfaceElevated,
  );

  static const TellaAccent slate = TellaAccent(
    id: 'slate',
    name: 'Slate',
    subtitle: 'Cool mineral blue',
    accent: Color(0xFF9EB5CC),
    accentStrong: Color(0xFF83A0BE),
    accentSoft: Color(0xFF191E24),
    onAccent: Color(0xFF0E1318),
    bgBase: TellaTokens.surfaceBase,
    cardBase: TellaTokens.surfaceElevated,
  );

  static const TellaAccent rose = TellaAccent(
    id: 'rose',
    name: 'Rose',
    subtitle: 'Muted dusty rose',
    accent: Color(0xFFD9A3A8),
    accentStrong: Color(0xFFC7898F),
    accentSoft: Color(0xFF241B1C),
    onAccent: Color(0xFF181011),
    bgBase: TellaTokens.surfaceBase,
    cardBase: TellaTokens.surfaceElevated,
  );

  static const List<TellaAccent> all = [
    tella,
    ivory,
    slate,
    rose,
  ];

  static TellaAccent byId(String id) {
    switch (id) {
      case 'ivory':
      case 'amber':
        return ivory;
      case 'slate':
      case 'silver':
      case 'moonlit':
        return slate;
      case 'rose':
      case 'crimson':
        return rose;
      default:
        return tella;
    }
  }

  static ThemeData buildTheme(TellaAccent palette) {
    return ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.white.withAlpha(10),
      colorScheme: ColorScheme.dark(
        primary: palette.accent,
        onPrimary: palette.onAccent,
        secondary: palette.accentStrong,
        surface: TellaTokens.surfaceElevated,
        onSurface: TellaTokens.textPrimary,
      ),
      dividerTheme: const DividerThemeData(
        color: TellaTokens.hairline,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: TellaTokens.surfaceInteractive,
        contentTextStyle: const TextStyle(
          color: TellaTokens.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TellaTokens.rControl),
          side: const BorderSide(color: TellaTokens.hairlineStrong),
        ),
        behavior: SnackBarBehavior.floating,
        elevation: 0,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: TellaTokens.surfaceElevated,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TellaTokens.rCard),
          side: const BorderSide(color: TellaTokens.hairlineStrong),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: TellaTokens.surfaceElevated,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(TellaTokens.rSheet),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: TellaTokens.textSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(TellaTokens.rControl),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: TellaTokens.surfaceInteractive,
        hintStyle: const TextStyle(
          color: TellaTokens.textMuted,
          fontSize: 13.5,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(TellaTokens.rControl),
          borderSide: const BorderSide(color: TellaTokens.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(TellaTokens.rControl),
          borderSide: const BorderSide(color: TellaTokens.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(TellaTokens.rControl),
          borderSide: BorderSide(color: palette.accent.withAlpha(180)),
        ),
      ),
    );
  }
}
