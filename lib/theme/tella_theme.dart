import 'package:flutter/material.dart';

class TellaTokens {
  static const Color surfaceBase = Color(0xFF0C0A11);
  static const Color surfaceElevated = Color(0xFF15121E);
  static const Color surfaceInteractive = Color(0xFF1D1928);
  static const Color hairline = Color(0x16FFFFFF);
  static const Color hairlineStrong = Color(0x24FFFFFF);

  static const Color textPrimary = Color(0xFFF3F0FA);
  static const Color textSecondary = Color(0xFFA09BAE);
  static const Color textMuted = Color(0xFF9790A8);

  // Physical muted ink highlighters (kept for Clip-to-Save)
  static const Color inkAmber = Color(0xFFE6C67C);
  static const Color inkRose = Color(0xFFD98A82);
  static const Color inkSlate = Color(0xFF8BB4DC);

  static const Color danger = Color(0xFFEF8A97);

  static const double rControl = 12.0;
  static const double rCard = 18.0;
  static const double rSheet = 24.0;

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
    double size = 15.5,
    double height = 1.62,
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
    Color color = TellaTokens.textSecondary,
    FontWeight weight = FontWeight.w600,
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
    double size = 26.0,
    Color color = const Color(0xFFF6F4FC),
    FontWeight weight = FontWeight.w800,
  }) {
    return TextStyle(
      fontSize: size,
      color: color,
      fontWeight: weight,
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
    name: 'Tella',
    subtitle: 'Shadow Amethyst & Silver',
    accent: Color(0xFFC4A7FF),
    accentStrong: Color(0xFFA78BFA),
    accentSoft: Color(0xFF281C3E),
    onAccent: Color(0xFF150E22),
    bgBase: Color(0xFF0C0A11),
    cardBase: Color(0xFF15121E),
  );

  static const TellaAccent amber = TellaAccent(
    id: 'amber',
    name: 'Amber Rose',
    subtitle: 'Warm Gold & Charcoal',
    accent: Color(0xFFE6C07B),
    accentStrong: Color(0xFFD4A359),
    accentSoft: Color(0xFF332717),
    onAccent: Color(0xFF1C140A),
    bgBase: Color(0xFF0E0C0A),
    cardBase: Color(0xFF191612),
  );

  static const TellaAccent silver = TellaAccent(
    id: 'silver',
    name: 'Silver Mist',
    subtitle: 'Monochrome Slate',
    accent: Color(0xFFD9DEF0),
    accentStrong: Color(0xFFB4BED8),
    accentSoft: Color(0xFF232735),
    onAccent: Color(0xFF11131B),
    bgBase: Color(0xFF0A0B0F),
    cardBase: Color(0xFF14161D),
  );

  static const TellaAccent crimson = TellaAccent(
    id: 'crimson',
    name: 'Crimson Veil',
    subtitle: 'Muted Wine & Ash',
    accent: Color(0xFFF09AA8),
    accentStrong: Color(0xFFE06C7F),
    accentSoft: Color(0xFF341820),
    onAccent: Color(0xFF1F0C11),
    bgBase: Color(0xFF0F0A0C),
    cardBase: Color(0xFF1A1215),
  );

  static const TellaAccent moonlit = TellaAccent(
    id: 'moonlit',
    name: 'Moonlit',
    subtitle: 'Cool Night Blue',
    accent: Color(0xFF9BC5FE),
    accentStrong: Color(0xFF60A5FA),
    accentSoft: Color(0xFF17253B),
    onAccent: Color(0xFF0B1424),
    bgBase: Color(0xFF090C12),
    cardBase: Color(0xFF121722),
  );

  static const List<TellaAccent> all = [
    tella,
    amber,
    silver,
    crimson,
    moonlit,
  ];

  static TellaAccent byId(String id) {
    // Map v4.0 accent aliases smoothly back to v3.1.1 palettes
    switch (id) {
      case 'ivory':
        return amber;
      case 'slate':
        return moonlit;
      case 'rose':
        return crimson;
    }
    for (final a in all) {
      if (a.id == id) return a;
    }
    return tella;
  }

  static ThemeData buildTheme(TellaAccent palette) {
    return ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: Colors.transparent,
      colorScheme: ColorScheme.dark(
        primary: palette.accent,
        onPrimary: palette.onAccent,
        secondary: palette.accentStrong,
        surface: palette.cardBase,
        onSurface: const Color(0xFFF2EFF8),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xFF1D1928),
        contentTextStyle: const TextStyle(
          color: Color(0xFFF2EFF8),
          fontSize: 13.5,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        behavior: SnackBarBehavior.floating,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFF171420),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Color(0xFF161320),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white.withAlpha(12),
        hintStyle: TextStyle(color: Colors.white.withAlpha(90), fontSize: 13.5),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withAlpha(20)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.white.withAlpha(20)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: palette.accent),
        ),
      ),
    );
  }
}
