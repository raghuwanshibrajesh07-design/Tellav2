import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../theme/tella_theme.dart';

class HighlightedParagraph extends StatelessWidget {
  final SceneParagraph paragraph;
  final TellaAccent palette;
  final double fontSize;
  final double lineHeight;
  final bool useSerif;
  final Color? hitColor;
  final Color? contextColor;

  const HighlightedParagraph({
    super.key,
    required this.paragraph,
    required this.palette,
    this.fontSize = 15.0,
    this.lineHeight = 1.62,
    this.useSerif = true,
    this.hitColor,
    this.contextColor,
  });

  @override
  Widget build(BuildContext context) {
    final baseColor = paragraph.isHit
        ? (hitColor ?? TellaTokens.textPrimary)
        : (contextColor ?? TellaTokens.textSecondary);

    final baseStyle = useSerif
        ? TellaType.prose(
            size: fontSize,
            height: lineHeight,
            color: baseColor,
          )
        : TextStyle(
            color: baseColor,
            fontSize: fontSize,
            height: lineHeight,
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
            TextSpan(
              text: text.substring(s, e),
              style: TextStyle(
                color: TellaTokens.textPrimary,
                backgroundColor: palette.accent.withAlpha(46),
                fontWeight: FontWeight.w600,
              ),
            ),
          );
        }
        cursor = e > cursor ? e : cursor;
      }
      if (cursor < text.length) {
        spans.add(TextSpan(text: text.substring(cursor)));
      }
      textWidget = Text.rich(
        TextSpan(style: baseStyle, children: spans),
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
      padding: const EdgeInsets.only(left: 12, top: 1, bottom: 1),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: palette.accent.withAlpha(190), width: 2),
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
  final double size;

  const GlassIconBtn({
    super.key,
    required this.icon,
    required this.onTap,
    this.iconColor,
    this.bgColor,
    this.tooltip,
    this.size = 32,
  });

  @override
  Widget build(BuildContext context) {
    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(TellaTokens.rControl),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bgColor ?? Colors.transparent,
          borderRadius: BorderRadius.circular(TellaTokens.rControl),
          border: bgColor != null
              ? Border.all(color: TellaTokens.hairlineStrong)
              : null,
        ),
        child: Icon(
          icon,
          size: 16.5,
          color: iconColor ?? TellaTokens.textSecondary,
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
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: subtle ? TellaTokens.surfaceInteractive : palette.accentSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: subtle
              ? TellaTokens.hairline
              : palette.accent.withAlpha(65),
        ),
      ),
      child: Text(
        text,
        style: TellaType.mono(
          size: 10.5,
          weight: FontWeight.w500,
          color: subtle ? TellaTokens.textSecondary : palette.accent,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}
