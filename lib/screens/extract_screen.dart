import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_models.dart';
import '../services/rust_bridge.dart';
import '../services/storage_service.dart';
import '../theme/tella_theme.dart';
import '../widgets/scene_widgets.dart';
import 'chapter_reader_screen.dart';

class ExtractScreen extends StatefulWidget {
  final TellaAccent palette;
  final AppSettings settings;
  final List<LibraryBook> books;
  final List<SavedFolder> folders;
  final Set<String> savedSourceSceneIds;
  final Future<void> Function(ExtractedScene scene, String folderId, String note)
      onSaveScene;
  final Future<void> Function({
    required String folderId,
    required String bookTag,
    required String chapterTitle,
    required List<SceneParagraph> paragraphs,
    required String note,
    String? highlightColor,
    String? sourceSceneId,
  }) onClipSave;
  final Future<SavedFolder> Function(String name) onCreateFolder;
  final Future<void> Function(AppSettings updated) onUpdateSettings;
  final Future<void> Function(ReadingProgress progress) onSaveReadingProgress;
  final VoidCallback onJumpToLibrary;

  const ExtractScreen({
    super.key,
    required this.palette,
    required this.settings,
    required this.books,
    required this.folders,
    required this.savedSourceSceneIds,
    required this.onSaveScene,
    required this.onClipSave,
    required this.onCreateFolder,
    required this.onUpdateSettings,
    required this.onSaveReadingProgress,
    required this.onJumpToLibrary,
  });

  @override
  State<ExtractScreen> createState() => _ExtractScreenState();
}

class _ExtractScreenState extends State<ExtractScreen> {
  final TextEditingController _queryController =
      TextEditingController(text: 'Satella');
  bool _satellaPreset = false;
  bool _dialogueOnly = false;
  bool _wholeWord = true;
  String? _selectedBookId;
  bool _isSearching = false;
  ExtractionResult? _result;
  List<String> _lastKeywords = const [];
  bool _lastWholeWord = true;
  final Set<String> _dismissedIds = {};
  bool _compactMode = false;

  // Chapter density bar selection filter
  String? _densityBookId;
  int? _densityChapterFilter;

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  List<LibraryBook> get _activeBooks {
    final enabled = widget.books.where((b) => b.enabled).toList();
    if (_selectedBookId == null) return enabled;
    final filtered = enabled.where((b) => b.id == _selectedBookId).toList();
    return filtered.isEmpty ? enabled : filtered;
  }

  String _resolveBookPath(ExtractedScene scene) {
    if (scene.bookPath.isNotEmpty) return scene.bookPath;
    for (final b in widget.books) {
      if (b.id == scene.bookId) return b.filePath;
    }
    return '';
  }

  void _openChapterReader(ExtractedScene scene) {
    final path = _resolveBookPath(scene);
    if (path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Source volume not found in library.')),
      );
      return;
    }
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChapterReaderScreen(
          palette: widget.palette,
          settings: widget.settings,
          bookId: scene.bookId,
          bookPath: path,
          bookTag: scene.bookTag,
          bookTitle: scene.bookTitle,
          initialChapterIndex: scene.chapterIndex,
          initialMatchParagraphIndex: scene.matchParagraphIndex,
          keywords: _lastKeywords,
          wholeWord: _lastWholeWord,
          folders: widget.folders,
          onUpdateSettings: widget.onUpdateSettings,
          onSaveReadingProgress: widget.onSaveReadingProgress,
          onCreateFolder: widget.onCreateFolder,
          onClipSave: widget.onClipSave,
        ),
      ),
    );
  }

  Future<void> _runSearch() async {
    FocusScope.of(context).unfocus();
    final targetBooks = _activeBooks;
    if (targetBooks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Import a volume in Library first.')),
      );
      return;
    }

    final rawQuery = _satellaPreset
        ? widget.settings.satellaPreset
        : _queryController.text.trim();

    if (rawQuery.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a query to search.')),
      );
      return;
    }

    final hasOps = rawQuery.contains('"') ||
        rawQuery.startsWith('-') ||
        rawQuery.contains(' -') ||
        RegExp(r'(?:^|\s)~\d+(?:\s|$)').hasMatch(rawQuery) ||
        RegExp(r'(?:^|\s)(?:AND|OR)(?:\s|$)', caseSensitive: false)
            .hasMatch(rawQuery);

    final keywords = hasOps
        ? <String>[rawQuery]
        : rawQuery
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();

    setState(() {
      _isSearching = true;
      _dismissedIds.clear();
      _densityChapterFilter = null;
      _lastKeywords = keywords;
      _lastWholeWord = _wholeWord;
    });

    final res = await RustBridge.extract(
      books: targetBooks,
      keywords: keywords,
      query: rawQuery,
      dialogueOnly: _dialogueOnly,
      wholeWord: _wholeWord,
      contextParagraphs: widget.settings.contextParagraphs,
    );

    if (!mounted) return;
    setState(() {
      _result = res;
      _isSearching = false;
      if (res.chapterDensity.isNotEmpty) {
        final bookIds = res.chapterDensity.map((d) => d.bookId).toSet();
        if (_densityBookId == null || !bookIds.contains(_densityBookId)) {
          _densityBookId = res.chapterDensity.first.bookId;
        }
      } else {
        _densityBookId = null;
      }
    });

    if (!res.ok && res.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Search error: ${res.error}')),
      );
    }
  }

  Future<void> _showFolderPicker(ExtractedScene scene) async {
    final noteController = TextEditingController();
    final newFolderController = TextEditingController();
    bool creatingFolder = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: TellaTokens.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(TellaTokens.rSheet),
        ),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final currentFolders = widget.folders;
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 14,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 34,
                      height: 3.5,
                      decoration: BoxDecoration(
                        color: Colors.white.withAlpha(42),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text(
                        '${scene.bookTag} · CH ${scene.chapterIndex + 1}',
                        style: TellaType.mono(
                          size: 11,
                          color: widget.palette.accent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          scene.chapterTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: TellaTokens.textPrimary,
                            fontWeight: FontWeight.w500,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: noteController,
                    style: const TextStyle(
                      color: TellaTokens.textPrimary,
                      fontSize: 13.5,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Note (optional)',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Text(
                        'SAVE TO FOLDER',
                        style: TellaType.mono(
                          size: 10.5,
                          color: TellaTokens.textMuted,
                          letterSpacing: 0.9,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () =>
                            setSheetState(() => creatingFolder = !creatingFolder),
                        child: Text(
                          creatingFolder ? 'Cancel' : 'New Folder',
                          style: TextStyle(
                            color: widget.palette.accent,
                            fontSize: 12.5,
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
                            controller: newFolderController,
                            autofocus: true,
                            style: const TextStyle(
                              color: TellaTokens.textPrimary,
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
                            backgroundColor: widget.palette.accent,
                            foregroundColor: widget.palette.onAccent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                TellaTokens.rControl,
                              ),
                            ),
                          ),
                          onPressed: () async {
                            final name = newFolderController.text.trim();
                            if (name.isEmpty) return;
                            final folder = await widget.onCreateFolder(name);
                            await widget.onSaveScene(
                              scene,
                              folder.id,
                              noteController.text.trim(),
                            );
                            HapticFeedback.selectionClick();
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Saved to ${folder.name}')),
                            );
                          },
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: currentFolders.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final folder = currentFolders[idx];
                        return ListTile(
                          dense: true,
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 4),
                          leading: Icon(
                            Icons.folder_outlined,
                            color: widget.palette.accent,
                            size: 18,
                          ),
                          title: Text(
                            folder.name,
                            style: const TextStyle(
                              color: TellaTokens.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: TellaTokens.textMuted,
                          ),
                          onTap: () async {
                            await widget.onSaveScene(
                              scene,
                              folder.id,
                              noteController.text.trim(),
                            );
                            HapticFeedback.selectionClick();
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Saved to ${folder.name}')),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _exportCurrentResults() async {
    final visible = _visibleScenes;
    if (visible.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Run a search first to export.')),
      );
      return;
    }

    final queryLabel =
        _satellaPreset ? 'Satella Preset' : _queryController.text.trim();
    final content = StorageService.formatScenesAsText(queryLabel, visible);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: TellaTokens.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(TellaTokens.rSheet),
        ),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).padding.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Export ${visible.length} excerpts',
              style: TellaType.header(size: 16),
            ),
            const SizedBox(height: 10),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.save_alt_rounded,
                size: 19,
                color: widget.palette.accent,
              ),
              title: const Text('Save as .txt'),
              onTap: () async {
                Navigator.pop(ctx);
                final safe =
                    queryLabel.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
                final savedPath = await FilePicker.platform.saveFile(
                  dialogTitle: 'Save Extracted Scenes',
                  fileName: 'tella_${safe.isEmpty ? "extract" : safe}.txt',
                  type: FileType.custom,
                  allowedExtensions: ['txt'],
                  bytes: Uint8List.fromList(utf8.encode(content)),
                );
                if (savedPath != null && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Exported .txt')),
                  );
                }
              },
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.copy_all_rounded,
                size: 19,
                color: widget.palette.accent,
              ),
              title: const Text('Copy all to clipboard'),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: content));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Copied all excerpts')),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _pickVolumeFilter() {
    final enabled = widget.books.where((b) => b.enabled).toList();
    if (enabled.isEmpty) return;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: TellaTokens.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(TellaTokens.rSheet),
        ),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).padding.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Volume', style: TellaType.header(size: 16)),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView(
                shrinkWrap: true,
                children: [
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      _selectedBookId == null
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      size: 18,
                      color: widget.palette.accent,
                    ),
                    title: Text('All volumes (${enabled.length})'),
                    onTap: () {
                      setState(() => _selectedBookId = null);
                      Navigator.pop(ctx);
                      if (_result != null) _runSearch();
                    },
                  ),
                  ...enabled.map(
                    (b) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        _selectedBookId == b.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 18,
                        color: widget.palette.accent,
                      ),
                      title: Text(
                        '${b.tag} · ${b.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        setState(() => _selectedBookId = b.id);
                        Navigator.pop(ctx);
                        if (_result != null) _runSearch();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<ExtractedScene> get _visibleScenes {
    if (_result == null) return const [];
    return _result!.scenes.where((s) {
      if (_dismissedIds.contains(s.id)) return false;
      if (_densityChapterFilter != null && _densityBookId != null) {
        if (s.bookId != _densityBookId ||
            s.chapterIndex != _densityChapterFilter) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  String get _volumeChipLabel {
    if (_selectedBookId == null) return 'All';
    for (final b in widget.books) {
      if (b.id == _selectedBookId) return b.tag;
    }
    return 'All';
  }

  List<ChapterDensityBin> get _activeDensityBins {
    final res = _result;
    if (res == null || res.chapterDensity.isEmpty) return const [];
    if (_densityBookId == null) return const [];
    return res.chapterDensity.where((d) => d.bookId == _densityBookId).toList();
  }

  Widget _buildFilterChip({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final p = widget.palette;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: active ? p.accentSoft.withAlpha(235) : Colors.white.withAlpha(14),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: active ? p.accent.withAlpha(150) : Colors.white.withAlpha(22),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? p.accent : const Color(0xFFD5D0E2),
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildDensityBar(TellaAccent p) {
    final res = _result;
    if (res == null || res.chapterDensity.isEmpty) {
      return const SizedBox.shrink();
    }

    final bookOrder = <String, String>{};
    for (final bin in res.chapterDensity) {
      bookOrder.putIfAbsent(bin.bookId, () => bin.bookTag);
    }

    final bins = _activeDensityBins;
    if (bins.isEmpty) return const SizedBox.shrink();

    final maxCount = bins.fold<int>(
      1,
      (prev, b) => b.matchCount > prev ? b.matchCount : prev,
    );

    ChapterDensityBin? selectedBin;
    if (_densityChapterFilter != null) {
      for (final b in bins) {
        if (b.chapterIndex == _densityChapterFilter) {
          selectedBin = b;
          break;
        }
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
        decoration: BoxDecoration(
          color: p.cardBase.withAlpha(205),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withAlpha(22)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (bookOrder.length > 1)
                  Expanded(
                    child: SizedBox(
                      height: 22,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: bookOrder.entries.map((entry) {
                          final active = entry.key == _densityBookId;
                          return Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _densityBookId = entry.key;
                                  _densityChapterFilter = null;
                                });
                              },
                              child: Text(
                                entry.value,
                                style: TellaType.mono(
                                  size: 11,
                                  color: active
                                      ? p.accent
                                      : Colors.white.withAlpha(120),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  )
                else
                  Text(
                    'CHAPTER DENSITY • ${bins.length} CH',
                    style: TellaType.mono(
                      size: 10.5,
                      color: Colors.white.withAlpha(145),
                      letterSpacing: 0.7,
                    ),
                  ),
                const SizedBox(width: 8),
                if (selectedBin != null) ...[
                  Text(
                    'CH ${selectedBin.chapterIndex + 1} • ${selectedBin.matchCount} hits',
                    style: TellaType.mono(size: 11, color: p.accent),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => setState(() => _densityChapterFilter = null),
                    child: Text(
                      'Reset',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: p.accent.withAlpha(220),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 9),
            SizedBox(
              height: 28,
              child: LayoutBuilder(
                builder: (ctx, constraints) {
                  final count = bins.length;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) {
                      final ratio = (details.localPosition.dx /
                              constraints.maxWidth)
                          .clamp(0.0, 0.9999);
                      final idx = (ratio * count).floor();
                      final tapped = bins[idx];
                      HapticFeedback.selectionClick();
                      setState(() {
                        if (_densityChapterFilter == tapped.chapterIndex) {
                          _densityChapterFilter = null;
                        } else {
                          _densityChapterFilter = tapped.chapterIndex;
                        }
                      });
                    },
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: bins.map((bin) {
                        final isSelected =
                            _densityChapterFilter == bin.chapterIndex;
                        final hasHits = bin.matchCount > 0;
                        final heightFactor = hasHits
                            ? (0.28 + 0.72 * (bin.matchCount / maxCount))
                                .clamp(0.28, 1.0)
                            : 0.14;
                        final barColor = isSelected
                            ? const Color(0xFFFDFBFF)
                            : (hasHits
                                ? Color.lerp(
                                    p.accentStrong.withAlpha(175),
                                    p.accent,
                                    (bin.matchCount / maxCount).clamp(0.0, 1.0),
                                  )!
                                : Colors.white.withAlpha(26));
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 0.8),
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: FractionallySizedBox(
                                heightFactor: heightFactor,
                                widthFactor: 1.0,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: barColor,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final scenes = _visibleScenes;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          // Top Header (exact v3.1.1 TELLA + RUST CORE badge)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: Row(
              children: [
                const Text(
                  'TELLA',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                    color: Color(0xFFF6F4FC),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.accentSoft.withAlpha(210),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: p.accent.withAlpha(55)),
                  ),
                  child: Text(
                    'RUST CORE',
                    style: TextStyle(
                      color: p.accent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: _compactMode ? 'Expanded cards' : 'Compact cards',
                  onPressed: () => setState(() => _compactMode = !_compactMode),
                  icon: Icon(
                    _compactMode
                        ? Icons.view_agenda_outlined
                        : Icons.view_stream_outlined,
                    color: const Color(0xFFD5D0E2),
                    size: 21,
                  ),
                ),
                IconButton(
                  tooltip: 'Export results',
                  onPressed: _exportCurrentResults,
                  icon: const Icon(
                    Icons.ios_share_rounded,
                    color: Color(0xFFD5D0E2),
                    size: 20,
                  ),
                ),
              ],
            ),
          ),

          // Glass Search Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 5, 6, 5),
              decoration: BoxDecoration(
                color: p.cardBase.withAlpha(205),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withAlpha(26)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.search_rounded,
                    color: Colors.white.withAlpha(115),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _queryController,
                      enabled: !_satellaPreset,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _runSearch(),
                      style: const TextStyle(
                        color: Color(0xFFF5F3FA),
                        fontSize: 14.5,
                      ),
                      decoration: InputDecoration(
                        hintText: _satellaPreset
                            ? 'Satella Preset Active'
                            : 'Phrase, AND/OR, -exclude, ~N',
                        hintStyle: TextStyle(
                          color: _satellaPreset
                              ? p.accent.withAlpha(190)
                              : Colors.white.withAlpha(90),
                          fontSize: 13.5,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    height: 38,
                    child: FilledButton(
                      onPressed: _isSearching ? null : _runSearch,
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: p.onAccent,
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      child: _isSearching
                          ? SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: p.onAccent,
                              ),
                            )
                          : const Text(
                              'Find',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 10),

          // Filter Chips Row
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _buildFilterChip(
                  label: 'Satella Preset',
                  active: _satellaPreset,
                  onTap: () {
                    setState(() => _satellaPreset = !_satellaPreset);
                    if (widget.books.isNotEmpty) _runSearch();
                  },
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  label: 'Dialogue Only',
                  active: _dialogueOnly,
                  onTap: () {
                    setState(() => _dialogueOnly = !_dialogueOnly);
                    if (_result != null) _runSearch();
                  },
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  label: 'Whole Word',
                  active: _wholeWord,
                  onTap: () {
                    setState(() => _wholeWord = !_wholeWord);
                    if (_result != null) _runSearch();
                  },
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  label: _volumeChipLabel == 'All'
                      ? 'All Volumes'
                      : _volumeChipLabel,
                  active: _selectedBookId != null,
                  onTap: _pickVolumeFilter,
                ),
              ],
            ),
          ),

          // Chapter Occurrence Density Bar (v4.0 feature in v3.1.1 glass)
          if (_result != null) _buildDensityBar(p),

          // Stats Row
          if (_result != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
              child: Row(
                children: [
                  Text(
                    '${scenes.length} scenes • ${_result!.totalMentions} mentions',
                    style: TextStyle(
                      color: Colors.white.withAlpha(145),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const Spacer(),
                  Icon(Icons.bolt_rounded, size: 14, color: p.accent),
                  const SizedBox(width: 2),
                  Text(
                    '${_result!.totalChapters} ch • ${_result!.elapsedMs.toStringAsFixed(1)} ms',
                    style: TextStyle(
                      color: Colors.white.withAlpha(145),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 12),

          // Results / Empty States
          Expanded(
            child: widget.books.isEmpty
                ? _buildEmptyLibraryPrompt(p)
                : _result == null
                    ? _buildReadyPrompt()
                    : scenes.isEmpty
                        ? _buildNoMatchesPrompt()
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 115),
                            itemCount: scenes.length,
                            itemBuilder: (context, index) {
                              final scene = scenes[index];
                              final isSaved = widget.savedSourceSceneIds
                                  .contains(scene.id);
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _buildSceneCard(scene, isSaved, p),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildSceneCard(ExtractedScene scene, bool isSaved, TellaAccent p) {
    final parasToShow = _compactMode
        ? scene.paragraphs.where((para) => para.isHit).toList()
        : scene.paragraphs;

    return _ExtractExcerptCard(
      key: ValueKey('extract_card_${scene.id}'),
      scene: scene,
      paragraphs: parasToShow,
      isSaved: isSaved,
      palette: p,
      useSerif: widget.settings.readerUseSerif,
      onReadInChapter: () => _openChapterReader(scene),
      onSaveToFolder: () => _showFolderPicker(scene),
      onCopyAll: () {
        Clipboard.setData(ClipboardData(text: scene.plainText()));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Copied to clipboard')),
        );
      },
      onDismissScene: () => setState(() => _dismissedIds.add(scene.id)),
    );
  }

  Widget _buildEmptyLibraryPrompt(TellaAccent p) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 34),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_stories_outlined,
              size: 42,
              color: p.accent.withAlpha(185),
            ),
            const SizedBox(height: 14),
            const Text(
              'Your Library is empty',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Import EPUB, TXT, or HTML novel volumes to start scanning with the Rust core.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withAlpha(140),
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: p.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: widget.onJumpToLibrary,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text(
                'Open Library',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadyPrompt() {
    final p = widget.palette;
    final enabledCount = widget.books.where((b) => b.enabled).length;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt_rounded, size: 40, color: p.accent.withAlpha(190)),
            const SizedBox(height: 12),
            Text(
              '$enabledCount ${enabledCount == 1 ? "volume" : "volumes"} ready',
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Supports "exact phrase", -exclude, AND, OR, and term ~10 partner. Tap Find or toggle Satella Preset.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withAlpha(140),
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoMatchesPrompt() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 40,
              color: Colors.white.withAlpha(110),
            ),
            const SizedBox(height: 12),
            const Text(
              'No matching scenes found',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              'Try adjusting operators, filters, or active volumes in Library.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withAlpha(130),
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExtractExcerptCard extends StatefulWidget {
  final ExtractedScene scene;
  final List<SceneParagraph> paragraphs;
  final bool isSaved;
  final TellaAccent palette;
  final bool useSerif;
  final VoidCallback onReadInChapter;
  final VoidCallback onSaveToFolder;
  final VoidCallback onCopyAll;
  final VoidCallback onDismissScene;

  const _ExtractExcerptCard({
    super.key,
    required this.scene,
    required this.paragraphs,
    required this.isSaved,
    required this.palette,
    required this.useSerif,
    required this.onReadInChapter,
    required this.onSaveToFolder,
    required this.onCopyAll,
    required this.onDismissScene,
  });

  @override
  State<_ExtractExcerptCard> createState() => _ExtractExcerptCardState();
}

class _ExtractExcerptCardState extends State<_ExtractExcerptCard> {
  bool _hasSelection = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final scene = widget.scene;

    return Dismissible(
      key: ValueKey('extract_${scene.id}'),
      direction:
          _hasSelection ? DismissDirection.none : DismissDirection.startToEnd,
      confirmDismiss: (_) async {
        widget.onSaveToFolder();
        return false;
      },
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20),
        decoration: BoxDecoration(
          color: p.accentSoft.withAlpha(200),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: p.accent.withAlpha(90)),
        ),
        child: Row(
          children: [
            Icon(Icons.folder_copy_outlined, color: p.accent, size: 20),
            const SizedBox(width: 8),
            Text(
              'Save to Folder',
              style: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        decoration: BoxDecoration(
          color: p.cardBase.withAlpha(205),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withAlpha(22)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TagPill(text: scene.bookTag, palette: p),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'CH ${scene.chapterIndex + 1} • ¶ ${scene.matchParagraphIndex + 1}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TellaType.mono(
                      size: 11.5,
                      color: Colors.white.withAlpha(155),
                    ),
                  ),
                ),
                const Spacer(),
                GlassIconBtn(
                  tooltip: 'Save to folder',
                  icon: widget.isSaved
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  iconColor:
                      widget.isSaved ? p.accent : const Color(0xFFC8C2D6),
                  bgColor: widget.isSaved ? p.accentSoft.withAlpha(200) : null,
                  onTap: widget.onSaveToFolder,
                ),
                const SizedBox(width: 7),
                GlassIconBtn(
                  tooltip: 'Copy scene',
                  icon: Icons.copy_rounded,
                  onTap: widget.onCopyAll,
                ),
                const SizedBox(width: 7),
                GlassIconBtn(
                  tooltip: 'Hide scene',
                  icon: Icons.close_rounded,
                  onTap: widget.onDismissScene,
                ),
              ],
            ),
            const SizedBox(height: 10),
            SelectionArea(
              onSelectionChanged: (content) {
                final next = (content?.plainText ?? '').isNotEmpty;
                if (next != _hasSelection && mounted) {
                  setState(() => _hasSelection = next);
                }
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    scene.chapterTitle,
                    style: const TextStyle(
                      color: Color(0xFFF6F4FC),
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ...widget.paragraphs.map(
                    (para) => HighlightedParagraph(
                      paragraph: para,
                      palette: p,
                      fontSize: 14.8,
                      lineHeight: 1.58,
                      useSerif: widget.useSerif,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  '${scene.hitCount} ${scene.hitCount == 1 ? "hit" : "hits"}',
                  style: TextStyle(
                    color: Colors.white.withAlpha(120),
                    fontSize: 12,
                  ),
                ),
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: widget.onReadInChapter,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: p.accentSoft.withAlpha(185),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.accent.withAlpha(80)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.menu_book_rounded,
                          size: 13.5,
                          color: p.accent,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'Read in Chapter',
                          style: TextStyle(
                            color: p.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
