import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../services/rust_bridge.dart';
import '../theme/tella_theme.dart';
import '../widgets/scene_widgets.dart';

class ChapterReaderScreen extends StatefulWidget {
  final TellaAccent palette;
  final AppSettings settings;
  final String bookPath;
  final String bookTag;
  final String bookTitle;
  final int initialChapterIndex;
  final int initialMatchParagraphIndex;
  final List<String> keywords;
  final bool wholeWord;

  const ChapterReaderScreen({
    super.key,
    required this.palette,
    required this.settings,
    required this.bookPath,
    required this.bookTag,
    required this.bookTitle,
    required this.initialChapterIndex,
    required this.initialMatchParagraphIndex,
    this.keywords = const [],
    this.wholeWord = true,
  });

  @override
  State<ChapterReaderScreen> createState() => _ChapterReaderScreenState();
}

class _ChapterReaderScreenState extends State<ChapterReaderScreen> {
  static const int _largeChapterThreshold = 600;
  static const int _windowBefore = 100;
  static const int _windowAfter = 140;
  static const int _windowExpandStep = 200;

  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _matchKey = GlobalKey();

  bool _loading = true;
  String? _error;
  late int _chapterIndex;
  int _totalChapters = 0;
  String _chapterTitle = '';
  List<SceneParagraph> _paragraphs = const [];
  int? _highlightParagraphIndex;

  // Windowed rendering range for huge unsplit chapters (> 600 paragraphs)
  int _windowStart = 0;
  int _windowEnd = 0;

  double _fontSize = 15.5;
  double _scrollProgress = 0.0;

  @override
  void initState() {
    super.initState();
    _chapterIndex = widget.initialChapterIndex;
    _scrollCtrl.addListener(_onScroll);
    _loadChapter(
      _chapterIndex,
      targetMatchIndex: widget.initialMatchParagraphIndex,
    );
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    super.dispose();
  }

  bool get _isWindowed => _paragraphs.length > _largeChapterThreshold;

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _paragraphs.isEmpty) return;
    final pos = _scrollCtrl.position;
    final max = pos.maxScrollExtent;
    final localRatio = max <= 0 ? 1.0 : (pos.pixels / max).clamp(0.0, 1.0);
    double progress = localRatio;
    if (_isWindowed) {
      final total = _paragraphs.length;
      final span = (_windowEnd - _windowStart).clamp(1, total);
      progress = ((_windowStart + localRatio * span) / total).clamp(0.0, 1.0);
    }
    if ((progress - _scrollProgress).abs() >= 0.01 && mounted) {
      setState(() => _scrollProgress = progress);
    }
  }

  Future<void> _loadChapter(int index, {int? targetMatchIndex}) async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final data = await RustBridge.getChapter(
      path: widget.bookPath,
      chapterIndex: index,
      keywords: widget.keywords,
      wholeWord: widget.wholeWord,
    );

    if (!mounted) return;
    if (!data.ok) {
      setState(() {
        _loading = false;
        _error = data.error ?? 'Failed to load chapter.';
      });
      return;
    }

    final total = data.paragraphs.length;
    final clampedMatch = (targetMatchIndex != null && total > 0)
        ? targetMatchIndex.clamp(0, total - 1)
        : null;

    int winStart = 0;
    int winEnd = total;
    if (total > _largeChapterThreshold) {
      final anchor = clampedMatch ?? 0;
      winStart = (anchor - _windowBefore).clamp(0, total);
      winEnd = (anchor + _windowAfter).clamp(0, total);
      if (winEnd <= winStart) {
        winEnd = total.clamp(0, _windowAfter);
      }
    }

    setState(() {
      _chapterIndex = data.chapterIndex;
      _totalChapters = data.totalChapters;
      _chapterTitle = data.chapterTitle.isNotEmpty
          ? data.chapterTitle
          : 'Chapter ${data.chapterIndex + 1}';
      _paragraphs = data.paragraphs;
      _highlightParagraphIndex = clampedMatch;
      _windowStart = winStart;
      _windowEnd = winEnd;
      _loading = false;
      _scrollProgress = clampedMatch != null && total > 0
          ? (clampedMatch / total).clamp(0.0, 1.0)
          : 0.0;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (clampedMatch != null && _matchKey.currentContext != null) {
        Scrollable.ensureVisible(
          _matchKey.currentContext!,
          alignment: 0.16,
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
        );
      } else if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(0);
      }
      _onScroll();
    });
  }

  void _loadEarlier() {
    setState(() {
      _windowStart = (_windowStart - _windowExpandStep).clamp(0, _paragraphs.length);
    });
  }

  void _loadMore() {
    setState(() {
      _windowEnd = (_windowEnd + _windowExpandStep).clamp(0, _paragraphs.length);
    });
  }

  Widget _buildBackground(TellaAccent palette) {
    final wp = widget.settings.wallpaperPath;
    final hasWp = wp != null && File(wp).existsSync();

    if (hasWp) {
      final img = Image.file(
        File(wp),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          widget.settings.wallpaperBlur > 0.2
              ? ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: widget.settings.wallpaperBlur,
                    sigmaY: widget.settings.wallpaperBlur,
                  ),
                  child: img,
                )
              : img,
          Container(
            color: palette.bgBase.withAlpha(
              (widget.settings.wallpaperDim * 255).round(),
            ),
          ),
        ],
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: palette.bgBase,
        gradient: RadialGradient(
          center: const Alignment(0.0, -0.85),
          radius: 1.15,
          colors: [
            palette.accentSoft.withAlpha(110),
            palette.bgBase,
          ],
        ),
      ),
    );
  }

  Widget _buildParagraph(int pIdx, SceneParagraph para, TellaAccent p) {
    final isMatchedTarget = _highlightParagraphIndex == pIdx;
    final baseColor = isMatchedTarget
        ? const Color(0xFFF8F5FF)
        : (para.isHit ? const Color(0xFFF3F0FA) : const Color(0xFFDAD5E8));

    final baseStyle = TextStyle(
      color: baseColor,
      fontSize: _fontSize,
      height: 1.62,
      fontWeight: FontWeight.w400,
    );

    Widget textWidget;
    if (para.highlights.isEmpty) {
      textWidget = Text(para.text, style: baseStyle);
    } else {
      final spans = <InlineSpan>[];
      final text = para.text;
      final sorted = [...para.highlights]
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
                backgroundColor: p.accentStrong.withAlpha(isMatchedTarget ? 115 : 82),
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
      textWidget = Text.rich(TextSpan(style: baseStyle, children: spans));
    }

    if (!isMatchedTarget) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: textWidget,
      );
    }

    return Container(
      key: _matchKey,
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: p.accentSoft.withAlpha(140),
        borderRadius: BorderRadius.circular(12),
        border: Border(
          left: BorderSide(color: p.accent, width: 3.2),
        ),
      ),
      child: textWidget,
    );
  }

  Widget _buildFontBtn({
    required String label,
    required VoidCallback? onTap,
    required TellaAccent p,
  }) {
    final enabled = onTap != null;
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withAlpha(enabled ? 16 : 8),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: Colors.white.withAlpha(enabled ? 24 : 12)),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: enabled ? const Color(0xFFF0ECF8) : Colors.white.withAlpha(80),
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final topPad = MediaQuery.of(context).padding.top;
    final bottomPad = MediaQuery.of(context).padding.bottom;
    final hasPrev = _chapterIndex > 0 && !_loading;
    final hasNext = _chapterIndex + 1 < _totalChapters && !_loading;
    final pct = (_scrollProgress * 100).round();

    final visibleCount = (_windowEnd - _windowStart).clamp(0, _paragraphs.length);

    return Scaffold(
      backgroundColor: p.bgBase,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildBackground(p),
          Column(
            children: [
              // Top Glass Header
              ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    padding: EdgeInsets.fromLTRB(6, topPad + 6, 12, 0),
                    decoration: BoxDecoration(
                      color: const Color(0xFF14111C).withAlpha(218),
                      border: Border(
                        bottom: BorderSide(color: Colors.white.withAlpha(18)),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              tooltip: 'Back',
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Color(0xFFF6F4FC),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (widget.bookTag.isNotEmpty) ...[
                                        TagPill(text: widget.bookTag, palette: p),
                                        const SizedBox(width: 7),
                                      ],
                                      Expanded(
                                        child: Text(
                                          _chapterTitle.isNotEmpty
                                              ? _chapterTitle
                                              : widget.bookTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFFF6F4FC),
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _totalChapters > 0
                                        ? 'Ch ${_chapterIndex + 1} / $_totalChapters • $pct%'
                                        : 'Loading chapter...',
                                    style: TextStyle(
                                      color: Colors.white.withAlpha(140),
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            _buildFontBtn(
                              label: 'A-',
                              p: p,
                              onTap: _fontSize > 12.5
                                  ? () => setState(() => _fontSize = (_fontSize - 1.0).clamp(12.5, 22.0))
                                  : null,
                            ),
                            const SizedBox(width: 5),
                            _buildFontBtn(
                              label: 'A+',
                              p: p,
                              onTap: _fontSize < 22.0
                                  ? () => setState(() => _fontSize = (_fontSize + 1.0).clamp(12.5, 22.0))
                                  : null,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: _loading ? null : _scrollProgress,
                            minHeight: 2.5,
                            backgroundColor: Colors.white.withAlpha(18),
                            valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Body
              Expanded(
                child: _loading
                    ? Center(child: CircularProgressIndicator(color: p.accent))
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 32),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.error_outline_rounded,
                                    size: 40,
                                    color: p.accent.withAlpha(185),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _error!,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white.withAlpha(180),
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: p.accent,
                                      foregroundColor: p.onAccent,
                                    ),
                                    onPressed: () => _loadChapter(_chapterIndex),
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : SelectionArea(
                            child: SingleChildScrollView(
                              controller: _scrollCtrl,
                              padding: const EdgeInsets.fromLTRB(18, 18, 18, 30),
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(18, 20, 18, 12),
                                decoration: BoxDecoration(
                                  color: p.cardBase.withAlpha(202),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: Colors.white.withAlpha(20),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _chapterTitle,
                                      style: TextStyle(
                                        color: p.accent,
                                        fontSize: (_fontSize + 4.5).clamp(18, 26),
                                        fontWeight: FontWeight.w800,
                                        height: 1.28,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      widget.bookTitle,
                                      style: TextStyle(
                                        color: Colors.white.withAlpha(135),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                    const SizedBox(height: 18),
                                    if (_windowStart > 0)
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 16),
                                        child: SizedBox(
                                          width: double.infinity,
                                          child: OutlinedButton.icon(
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: p.accent,
                                              side: BorderSide(
                                                color: p.accent.withAlpha(105),
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(12),
                                              ),
                                            ),
                                            onPressed: _loadEarlier,
                                            icon: const Icon(Icons.expand_less_rounded),
                                            label: Text(
                                              'Load Earlier ($_windowStart paragraphs above)',
                                            ),
                                          ),
                                        ),
                                      ),
                                    for (int i = 0; i < visibleCount; i++)
                                      _buildParagraph(
                                        _windowStart + i,
                                        _paragraphs[_windowStart + i],
                                        p,
                                      ),
                                    if (_windowEnd < _paragraphs.length)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 6, bottom: 8),
                                        child: SizedBox(
                                          width: double.infinity,
                                          child: OutlinedButton.icon(
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: p.accent,
                                              side: BorderSide(
                                                color: p.accent.withAlpha(105),
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(12),
                                              ),
                                            ),
                                            onPressed: _loadMore,
                                            icon: const Icon(Icons.expand_more_rounded),
                                            label: Text(
                                              'Load More (${_paragraphs.length - _windowEnd} paragraphs remaining)',
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
              ),

              // Bottom Glass Chapter Navigation Bar
              ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    padding: EdgeInsets.fromLTRB(14, 10, 14, bottomPad + 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF14111C).withAlpha(224),
                      border: Border(
                        top: BorderSide(color: Colors.white.withAlpha(18)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: hasPrev
                                  ? const Color(0xFFF3F0FA)
                                  : Colors.white.withAlpha(70),
                              side: BorderSide(
                                color: Colors.white.withAlpha(hasPrev ? 30 : 12),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: hasPrev
                                ? () => _loadChapter(_chapterIndex - 1)
                                : null,
                            child: const Text(
                              '← Prev Chapter',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            _totalChapters > 0
                                ? '${_chapterIndex + 1} / $_totalChapters'
                                : '—',
                            style: TextStyle(
                              color: p.accent,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: hasNext
                                  ? const Color(0xFFF3F0FA)
                                  : Colors.white.withAlpha(70),
                              side: BorderSide(
                                color: Colors.white.withAlpha(hasNext ? 30 : 12),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: hasNext
                                ? () => _loadChapter(_chapterIndex + 1)
                                : null,
                            child: const Text(
                              'Next Chapter →',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
