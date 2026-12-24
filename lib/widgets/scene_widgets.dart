import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../theme/tella_theme.dart';

class HighlightedParagraph extends StatelessWidget {
  final SceneParagraph paragraph;
  final TellaAccent palette;
  final double fontSize;

  const HighlightedParagraph({
    super.key,
    required this.paragraph,
    required this.palette,
    this.fontSize = 14.5,
  });

  @override
  Widget build(BuildContext context) {
    final baseColor = paragraph.isHit
        ? const Color(0xFFF3F0FA)
        : const Color(0xFFA09BAE);

    final baseStyle = TextStyle(
      color: baseColor,
      fontSize: fontSize,
      height: 1.55,
      fontWeight: paragraph.isHit ? FontWeight.w400 : FontWeight.w400,
    );

    Widget textWidget;
    if (!paragraph.isHit || paragraph.highlights.isEmpty) {
      textWidget = Text(paragraph.text, style: baseStyle);
    } else {
      final spans = <InlineSpan>[];
      final text = paragraph.text;
      final sorted = [...paragraph.highlights]
        ..sort((a, b) => a.start.compareTo(b.start));

      int cursor = 0;
      for (final h in sorted) {
        final s = h.start.clamp(0, text.length);
        final e = h.end.clamp(s, text.length);
        if (s > cursor) {
          spans.add(TextSpan(text: text.substring(cursor, s)));
        }
        if (e > s) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                margin: const EdgeInsets.symmetric(horizontal: 1),
                decoration: BoxDecoration(
                  color: palette.accentStrong.withAlpha(72),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  text.substring(s, e),
                  style: TextStyle(
                    color: const Color(0xFFFDFBFF),
                    fontSize: fontSize,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          );
        }
        cursor = e > cursor ? e : cursor;
      }
      if (cursor < text.length) {
        spans.add(TextSpan(text: text.substring(cursor)));
      }
      textWidget = RichText(
        text: TextSpan(style: baseStyle, children: spans),
      );
    }

    if (!paragraph.isHit) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: textWidget,
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: palette.accent, width: 2.5),
        ),
      ),
      child: textWidget,
    );
  }
}

class GlassIconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color? iconColor;
  final Color? bgColor;
  final String? tooltip;

  const GlassIconBtn({
    super.key,
    required this.icon,
    required this.onTap,
    this.iconColor,
    this.bgColor,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: bgColor ?? Colors.white.withAlpha(14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withAlpha(18)),
        ),
        child: Icon(
          icon,
          size: 16,
          color: iconColor ?? const Color(0xFFC8C2D6),
        ),
      ),
    );
    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}

class TagPill extends StatelessWidget {
  final String text;
  final TellaAccent palette;
  final bool subtle;

  const TagPill({
    super.key,
    required this.text,
    required this.palette,
    this.subtle = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: subtle
            ? Colors.white.withAlpha(16)
            : palette.accentSoft.withAlpha(220),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: subtle
              ? Colors.white.withAlpha(22)
              : palette.accent.withAlpha(65),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: subtle ? const Color(0xFFD1CCE0) : palette.accent,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}
