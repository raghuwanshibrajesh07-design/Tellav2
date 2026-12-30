import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_models.dart';
import '../services/rust_bridge.dart';
import '../theme/tella_theme.dart';

class _ReaderPalette {
  final Color bg;
  final Color chrome;
  final Color text;
  final Color textMuted;
  final Color hairline;
  final bool isGlass;

  const _ReaderPalette({
    required this.bg,
    required this.chrome,
    required this.text,
    required this.textMuted,
    required this.hairline,
    this.isGlass = false,
  });

  static _ReaderPalette forSurface(String id) {
    switch (id) {
      case 'oled':
        return const _ReaderPalette(
          bg: Color(0xFF000000),
          chrome: Color(0xEB050506),
          text: Color(0xFFDCDCE0),
          textMuted: Color(0xFF707078),
          hairline: Color(0x14FFFFFF),
        );
      case 'warm_ink':
        return const _ReaderPalette(
          bg: Color(0xFF191714),
          chrome: Color(0xEB151310),
          text: Color(0xFFDDD5C7),
          textMuted: Color(0xFF8C8273),
          hairline: Color(0x16E5D9C3),
        );
      case 'glass':
        return const _ReaderPalette(
          bg: Color(0xFF0C0A11),
          chrome: Color(0xDE14111C),
          text: Color(0xFFF3F0FA),
          textMuted: Color(0xFFA09BAE),
          hairline: Color(0x16FFFFFF),
          isGlass: true,
        );
      case 'graphite':
      default:
        return const _ReaderPalette(
          bg: Color(0xFF121316),
          chrome: Color(0xEB0E0F12),
          text: Color(0xFFE4E4E8),
          textMuted: Color(0xFF7E7F89),
          hairline: Color(0x12FFFFFF),
        );
    }
  }
}

class ChapterReaderScreen extends StatefulWidget {
  final TellaAccent palette;
  final AppSettings settings;
  final String bookId;
  final String bookPath;
  final String bookTag;
  final String bookTitle;
  final int initialChapterIndex;
  final int? initialMatchParagraphIndex;
  final double? initialScrollOffset;
  final List<String> keywords;
  final bool wholeWord;
  final List<SavedFolder> folders;
  final Future<void> Function(AppSettings updated)? onUpdateSettings;
  final Future<void> Function(ReadingProgress progress)? onSaveReadingProgress;
  final Future<SavedFolder> Function(String name)? onCreateFolder;
  final Future<void> Function({
    required String folderId,
    required String bookTag,
    required String chapterTitle,
    required List<SceneParagraph> paragraphs,
    required String note,
    String? highlightColor,
    String? sourceSceneId,
  })? onClipSave;

  const ChapterReaderScreen({
    super.key,
    required this.palette,
    required this.settings,
    this.bookId = '',
    required this.bookPath,
    required this.bookTag,
    required this.bookTitle,
    required this.initialChapterIndex,
    this.initialMatchParagraphIndex,
    this.initialScrollOffset,
    this.keywords = const [],
    this.wholeWord = true,
    this.folders = const [],
    this.onUpdateSettings,
    this.onSaveReadingProgress,
    this.onCreateFolder,
    this.onClipSave,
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
  Timer? _progressDebounce;

  late AppSettings _localSettings;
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

  bool _showChrome = true;
  bool _hasSelection = false;
  double _scrollProgress = 0.0;

  // Clip-to-Save state
  bool _clipMode = false;
  int? _clipStart;
  int? _clipEnd;
  final Map<int, String> _savedHighlights = {}; // paragraphIndex -> colorId

  @override
  void initState() {
    super.initState();
    _localSettings = widget.settings;
    _chapterIndex = widget.initialChapterIndex;
    _scrollCtrl.addListener(_onScroll);
    _loadChapter(
      _chapterIndex,
      targetMatchIndex: widget.initialMatchParagraphIndex,
      restoreOffset: widget.initialScrollOffset,
    );
  }

  @override
  void dispose() {
    _progressDebounce?.cancel();
    _persistProgressNow();
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    super.dispose();
  }

  bool get _isWindowed => _paragraphs.length > _largeChapterThreshold;

  String get _effectiveBookId =>
      widget.bookId.isNotEmpty ? widget.bookId : widget.bookPath;

  void _persistProgressNow() {
    if (widget.onSaveReadingProgress == null || _loading || _paragraphs.isEmpty) {
      return;
    }
    final offset = _scrollCtrl.hasClients ? _scrollCtrl.offset : 0.0;
    final entry = ReadingProgress(
      bookId: _effectiveBookId,
      bookPath: widget.bookPath,
      bookTag: widget.bookTag,
      bookTitle: widget.bookTitle,
      chapterIndex: _chapterIndex,
      totalChapters: _totalChapters,
      chapterTitle: _chapterTitle,
      scrollOffset: offset,
      progressRatio: _scrollProgress.clamp(0.0, 1.0),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    unawaited(widget.onSaveReadingProgress!(entry));
  }

  void _scheduleProgressSave() {
    _progressDebounce?.cancel();
    _progressDebounce = Timer(const Duration(milliseconds: 500), () {
      _persistProgressNow();
    });
  }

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
    if ((progress - _scrollProgress).abs() >= 0.008 && mounted) {
      setState(() => _scrollProgress = progress);
    }
    _scheduleProgressSave();
  }

  Future<void> _updateReaderSettings(AppSettings next) async {
    setState(() => _localSettings = next);
    if (widget.onUpdateSettings != null) {
      await widget.onUpdateSettings!(next);
    }
  }

  Future<void> _loadChapter(
    int index, {
    int? targetMatchIndex,
    double? restoreOffset,
  }) async {
    _persistProgressNow();
    setState(() {
      _loading = true;
      _error = null;
      _clipStart = null;
      _clipEnd = null;
      _clipMode = false;
      _savedHighlights.clear();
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
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      } else if (restoreOffset != null &&
          restoreOffset > 0 &&
          _scrollCtrl.hasClients) {
        final target = restoreOffset.clamp(
          0.0,
          _scrollCtrl.position.maxScrollExtent,
        );
        _scrollCtrl.jumpTo(target);
      } else if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(0);
      }
      _onScroll();
    });
  }

  void _toggleClipSelection(int pIdx) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_clipStart == null) {
        _clipStart = pIdx;
        _clipEnd = pIdx;
      } else if (_clipStart == pIdx && _clipEnd == pIdx) {
        _clipStart = null;
        _clipEnd = null;
      } else {
        final a = _clipStart!;
        final b = pIdx;
        _clipStart = a < b ? a : b;
        _clipEnd = a < b ? b : a;
      }
    });
  }

  bool _isParagraphClipped(int pIdx) {
    if (_clipStart == null || _clipEnd == null) return false;
    return pIdx >= _clipStart! && pIdx <= _clipEnd!;
  }

  Future<void> _showClipSaveSheet() async {
    if (_clipStart == null || _clipEnd == null || widget.onClipSave == null) {
      return;
    }
    final start = _clipStart!;
    final end = _clipEnd!;
    final selectedParas = <SceneParagraph>[];
    for (int i = start; i <= end; i++) {
      selectedParas.add(
        SceneParagraph(
          text: _paragraphs[i].text,
          isHit: true,
          highlights: _paragraphs[i].highlights,
        ),
      );
    }

    String? pickedColor = 'amber';
    String pickedFolderId =
        widget.folders.isNotEmpty ? widget.folders.first.id : '';
    final noteCtrl = TextEditingController();
    final newFolderCtrl = TextEditingController();
    bool creatingFolder = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF161320),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final count = end - start + 1;
            final p = widget.palette;
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 14,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withAlpha(50),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Text(
                          'Save Clip',
                          style: TextStyle(
                            color: p.accent,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: p.accentSoft.withAlpha(220),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.accent.withAlpha(70)),
                          ),
                          child: Text(
                            'CH ${_chapterIndex + 1} · ¶ ${start + 1}${count > 1 ? "–${end + 1}" : ""}',
                            style: TellaType.mono(
                              size: 11,
                              color: p.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'HIGHLIGHT INK',
                      style: TextStyle(
                        color: Colors.white.withAlpha(135),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _inkChip(
                          label: 'None',
                          color: null,
                          selected: pickedColor == null,
                          onTap: () => setSheetState(() => pickedColor = null),
                        ),
                        const SizedBox(width: 8),
                        _inkChip(
                          label: 'Amber',
                          color: TellaTokens.inkAmber,
                          selected: pickedColor == 'amber',
                          onTap: () => setSheetState(() => pickedColor = 'amber'),
                        ),
                        const SizedBox(width: 8),
                        _inkChip(
                          label: 'Rose',
                          color: TellaTokens.inkRose,
                          selected: pickedColor == 'rose',
                          onTap: () => setSheetState(() => pickedColor = 'rose'),
                        ),
                        const SizedBox(width: 8),
                        _inkChip(
                          label: 'Slate',
                          color: TellaTokens.inkSlate,
                          selected: pickedColor == 'slate',
                          onTap: () => setSheetState(() => pickedColor = 'slate'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: noteCtrl,
                      maxLines: 2,
                      style: const TextStyle(
                        color: Color(0xFFF3F0FA),
                        fontSize: 13.5,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Personal note (optional)',
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Text(
                          'FOLDER',
                          style: TextStyle(
                            color: Colors.white.withAlpha(135),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                          ),
                        ),
                        const Spacer(),
                        if (widget.onCreateFolder != null)
                          TextButton(
                            onPressed: () => setSheetState(
                              () => creatingFolder = !creatingFolder,
                            ),
                            child: Text(
                              creatingFolder ? 'Cancel' : '+ New Folder',
                              style: TextStyle(
                                color: p.accent,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (creatingFolder) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: newFolderCtrl,
                              autofocus: true,
                              style: const TextStyle(
                                color: Color(0xFFF3F0FA),
                                fontSize: 13.5,
                              ),
                              decoration: const InputDecoration(
                                hintText: 'Folder name',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: p.accent,
                              foregroundColor: p.onAccent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: () async {
                              final name = newFolderCtrl.text.trim();
                              if (name.isEmpty || widget.onCreateFolder == null) {
                                return;
                              }
                              final folder = await widget.onCreateFolder!(name);
                              setSheetState(() {
                                pickedFolderId = folder.id;
                                creatingFolder = false;
                              });
                            },
                            child: const Text('Add'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (widget.folders.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: widget.folders.map((f) {
                          final sel = f.id == pickedFolderId;
                          return ChoiceChip(
                            label: Text(f.name),
                            selected: sel,
                            selectedColor: p.accentSoft.withAlpha(240),
                            backgroundColor: Colors.white.withAlpha(10),
                            labelStyle: TextStyle(
                              color: sel ? p.accent : const Color(0xFFD5D0E2),
                              fontSize: 12.5,
                              fontWeight:
                                  sel ? FontWeight.w700 : FontWeight.w500,
                            ),
                            side: BorderSide(
                              color: sel
                                  ? p.accent.withAlpha(160)
                                  : Colors.white.withAlpha(22),
                            ),
                            onSelected: (_) =>
                                setSheetState(() => pickedFolderId = f.id),
                          );
                        }).toList(),
                      ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          foregroundColor: p.onAccent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        onPressed: () async {
                          String folderId = pickedFolderId;
                          if (folderId.isEmpty && widget.onCreateFolder != null) {
                            final f = await widget.onCreateFolder!('Clips');
                            folderId = f.id;
                          }
                          await widget.onClipSave!(
                            folderId: folderId,
                            bookTag: widget.bookTag,
                            chapterTitle: _chapterTitle,
                            paragraphs: selectedParas,
                            note: noteCtrl.text.trim(),
                            highlightColor: pickedColor,
                            sourceSceneId:
                                '${_effectiveBookId}_${_chapterIndex}_p${start}_$end',
                          );
                          HapticFeedback.selectionClick();
                          if (!mounted) return;
                          setState(() {
                            if (pickedColor != null) {
                              for (int i = start; i <= end; i++) {
                                _savedHighlights[i] = pickedColor!;
                              }
                            }
                            _clipStart = null;
                            _clipEnd = null;
                            _clipMode = false;
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Clip saved')),
                          );
                        },
                        child: const Text(
                          'Save to Archive',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _inkChip({
    required String label,
    required Color? color,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? (color?.withAlpha(46) ?? widget.palette.accentSoft.withAlpha(220))
                : Colors.white.withAlpha(10),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected
                  ? (color ?? widget.palette.accent)
                  : Colors.white.withAlpha(22),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (color != null) ...[
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  color: selected
                      ? const Color(0xFFF6F4FC)
                      : const Color(0xFFD5D0E2),
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showTypographySheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final s = _localSettings;
            final p = widget.palette;

            void apply(AppSettings next) {
              setSheetState(() {});
              _updateReaderSettings(next);
            }

            return ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF161320).withAlpha(235),
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(24)),
                    border: Border(
                      top: BorderSide(color: Colors.white.withAlpha(26)),
                    ),
                  ),
                  padding: EdgeInsets.fromLTRB(
                    20,
                    14,
                    20,
                    MediaQuery.of(ctx).padding.bottom + 20,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white.withAlpha(50),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'SURFACE',
                        style: TextStyle(
                          color: Colors.white.withAlpha(135),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _surfaceChip(
                            id: 'glass',
                            label: 'Glass',
                            swatch: p.accentSoft.withAlpha(210),
                            current: s.readerSurface,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              apply(s.copyWith(readerSurface: 'glass'));
                            },
                          ),
                          const SizedBox(width: 8),
                          _surfaceChip(
                            id: 'oled',
                            label: 'OLED',
                            swatch: const Color(0xFF000000),
                            current: s.readerSurface,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              apply(s.copyWith(readerSurface: 'oled'));
                            },
                          ),
                          const SizedBox(width: 8),
                          _surfaceChip(
                            id: 'graphite',
                            label: 'Graphite',
                            swatch: const Color(0xFF121316),
                            current: s.readerSurface,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              apply(s.copyWith(readerSurface: 'graphite'));
                            },
                          ),
                          const SizedBox(width: 8),
                          _surfaceChip(
                            id: 'warm_ink',
                            label: 'Warm Ink',
                            swatch: const Color(0xFF191714),
                            current: s.readerSurface,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              apply(s.copyWith(readerSurface: 'warm_ink'));
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Text(
                            'TYPEFACE',
                            style: TextStyle(
                              color: Colors.white.withAlpha(135),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.1,
                            ),
                          ),
                          const Spacer(),
                          _typeToggleBtn(
                            label: 'Literata',
                            serif: true,
                            active: s.readerUseSerif,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              apply(s.copyWith(readerUseSerif: true));
                            },
                          ),
                          const SizedBox(width: 8),
                          _typeToggleBtn(
                            label: 'System',
                            serif: false,
                            active: !s.readerUseSerif,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              apply(s.copyWith(readerUseSerif: false));
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _sliderRow(
                        label: 'Font size',
                        valueLabel: '${s.readerFontSize.toStringAsFixed(0)} sp',
                        value: s.readerFontSize.clamp(14.0, 24.0),
                        min: 14.0,
                        max: 24.0,
                        onChanged: (v) => apply(s.copyWith(readerFontSize: v)),
                      ),
                      _sliderRow(
                        label: 'Line height',
                        valueLabel: s.readerLineHeight.toStringAsFixed(2),
                        value: s.readerLineHeight.clamp(1.45, 1.9),
                        min: 1.45,
                        max: 1.9,
                        onChanged: (v) =>
                            apply(s.copyWith(readerLineHeight: v)),
                      ),
                      _sliderRow(
                        label: 'Margin',
                        valueLabel: '${s.readerHorizontalMargin.round()} px',
                        value: s.readerHorizontalMargin.clamp(16.0, 32.0),
                        min: 16.0,
                        max: 32.0,
                        onChanged: (v) =>
                            apply(s.copyWith(readerHorizontalMargin: v)),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _surfaceChip({
    required String id,
    required String label,
    required Color swatch,
    required String current,
    required VoidCallback onTap,
  }) {
    final active = current == id;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: swatch,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: active ? widget.palette.accent : Colors.white.withAlpha(28),
              width: active ? 1.5 : 1,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: active ? widget.palette.accent : const Color(0xFFD5D0E2),
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _typeToggleBtn({
    required String label,
    required bool serif,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active
              ? widget.palette.accentSoft.withAlpha(240)
              : Colors.white.withAlpha(10),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: active
                ? widget.palette.accent.withAlpha(160)
                : Colors.white.withAlpha(22),
          ),
        ),
        child: Text(
          label,
          style: serif
              ? TellaType.prose(
                  size: 13,
                  height: 1.1,
                  color: active
                      ? widget.palette.accent
                      : const Color(0xFFD5D0E2),
                  weight: FontWeight.w600,
                )
              : TextStyle(
                  fontSize: 13,
                  color: active
                      ? widget.palette.accent
                      : const Color(0xFFD5D0E2),
                  fontWeight: FontWeight.w600,
                ),
        ),
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Color(0xFFD5D0E2),
                fontSize: 13,
              ),
            ),
            const Spacer(),
            Text(
              valueLabel,
              style: TellaType.mono(
                size: 11.5,
                color: widget.palette.accent,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: widget.palette.accent,
            inactiveTrackColor: Colors.white.withAlpha(24),
            thumbColor: widget.palette.accent,
          ),
          child: Slider(
            value: value,
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }

  Widget _buildGlassWallpaper() {
    final p = widget.palette;
    final wp = _localSettings.wallpaperPath;
    if (wp == null || !File(wp).existsSync()) {
      return Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0.0, -0.85),
            radius: 1.15,
            colors: [
              p.accentSoft.withAlpha(110),
              p.bgBase,
            ],
          ),
        ),
      );
    }
    final img = Image.file(
      File(wp),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        _localSettings.wallpaperBlur > 0.2
            ? ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: _localSettings.wallpaperBlur,
                  sigmaY: _localSettings.wallpaperBlur,
                ),
                child: img,
              )
            : img,
        Container(
          color: p.bgBase.withAlpha(
            (_localSettings.wallpaperDim.clamp(0.42, 0.94) * 255).round(),
          ),
        ),
      ],
    );
  }

  Widget _buildParagraph(int pIdx, SceneParagraph para, _ReaderPalette rp) {
    final p = widget.palette;
    final isMatchedTarget = _highlightParagraphIndex == pIdx;
    final isClipSelected = _isParagraphClipped(pIdx);
    final savedInkId = _savedHighlights[pIdx];
    final savedInkColor = TellaTokens.highlightColorById(savedInkId);

    final baseStyle = _localSettings.readerUseSerif
        ? TellaType.prose(
            size: _localSettings.readerFontSize,
            height: _localSettings.readerLineHeight,
            color: rp.text,
          )
        : TextStyle(
            color: rp.text,
            fontSize: _localSettings.readerFontSize,
            height: _localSettings.readerLineHeight,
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
                backgroundColor:
                    p.accentStrong.withAlpha(isMatchedTarget ? 105 : 78),
                fontWeight: FontWeight.w700,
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

    Color? bgTint;
    Color? borderLeft;
    if (isClipSelected) {
      bgTint = p.accentSoft.withAlpha(140);
      borderLeft = p.accent;
    } else if (savedInkColor != null) {
      bgTint = savedInkColor.withAlpha(32);
      borderLeft = savedInkColor.withAlpha(220);
    } else if (isMatchedTarget) {
      bgTint = p.accentSoft.withAlpha(95);
      borderLeft = p.accent.withAlpha(210);
    }

    Widget content = Container(
      key: isMatchedTarget ? _matchKey : null,
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: borderLeft != null
          ? const EdgeInsets.fromLTRB(12, 6, 8, 6)
          : EdgeInsets.zero,
      decoration: borderLeft != null
          ? BoxDecoration(
              color: bgTint,
              borderRadius: BorderRadius.circular(4),
              border: Border(left: BorderSide(color: borderLeft, width: 2.5)),
            )
          : null,
      child: textWidget,
    );

    if (_clipMode) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggleClipSelection(pIdx),
        child: content,
      );
    }

    return content;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final rp = _ReaderPalette.forSurface(_localSettings.readerSurface);
    final topPad = MediaQuery.of(context).padding.top;
    final bottomPad = MediaQuery.of(context).padding.bottom;
    final hasPrev = _chapterIndex > 0 && !_loading;
    final hasNext = _chapterIndex + 1 < _totalChapters && !_loading;
    final pct = (_scrollProgress * 100).round();
    final visibleCount = (_windowEnd - _windowStart).clamp(0, _paragraphs.length);
    final hasClipSelection = _clipStart != null && _clipEnd != null;

    final bodyContent = _loading
        ? Center(
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: p.accent,
            ),
          )
        : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: rp.textMuted, fontSize: 13.5),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: rp.text,
                          side: BorderSide(color: rp.hairline),
                        ),
                        onPressed: () => _loadChapter(_chapterIndex),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            : GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  if (_clipMode || _hasSelection) return;
                  HapticFeedback.selectionClick();
                  setState(() => _showChrome = !_showChrome);
                },
                child: SelectionArea(
                  onSelectionChanged: (content) {
                    final active = (content?.plainText ?? '').isNotEmpty;
                    if (active != _hasSelection && mounted) {
                      setState(() => _hasSelection = active);
                    }
                  },
                  child: SingleChildScrollView(
                    controller: _scrollCtrl,
                    padding: EdgeInsets.fromLTRB(
                      _localSettings.readerHorizontalMargin,
                      topPad + 76,
                      _localSettings.readerHorizontalMargin,
                      bottomPad + 84,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.bookTag.isNotEmpty
                              ? '${widget.bookTag} · CH ${_chapterIndex + 1}'
                              : 'CH ${_chapterIndex + 1}',
                          style: TellaType.mono(
                            size: 11,
                            color: rp.textMuted,
                            letterSpacing: 0.7,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _chapterTitle,
                          style: _localSettings.readerUseSerif
                              ? TellaType.prose(
                                  size: (_localSettings.readerFontSize + 5.5)
                                      .clamp(20, 30),
                                  height: 1.24,
                                  color: rp.text,
                                  weight: FontWeight.w600,
                                )
                              : TellaType.header(
                                  size: (_localSettings.readerFontSize + 5)
                                      .clamp(20, 28),
                                  color: rp.text,
                                ),
                        ),
                        const SizedBox(height: 24),
                        if (_windowStart > 0)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 18),
                            child: SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: rp.textMuted,
                                  side: BorderSide(color: rp.hairline),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      TellaTokens.rControl,
                                    ),
                                  ),
                                ),
                                onPressed: () => setState(() {
                                  _windowStart =
                                      (_windowStart - _windowExpandStep)
                                          .clamp(0, _paragraphs.length);
                                }),
                                child: Text(
                                  'Load earlier ($_windowStart paragraphs)',
                                  style: TellaType.mono(
                                    size: 11.5,
                                    color: rp.text,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        for (int i = 0; i < visibleCount; i++)
                          _buildParagraph(
                            _windowStart + i,
                            _paragraphs[_windowStart + i],
                            rp,
                          ),
                        if (_windowEnd < _paragraphs.length)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: rp.textMuted,
                                  side: BorderSide(color: rp.hairline),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      TellaTokens.rControl,
                                    ),
                                  ),
                                ),
                                onPressed: () => setState(() {
                                  _windowEnd = (_windowEnd + _windowExpandStep)
                                      .clamp(0, _paragraphs.length);
                                }),
                                child: Text(
                                  'Load more (${_paragraphs.length - _windowEnd} paragraphs)',
                                  style: TellaType.mono(
                                    size: 11.5,
                                    color: rp.text,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );

    return Scaffold(
      backgroundColor: rp.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (rp.isGlass) _buildGlassWallpaper() else Container(color: rp.bg),

          bodyContent,

          // Disappearing Top Header Chrome
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_showChrome,
              child: AnimatedOpacity(
                opacity: _showChrome ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: rp.isGlass ? 16 : 0,
                      sigmaY: rp.isGlass ? 16 : 0,
                    ),
                    child: Container(
                      padding: EdgeInsets.fromLTRB(4, topPad + 4, 8, 8),
                      decoration: BoxDecoration(
                        color: rp.chrome,
                        border: Border(bottom: BorderSide(color: rp.hairline)),
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Back',
                            onPressed: () {
                              _persistProgressNow();
                              Navigator.of(context).pop();
                            },
                            icon: Icon(
                              Icons.arrow_back_rounded,
                              size: 21,
                              color: rp.text,
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _chapterTitle.isNotEmpty
                                      ? _chapterTitle
                                      : widget.bookTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: rp.text,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                if (_totalChapters > 0)
                                  Text(
                                    'CH ${_chapterIndex + 1}/$_totalChapters · $pct%',
                                    style: TellaType.mono(
                                      size: 10.5,
                                      color: p.accent,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (widget.onClipSave != null)
                            IconButton(
                              tooltip:
                                  _clipMode ? 'Exit clip mode' : 'Clip paragraphs',
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _clipMode = !_clipMode;
                                  if (!_clipMode) {
                                    _clipStart = null;
                                    _clipEnd = null;
                                  }
                                });
                              },
                              icon: Icon(
                                _clipMode
                                    ? Icons.bookmark_added_rounded
                                    : Icons.bookmark_add_outlined,
                                size: 20,
                                color: _clipMode ? p.accent : rp.textMuted,
                              ),
                            ),
                          TextButton(
                            onPressed: _showTypographySheet,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(40, 36),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            child: Text(
                              'Aa',
                              style: TellaType.prose(
                                size: 16,
                                height: 1.0,
                                color: p.accent,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Clip mode action bar (dark glass)
          if (_clipMode)
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomPad + 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF14111C).withAlpha(228),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: p.accent.withAlpha(90)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            hasClipSelection
                                ? '${_clipEnd! - _clipStart! + 1} paragraph${_clipEnd == _clipStart ? "" : "s"} selected'
                                : 'Tap paragraph to clip range',
                            style: const TextStyle(
                              color: Color(0xFFF6F4FC),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _clipMode = false;
                            _clipStart = null;
                            _clipEnd = null;
                          }),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.accent,
                            foregroundColor: p.onAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed:
                              hasClipSelection ? _showClipSaveSheet : null,
                          child: const Text(
                            'Save',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Disappearing Bottom Chapter Navigation Chrome
          if (!_clipMode)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !_showChrome,
                child: AnimatedOpacity(
                  opacity: _showChrome ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(
                        sigmaX: rp.isGlass ? 16 : 0,
                        sigmaY: rp.isGlass ? 16 : 0,
                      ),
                      child: Container(
                        padding: EdgeInsets.fromLTRB(12, 8, 12, bottomPad + 10),
                        decoration: BoxDecoration(
                          color: rp.chrome,
                          border: Border(top: BorderSide(color: rp.hairline)),
                        ),
                        child: Row(
                          children: [
                            TextButton.icon(
                              onPressed: hasPrev
                                  ? () {
                                      HapticFeedback.selectionClick();
                                      _loadChapter(_chapterIndex - 1);
                                    }
                                  : null,
                              icon: Icon(
                                Icons.chevron_left_rounded,
                                size: 18,
                                color: hasPrev ? p.accent : rp.textMuted,
                              ),
                              label: Text(
                                'Prev',
                                style: TextStyle(
                                  color: hasPrev ? rp.text : rp.textMuted,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              _totalChapters > 0
                                  ? '${_chapterIndex + 1} / $_totalChapters'
                                  : '—',
                              style: TellaType.mono(
                                size: 11.5,
                                color: rp.textMuted,
                              ),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              onPressed: hasNext
                                  ? () {
                                      HapticFeedback.selectionClick();
                                      _loadChapter(_chapterIndex + 1);
                                    }
                                  : null,
                              label: Text(
                                'Next',
                                style: TextStyle(
                                  color: hasNext ? rp.text : rp.textMuted,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              icon: Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: hasNext ? p.accent : rp.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Minimal pinned 2px progress bar at the very bottom edge
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              value: _loading ? null : _scrollProgress,
              minHeight: 2,
              backgroundColor: Colors.transparent,
              valueColor: AlwaysStoppedAnimation<Color>(p.accent.withAlpha(180)),
            ),
          ),
        ],
      ),
    );
  }
}
