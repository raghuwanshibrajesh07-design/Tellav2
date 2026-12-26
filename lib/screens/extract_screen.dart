import 'dart:convert';
import 'dart:typed_data';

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
  final Future<void> Function(ExtractedScene scene, String folderId, String note) onSaveScene;
  final Future<SavedFolder> Function(String name) onCreateFolder;
  final VoidCallback onJumpToLibrary;

  const ExtractScreen({
    super.key,
    required this.palette,
    required this.settings,
    required this.books,
    required this.folders,
    required this.savedSourceSceneIds,
    required this.onSaveScene,
    required this.onCreateFolder,
    required this.onJumpToLibrary,
  });

  @override
  State<ExtractScreen> createState() => _ExtractScreenState();
}

class _ExtractScreenState extends State<ExtractScreen> {
  final TextEditingController _queryController = TextEditingController(text: 'Satella');
  bool _satellaPreset = false;
  bool _dialogueOnly = false;
  bool _wholeWord = true;
  String? _selectedBookId; // null = All Volumes
  bool _isSearching = false;
  ExtractionResult? _result;
  List<String> _lastKeywords = const [];
  bool _lastWholeWord = true;
  final Set<String> _dismissedIds = {};
  bool _compactMode = false;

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
        const SnackBar(content: Text('Source book file not found in Library.')),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChapterReaderScreen(
          palette: widget.palette,
          settings: widget.settings,
          bookPath: path,
          bookTag: scene.bookTag,
          bookTitle: scene.bookTitle,
          initialChapterIndex: scene.chapterIndex,
          initialMatchParagraphIndex: scene.matchParagraphIndex,
          keywords: _lastKeywords,
          wholeWord: _lastWholeWord,
        ),
      ),
    );
  }

  Future<void> _runSearch() async {
    FocusScope.of(context).unfocus();
    final targetBooks = _activeBooks;
    if (targetBooks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one EPUB or TXT in the Library tab first.')),
      );
      return;
    }

    final rawQuery = _satellaPreset
        ? widget.settings.satellaPreset
        : _queryController.text.trim();

    final keywords = rawQuery
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (keywords.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a character name or keyword to search.')),
      );
      return;
    }

    setState(() {
      _isSearching = true;
      _dismissedIds.clear();
      _lastKeywords = keywords;
      _lastWholeWord = _wholeWord;
    });

    final res = await RustBridge.extract(
      books: targetBooks,
      keywords: keywords,
      dialogueOnly: _dialogueOnly,
      wholeWord: _wholeWord,
      contextParagraphs: widget.settings.contextParagraphs,
    );

    if (!mounted) return;
    setState(() {
      _result = res;
      _isSearching = false;
    });

    if (!res.ok && res.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Engine error: ${res.error}')),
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
      backgroundColor: const Color(0xFF161320),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final currentFolders = widget.folders;
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 16,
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
                        color: Colors.white.withAlpha(45),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      TagPill(text: scene.bookTag, palette: widget.palette),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          scene.chapterTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFF3F0FA),
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: noteController,
                    style: const TextStyle(color: Color(0xFFF3F0FA), fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: 'Optional note (e.g. Shadow Garden moment...)',
                      hintStyle: TextStyle(color: Colors.white.withAlpha(90)),
                      filled: true,
                      fillColor: Colors.white.withAlpha(12),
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
                        borderSide: BorderSide(color: widget.palette.accent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'SAVE TO FOLDER',
                        style: TextStyle(
                          color: Colors.white.withAlpha(135),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () {
                          setSheetState(() => creatingFolder = !creatingFolder);
                        },
                        icon: Icon(
                          creatingFolder ? Icons.close : Icons.create_new_folder_outlined,
                          size: 16,
                          color: widget.palette.accent,
                        ),
                        label: Text(
                          creatingFolder ? 'Cancel' : 'New Folder',
                          style: TextStyle(color: widget.palette.accent, fontSize: 12.5),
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
                            style: const TextStyle(color: Color(0xFFF3F0FA), fontSize: 14),
                            decoration: InputDecoration(
                              hintText: 'Folder name (e.g. Tella in Arc 2)',
                              hintStyle: TextStyle(color: Colors.white.withAlpha(90)),
                              filled: true,
                              fillColor: Colors.white.withAlpha(12),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: widget.palette.accent),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: widget.palette.accent,
                            foregroundColor: widget.palette.onAccent,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          onPressed: () async {
                            final name = newFolderController.text.trim();
                            if (name.isEmpty) return;
                            final folder = await widget.onCreateFolder(name);
                            await widget.onSaveScene(scene, folder.id, noteController.text.trim());
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Saved to "${folder.name}"')),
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
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, idx) {
                        final folder = currentFolders[idx];
                        return InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () async {
                            await widget.onSaveScene(scene, folder.id, noteController.text.trim());
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Saved to "${folder.name}"')),
                            );
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                            decoration: BoxDecoration(
                              color: Colors.white.withAlpha(10),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.white.withAlpha(18)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.folder_outlined, color: widget.palette.accent, size: 20),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    folder.name,
                                    style: const TextStyle(
                                      color: Color(0xFFF3F0FA),
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                Icon(Icons.arrow_forward_ios_rounded,
                                    size: 13, color: Colors.white.withAlpha(90)),
                              ],
                            ),
                          ),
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

  void _openReaderSheet(ExtractedScene scene) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF14111D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          builder: (_, scrollCtrl) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withAlpha(45),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      TagPill(text: scene.bookTag, palette: widget.palette),
                      const SizedBox(width: 8),
                      Text(
                        '${scene.hitCount} ${scene.hitCount == 1 ? "hit" : "hits"}',
                        style: TextStyle(color: Colors.white.withAlpha(130), fontSize: 12.5),
                      ),
                      const Spacer(),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          Navigator.pop(ctx);
                          _openChapterReader(scene);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: widget.palette.accentSoft.withAlpha(205),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: widget.palette.accent.withAlpha(90)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.menu_book_rounded, size: 14, color: widget.palette.accent),
                              const SizedBox(width: 5),
                              Text(
                                'Open Chapter',
                                style: TextStyle(
                                  color: widget.palette.accent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GlassIconBtn(
                        icon: Icons.bookmark_add_outlined,
                        iconColor: widget.palette.accent,
                        onTap: () {
                          Navigator.pop(ctx);
                          _showFolderPicker(scene);
                        },
                      ),
                      const SizedBox(width: 8),
                      GlassIconBtn(
                        icon: Icons.copy_rounded,
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: scene.plainText()));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Scene copied to clipboard')),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: SelectionArea(
                      child: ListView(
                        controller: scrollCtrl,
                        children: [
                          Text(
                            scene.chapterTitle,
                            style: const TextStyle(
                              color: Color(0xFFF6F4FC),
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 14),
                          ...scene.paragraphs.map(
                            (p) => HighlightedParagraph(
                              paragraph: p,
                              palette: widget.palette,
                              fontSize: 15.5,
                            ),
                          ),
                        ],
                      ),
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
        const SnackBar(content: Text('Run a search first to export scenes.')),
      );
      return;
    }

    final queryLabel = _satellaPreset ? 'Satella Preset' : _queryController.text.trim();
    final content = StorageService.formatScenesAsText(queryLabel, visible);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161320),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Export ${visible.length} Scenes',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.save_alt_rounded, color: widget.palette.accent),
              title: const Text('Save as .txt File'),
              subtitle: Text('Save compiled scenes to your phone',
                  style: TextStyle(color: Colors.white.withAlpha(120), fontSize: 12)),
              onTap: () async {
                Navigator.pop(ctx);
                final safe = queryLabel.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
                final savedPath = await FilePicker.platform.saveFile(
                  dialogTitle: 'Save Extracted Scenes',
                  fileName: 'tella_${safe.isEmpty ? "extract" : safe}.txt',
                  type: FileType.custom,
                  allowedExtensions: ['txt'],
                  bytes: Uint8List.fromList(utf8.encode(content)),
                );
                if (savedPath != null && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Exported .txt file')),
                  );
                }
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.copy_all_rounded, color: widget.palette.accent),
              title: const Text('Copy All to Clipboard'),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: content));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Copied all extracted scenes')),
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
      backgroundColor: const Color(0xFF161320),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Filter by Volume', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: ListView(
                shrinkWrap: true,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      _selectedBookId == null ? Icons.radio_button_checked : Icons.radio_button_off,
                      color: widget.palette.accent,
                    ),
                    title: Text('All Volumes (${enabled.length})'),
                    onTap: () {
                      setState(() => _selectedBookId = null);
                      Navigator.pop(ctx);
                      if (_result != null) _runSearch();
                    },
                  ),
                  ...enabled.map((b) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          _selectedBookId == b.id ? Icons.radio_button_checked : Icons.radio_button_off,
                          color: widget.palette.accent,
                        ),
                        title: Text('[${b.tag}] ${b.title}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () {
                          setState(() => _selectedBookId = b.id);
                          Navigator.pop(ctx);
                          if (_result != null) _runSearch();
                        },
                      )),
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
    return _result!.scenes.where((s) => !_dismissedIds.contains(s.id)).toList();
  }

  String get _volumeChipLabel {
    if (_selectedBookId == null) return 'All Volumes';
    for (final b in widget.books) {
      if (b.id == _selectedBookId) return b.tag;
    }
    return 'All Volumes';
  }

  Widget _buildFilterChip({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final p = widget.palette;
    return GestureDetector(
      onTap: onTap,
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

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final scenes = _visibleScenes;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          // Top Header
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
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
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
                    _compactMode ? Icons.view_agenda_outlined : Icons.view_stream_outlined,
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

          // Search Bar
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
                  Icon(Icons.search_rounded, color: Colors.white.withAlpha(115), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _queryController,
                      enabled: !_satellaPreset,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _runSearch(),
                      style: const TextStyle(color: Color(0xFFF5F3FA), fontSize: 15),
                      decoration: InputDecoration(
                        hintText: _satellaPreset
                            ? 'Satella Preset Active'
                            : 'Character or keyword (comma for multiple)',
                        hintStyle: TextStyle(
                          color: _satellaPreset ? p.accent.withAlpha(190) : Colors.white.withAlpha(90),
                          fontSize: 14,
                        ),
                        border: InputBorder.none,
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
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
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
                  label: _volumeChipLabel,
                  active: _selectedBookId != null,
                  onTap: _pickVolumeFilter,
                ),
              ],
            ),
          ),

          // Stats Row
          if (_result != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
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

          // Results / Empty State
          Expanded(
            child: widget.books.isEmpty
                ? _buildEmptyLibraryPrompt(p)
                : _result == null
                    ? _buildReadyPrompt(p)
                    : scenes.isEmpty
                        ? _buildNoMatchesPrompt()
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
                            itemCount: scenes.length,
                            itemBuilder: (context, index) {
                              final scene = scenes[index];
                              final isSaved = widget.savedSourceSceneIds.contains(scene.id);
                              return _buildSceneCard(scene, isSaved, p);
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

    return _SelectableSceneCard(
      key: ValueKey('extract_card_${scene.id}'),
      scene: scene,
      paragraphs: parasToShow,
      isSaved: isSaved,
      palette: p,
      onOpenReader: () => _openReaderSheet(scene),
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
            Icon(Icons.auto_stories_outlined, size: 42, color: p.accent.withAlpha(185)),
            const SizedBox(height: 14),
            const Text(
              'Your Library is empty',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Import EPUB, TXT, or HTML novel volumes to start scanning with the Rust core.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withAlpha(140), fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: p.onAccent,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: widget.onJumpToLibrary,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Open Library', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReadyPrompt(TellaAccent p) {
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
              'Tap Find or toggle Satella Preset. Swipe right or tap the bookmark icon on any scene to file it straight into a folder.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withAlpha(140), fontSize: 13.5, height: 1.45),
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
            Icon(Icons.search_off_rounded, size: 40, color: Colors.white.withAlpha(110)),
            const SizedBox(height: 12),
            const Text(
              'No matching scenes found',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              'Try disabling Dialogue Only or Whole Word, or check that your volumes are toggled on in Library.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withAlpha(130), fontSize: 13.5, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectableSceneCard extends StatefulWidget {
  final ExtractedScene scene;
  final List<SceneParagraph> paragraphs;
  final bool isSaved;
  final TellaAccent palette;
  final VoidCallback onOpenReader;
  final VoidCallback onReadInChapter;
  final VoidCallback onSaveToFolder;
  final VoidCallback onCopyAll;
  final VoidCallback onDismissScene;

  const _SelectableSceneCard({
    super.key,
    required this.scene,
    required this.paragraphs,
    required this.isSaved,
    required this.palette,
    required this.onOpenReader,
    required this.onReadInChapter,
    required this.onSaveToFolder,
    required this.onCopyAll,
    required this.onDismissScene,
  });

  @override
  State<_SelectableSceneCard> createState() => _SelectableSceneCardState();
}

class _SelectableSceneCardState extends State<_SelectableSceneCard> {
  bool _hasSelection = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final scene = widget.scene;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Dismissible(
        key: ValueKey('extract_${scene.id}'),
        direction: _hasSelection
            ? DismissDirection.none
            : DismissDirection.startToEnd,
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
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: widget.onOpenReader,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            TagPill(text: scene.bookTag, palette: p),
                            const SizedBox(width: 9),
                            Flexible(
                              child: Text(
                                '${scene.hitCount} ${scene.hitCount == 1 ? "hit" : "hits"}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(125),
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  GlassIconBtn(
                    tooltip: 'Open reader',
                    icon: Icons.open_in_full_rounded,
                    onTap: widget.onOpenReader,
                  ),
                  const SizedBox(width: 7),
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
                      (para) => HighlightedParagraph(paragraph: para, palette: p),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              Align(
                alignment: Alignment.centerRight,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: widget.onReadInChapter,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: p.accentSoft.withAlpha(175),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.accent.withAlpha(75)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.menu_book_rounded, size: 13.5, color: p.accent),
                        const SizedBox(width: 5),
                        Text(
                          'Read in Chapter',
                          style: TextStyle(
                            color: p.accent,
                            fontSize: 11.8,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
