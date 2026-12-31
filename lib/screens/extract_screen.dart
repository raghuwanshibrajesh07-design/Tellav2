import 'dart:convert';
import 'dart:ui';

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
  final List<String> libraryFolders;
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
    this.libraryFolders = LibraryFolders.defaults,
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
  String? _selectedFolderScope; // null = All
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

  @override
  void didUpdateWidget(covariant ExtractScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedFolderScope != null &&
        !_availableFolderScopes.contains(_selectedFolderScope)) {
      _selectedFolderScope = null;
    }
    if (_selectedBookId != null &&
        !_scopedEnabledBooks.any((b) => b.id == _selectedBookId)) {
      _selectedBookId = null;
    }
  }

  /// All default folders plus any custom folders that currently hold books.
  List<String> get _availableFolderScopes {
    final scopes = <String>[...LibraryFolders.defaults];
    final folderHasBooks = <String>{};
    for (final b in widget.books) {
      if (b.folder.isNotEmpty) folderHasBooks.add(b.folder);
    }
    for (final f in widget.libraryFolders) {
      if (!scopes.contains(f) && folderHasBooks.contains(f)) {
        scopes.add(f);
      }
    }
    for (final f in folderHasBooks) {
      if (!scopes.contains(f)) scopes.add(f);
    }
    return scopes;
  }

  List<LibraryBook> get _scopedEnabledBooks {
    return widget.books.where((b) {
      if (!b.enabled) return false;
      if (_selectedFolderScope != null && b.folder != _selectedFolderScope) {
        return false;
      }
      return true;
    }).toList();
  }

  List<LibraryBook> get _activeBooks {
    final enabled = _scopedEnabledBooks;
    if (_selectedBookId == null) return enabled;
    final filtered = enabled.where((b) => b.id == _selectedBookId).toList();
    return filtered.isEmpty ? enabled : filtered;
  }

  bool get _hasActiveModifier =>
      _satellaPreset || _dialogueOnly || !_wholeWord || _selectedBookId != null;

  LibraryBook? _bookById(String bookId) {
    for (final b in widget.books) {
      if (b.id == bookId) return b;
    }
    return null;
  }

  String _badgeForBookId(String bookId, {String fallback = ''}) {
    final book = _bookById(bookId);
    if (book != null) {
      return LibraryFolders.formatBadge(book: book, allBooks: widget.books);
    }
    return fallback;
  }

  String _resolveBookPath(ExtractedScene scene) {
    if (scene.bookPath.isNotEmpty) return scene.bookPath;
    final book = _bookById(scene.bookId);
    return book?.filePath ?? '';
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
    final badge = _badgeForBookId(scene.bookId, fallback: scene.bookTag);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChapterReaderScreen(
          palette: widget.palette,
          settings: widget.settings,
          bookId: scene.bookId,
          bookPath: path,
          bookTag: badge,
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
      final scopeMsg = _selectedFolderScope == null
          ? 'Import a volume in Library first.'
          : 'No enabled volumes in $_selectedFolderScope.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(scopeMsg)),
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
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final currentFolders = widget.folders;
            final badge =
                _badgeForBookId(scene.bookId, fallback: scene.bookTag);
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
                          TagPill(text: badge, palette: widget.palette),
                          const SizedBox(width: 8),
                          Text(
                            'CH ${scene.chapterIndex + 1}',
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
                                color: Color(0xFFF6F4FC),
                                fontWeight: FontWeight.w600,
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
                          color: Color(0xFFF3F0FA),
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
                            style: TextStyle(
                              color: Colors.white.withAlpha(135),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () => setSheetState(
                              () => creatingFolder = !creatingFolder,
                            ),
                            child: Text(
                              creatingFolder ? 'Cancel' : '+ New Folder',
                              style: TextStyle(
                                color: widget.palette.accent,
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
                                controller: newFolderController,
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
                                backgroundColor: widget.palette.accent,
                                foregroundColor: widget.palette.onAccent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: () async {
                                final name = newFolderController.text.trim();
                                if (name.isEmpty) return;
                                final folder =
                                    await widget.onCreateFolder(name);
                                await widget.onSaveScene(
                                  scene,
                                  folder.id,
                                  noteController.text.trim(),
                                );
                                HapticFeedback.selectionClick();
                                if (!ctx.mounted) return;
                                Navigator.pop(ctx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Saved to ${folder.name}'),
                                  ),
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
                          separatorBuilder: (_, __) => Divider(
                            height: 1,
                            color: Colors.white.withAlpha(16),
                          ),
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
                                  color: Color(0xFFF6F4FC),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: Colors.white.withAlpha(110),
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
                                  SnackBar(
                                    content: Text('Saved to ${folder.name}'),
                                  ),
                                );
                              },
                            );
                          },
                        ),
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
      backgroundColor: const Color(0xFF161320),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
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
            const SizedBox(height: 14),
            Text(
              'Export ${visible.length} excerpts',
              style: TextStyle(
                color: widget.palette.accent,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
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
            Divider(height: 1, color: Colors.white.withAlpha(16)),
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

  void _showFilterSheet() {
    final p = widget.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final scopedBooks = _scopedEnabledBooks;
          void applyChange(VoidCallback fn, {bool triggerSearch = true}) {
            setState(fn);
            setSheetState(() {});
            if (triggerSearch && _result != null) {
              _runSearch();
            }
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
                    Row(
                      children: [
                        Text(
                          'Search Filters',
                          style: TextStyle(
                            color: p.accent,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Spacer(),
                        if (_hasActiveModifier)
                          TextButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              applyChange(() {
                                _satellaPreset = false;
                                _dialogueOnly = false;
                                _wholeWord = true;
                                _selectedBookId = null;
                              });
                            },
                            child: Text(
                              'Reset',
                              style: TextStyle(
                                color: p.accent,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Dialogue Only',
                        style: TextStyle(
                          color: Color(0xFFF6F4FC),
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        'Match only quoted lines and speech',
                        style: TextStyle(
                          color: Colors.white.withAlpha(130),
                          fontSize: 12,
                        ),
                      ),
                      value: _dialogueOnly,
                      activeTrackColor: p.accentSoft,
                      thumbColor: WidgetStateProperty.resolveWith(
                        (s) => s.contains(WidgetState.selected)
                            ? p.accent
                            : const Color(0xFF9790A8),
                      ),
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        applyChange(() => _dialogueOnly = v);
                      },
                    ),
                    Divider(height: 1, color: Colors.white.withAlpha(16)),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Whole Word',
                        style: TextStyle(
                          color: Color(0xFFF6F4FC),
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        'Avoid partial matches inside longer words',
                        style: TextStyle(
                          color: Colors.white.withAlpha(130),
                          fontSize: 12,
                        ),
                      ),
                      value: _wholeWord,
                      activeTrackColor: p.accentSoft,
                      thumbColor: WidgetStateProperty.resolveWith(
                        (s) => s.contains(WidgetState.selected)
                            ? p.accent
                            : const Color(0xFF9790A8),
                      ),
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        applyChange(() => _wholeWord = v);
                      },
                    ),
                    Divider(height: 1, color: Colors.white.withAlpha(16)),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Satella Preset',
                        style: TextStyle(
                          color: Color(0xFFF6F4FC),
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        widget.settings.satellaPreset,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withAlpha(130),
                          fontSize: 12,
                        ),
                      ),
                      value: _satellaPreset,
                      activeTrackColor: p.accentSoft,
                      thumbColor: WidgetStateProperty.resolveWith(
                        (s) => s.contains(WidgetState.selected)
                            ? p.accent
                            : const Color(0xFF9790A8),
                      ),
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        applyChange(
                          () => _satellaPreset = v,
                          triggerSearch: false,
                        );
                        if (_activeBooks.isNotEmpty) _runSearch();
                      },
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _selectedFolderScope == null
                          ? 'VOLUME OVERRIDE'
                          : 'VOLUME OVERRIDE (${_selectedFolderScope!.toUpperCase()})',
                      style: TextStyle(
                        color: Colors.white.withAlpha(135),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (scopedBooks.isEmpty)
                      Text(
                        'No enabled volumes in this scope.',
                        style: TextStyle(
                          color: Colors.white.withAlpha(120),
                          fontSize: 12.5,
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 210),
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
                                color: p.accent,
                              ),
                              title: Text(
                                _selectedFolderScope == null
                                    ? 'All enabled volumes (${scopedBooks.length})'
                                    : 'All in $_selectedFolderScope (${scopedBooks.length})',
                                style: const TextStyle(
                                  color: Color(0xFFF6F4FC),
                                  fontSize: 13.5,
                                ),
                              ),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                applyChange(() => _selectedBookId = null);
                              },
                            ),
                            ...scopedBooks.map((b) {
                              final badge = LibraryFolders.formatBadge(
                                book: b,
                                allBooks: widget.books,
                              );
                              final sel = _selectedBookId == b.id;
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  sel
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_off,
                                  size: 18,
                                  color: p.accent,
                                ),
                                title: Row(
                                  children: [
                                    TagPill(
                                      text: badge,
                                      palette: p,
                                      subtle: !sel,
                                      active: sel,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        b.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0xFFF3F0FA),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  applyChange(() => _selectedBookId = b.id);
                                },
                              );
                            }),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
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

  List<ChapterDensityBin> get _activeDensityBins {
    final res = _result;
    if (res == null || res.chapterDensity.isEmpty) return const [];
    if (_densityBookId == null) return const [];
    return res.chapterDensity.where((d) => d.bookId == _densityBookId).toList();
  }

  Widget _buildScopeChip({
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
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color:
              active ? p.accentSoft.withAlpha(235) : p.cardBase.withAlpha(185),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color:
                active ? p.accent.withAlpha(155) : Colors.white.withAlpha(22),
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

    // Preserve order of books from the density bins while formatting unified badges.
    final bookBadges = <String, String>{};
    final bookHitTotals = <String, int>{};
    for (final bin in res.chapterDensity) {
      bookBadges.putIfAbsent(
        bin.bookId,
        () => _badgeForBookId(bin.bookId, fallback: bin.bookTag),
      );
      bookHitTotals[bin.bookId] =
          (bookHitTotals[bin.bookId] ?? 0) + bin.matchCount;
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

    final activeBook = _densityBookId != null ? _bookById(_densityBookId!) : null;
    final activeBookTitle = activeBook?.title ??
        (res.scenes.isNotEmpty ? res.scenes.first.bookTitle : 'Selected volume');
    final activeBookHits =
        _densityBookId != null ? (bookHitTotals[_densityBookId!] ?? 0) : 0;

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
            // Horizontally scrollable unified folder badge chips
            SizedBox(
              height: 26,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: bookBadges.entries.map((entry) {
                  final active = entry.key == _densityBookId;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _densityBookId = entry.key;
                          _densityChapterFilter = null;
                        });
                      },
                      child: TagPill(
                        text: entry.value,
                        palette: p,
                        subtle: !active,
                        active: active,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 7),
            // Compact 1-line ellipsized caption showing active chip's full title & hit count
            Row(
              children: [
                Expanded(
                  child: Text(
                    selectedBin != null
                        ? '$activeBookTitle • CH ${selectedBin.chapterIndex + 1} • ${selectedBin.matchCount} ${selectedBin.matchCount == 1 ? "hit" : "hits"}'
                        : '$activeBookTitle • $activeBookHits ${activeBookHits == 1 ? "hit" : "hits"}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: selectedBin != null
                          ? p.accent
                          : Colors.white.withAlpha(155),
                      fontWeight: selectedBin != null
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
                if (selectedBin != null) ...[
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => setState(() => _densityChapterFilter = null),
                    child: Text(
                      'Reset',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: p.accent,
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
    final scopes = _availableFolderScopes;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          // Clean Header (TELLA on left, minimal monochrome actions on right)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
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
                const Spacer(),
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    IconButton(
                      tooltip: 'Search filters',
                      onPressed: _showFilterSheet,
                      icon: Icon(
                        Icons.tune_rounded,
                        color: _hasActiveModifier
                            ? p.accent
                            : const Color(0xFFD5D0E2),
                        size: 21,
                      ),
                    ),
                    if (_hasActiveModifier)
                      Positioned(
                        right: 10,
                        top: 10,
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: p.accent,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: p.accent.withAlpha(140),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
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

          // Slim Single-Row Folder Scope Selector
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _buildScopeChip(
                  label: 'All',
                  active: _selectedFolderScope == null,
                  onTap: () {
                    if (_selectedFolderScope == null) return;
                    setState(() {
                      _selectedFolderScope = null;
                      _selectedBookId = null;
                    });
                    if (_result != null) _runSearch();
                  },
                ),
                const SizedBox(width: 8),
                ...scopes.map((folder) {
                  final active = _selectedFolderScope == folder;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _buildScopeChip(
                      label: folder,
                      active: active,
                      onTap: () {
                        if (active) return;
                        setState(() {
                          _selectedFolderScope = folder;
                          _selectedBookId = null;
                        });
                        if (_result != null) _runSearch();
                      },
                    ),
                  );
                }),
              ],
            ),
          ),

          // Chapter Occurrence Density Bar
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
    final badge = _badgeForBookId(scene.bookId, fallback: scene.bookTag);

    return _ExtractExcerptCard(
      key: ValueKey('extract_card_${scene.id}'),
      scene: scene,
      badge: badge,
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
              'Import EPUB, TXT, or HTML novel volumes to start extracting scenes.',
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
    final enabledCount = _activeBooks.length;
    final scopeLabel = _selectedFolderScope == null
        ? '$enabledCount ${enabledCount == 1 ? "volume" : "volumes"} ready'
        : '$enabledCount ${enabledCount == 1 ? "volume" : "volumes"} ready in $_selectedFolderScope';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt_rounded, size: 40, color: p.accent.withAlpha(190)),
            const SizedBox(height: 12),
            Text(
              scopeLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Supports "exact phrase", -exclude, AND, OR, and term ~10 partner. Tap the filter icon for presets and modifiers.',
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
              'Try adjusting operators, folder scope, or active volumes in Library.',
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
  final String badge;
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
    required this.badge,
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
                TagPill(text: widget.badge, palette: p),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'CH ${scene.chapterIndex + 1} · ¶ ${scene.matchParagraphIndex + 1}',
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
