import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../theme/tella_theme.dart';

class HighlightedParagraph extends StatelessWidget {
  final SceneParagraph paragraph;
  final TellaAccent palette;
  final double fontSize;
  final double lineHeight;
  final bool useSerif;

  const HighlightedParagraph({
    super.key,
    required this.paragraph,
    required this.palette,
    this.fontSize = 14.5,
    this.lineHeight = 1.55,
    this.useSerif = false,
  });

  @override
  Widget build(BuildContext context) {
    final baseColor = paragraph.isHit
        ? const Color(0xFFF3F0FA)
        : const Color(0xFFA09BAE);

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
            fontWeight: FontWeight.w400,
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
                color: const Color(0xFFFDFBFF),
                backgroundColor: palette.accentStrong.withAlpha(88),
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
  final double size;

  const GlassIconBtn({
    super.key,
    required this.icon,
    required this.onTap,
    this.iconColor,
    this.bgColor,
    this.tooltip,
    this.size = 34,
  });

  @override
  Widget build(BuildContext context) {
    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: size,
        height: size,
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
  final bool active;

  const TagPill({
    super.key,
    required this.text,
    required this.palette,
    this.subtle = false,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color border;
    final Color fg;
    if (active) {
      bg = palette.accentSoft.withAlpha(240);
      border = palette.accent.withAlpha(165);
      fg = palette.accent;
    } else if (subtle) {
      bg = Colors.white.withAlpha(14);
      border = Colors.white.withAlpha(22);
      fg = const Color(0xFFD1CCE0);
    } else {
      bg = palette.accentSoft.withAlpha(220);
      border = palette.accent.withAlpha(65);
      fg = palette.accent;
    }

    return Container(
      constraints: const BoxConstraints(minWidth: 38, maxWidth: 112),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: fg,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}
