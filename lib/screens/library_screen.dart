import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_models.dart';
import '../services/rust_bridge.dart';
import '../services/storage_service.dart';
import '../theme/tella_theme.dart';
import '../widgets/scene_widgets.dart';

class LibraryScreen extends StatefulWidget {
  final TellaAccent palette;
  final List<LibraryBook> books;
  final Map<String, ReadingProgress> readingProgress;
  final Future<void> Function(List<LibraryBook> added) onBooksAdded;
  final Future<void> Function(LibraryBook updated) onUpdateBook;
  final Future<void> Function(String bookId) onDeleteBook;
  final void Function(LibraryBook book, ReadingProgress? progress) onOpenBook;

  const LibraryScreen({
    super.key,
    required this.palette,
    required this.books,
    this.readingProgress = const {},
    required this.onBooksAdded,
    required this.onUpdateBook,
    required this.onDeleteBook,
    required this.onOpenBook,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _importing = false;

  String _guessTag(String fileName, int nextIndex) {
    final volMatch = RegExp(
      r'(?:vol(?:ume)?|v)\s*0*(\d+)',
      caseSensitive: false,
    ).firstMatch(fileName);
    if (volMatch != null) return 'V${volMatch.group(1)}';
    final arcMatch = RegExp(
      r'arc\s*0*(\d+)',
      caseSensitive: false,
    ).firstMatch(fileName);
    if (arcMatch != null) return 'A${arcMatch.group(1)}';
    return 'B$nextIndex';
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  ReadingProgress? get _mostRecentProgress {
    if (widget.readingProgress.isEmpty) return null;
    ReadingProgress? latest;
    for (final entry in widget.readingProgress.values) {
      if (!File(entry.bookPath).existsSync()) continue;
      if (latest == null || entry.updatedAtMs > latest.updatedAtMs) {
        latest = entry;
      }
    }
    return latest;
  }

  LibraryBook? _bookForProgress(ReadingProgress progress) {
    for (final b in widget.books) {
      if (b.id == progress.bookId || b.filePath == progress.bookPath) {
        return b;
      }
    }
    return null;
  }

  Future<void> _importBooks() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['epub', 'txt', 'html', 'htm'],
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;

    setState(() => _importing = true);
    final dir = await StorageService.booksDir();
    final newlyAdded = <LibraryBook>[];
    int nextIndex = widget.books.length + 1;

    for (final pf in result.files) {
      final srcPath = pf.path;
      if (srcPath == null) continue;
      final srcFile = File(srcPath);
      if (!await srcFile.exists()) continue;

      final ts = DateTime.now().microsecondsSinceEpoch;
      final safeName = pf.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_');
      final destPath = '${dir.path}/${ts}_$safeName';
      await srcFile.copy(destPath);

      final inspect = await RustBridge.inspectFile(destPath);
      final ext = pf.extension?.toUpperCase() ?? 'TXT';
      final fallbackTitle = pf.name.replaceAll(RegExp(r'\.[^.]+$'), '');
      final title = (inspect.title != null && inspect.title!.trim().isNotEmpty)
          ? inspect.title!.trim()
          : fallbackTitle;

      newlyAdded.add(LibraryBook(
        id: 'book_$ts',
        tag: _guessTag(pf.name, nextIndex++),
        title: title,
        filePath: destPath,
        format: ext,
        sizeBytes: await File(destPath).length(),
        chapterCount: inspect.chapters,
        enabled: true,
      ));
    }

    if (newlyAdded.isNotEmpty) {
      await widget.onBooksAdded(newlyAdded);
    }

    if (mounted) {
      setState(() => _importing = false);
      if (newlyAdded.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Imported ${newlyAdded.length} ${newlyAdded.length == 1 ? "volume" : "volumes"}',
            ),
          ),
        );
      }
    }
  }

  Future<void> _editBookDialog(LibraryBook book) async {
    final tagCtrl = TextEditingController(text: book.tag);
    final titleCtrl = TextEditingController(text: book.title);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Edit Volume', style: TellaType.header(size: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: tagCtrl,
              style: const TextStyle(color: TellaTokens.textPrimary),
              decoration: const InputDecoration(labelText: 'Tag'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: titleCtrl,
              style: const TextStyle(color: TellaTokens.textPrimary),
              decoration: const InputDecoration(labelText: 'Title'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.palette.accent,
              foregroundColor: widget.palette.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(TellaTokens.rControl),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (ok == true) {
      final newTag =
          tagCtrl.text.trim().isEmpty ? book.tag : tagCtrl.text.trim();
      final newTitle =
          titleCtrl.text.trim().isEmpty ? book.title : titleCtrl.text.trim();
      await widget.onUpdateBook(book.copyWith(tag: newTag, title: newTitle));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final totalChapters =
        widget.books.fold<int>(0, (sum, b) => sum + b.chapterCount);
    final recent = _mostRecentProgress;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Library', style: TellaType.header(size: 24)),
                    const SizedBox(height: 2),
                    Text(
                      '${widget.books.length} vol · $totalChapters ch',
                      style: TellaType.mono(
                        size: 11.5,
                        color: TellaTokens.textMuted,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: _importing ? null : _importBooks,
                  style: FilledButton.styleFrom(
                    backgroundColor: TellaTokens.surfaceInteractive,
                    foregroundColor: TellaTokens.textPrimary,
                    elevation: 0,
                    side: const BorderSide(color: TellaTokens.hairlineStrong),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(TellaTokens.rControl),
                    ),
                  ),
                  icon: _importing
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: p.accent,
                          ),
                        )
                      : Icon(Icons.add_rounded, size: 17, color: p.accent),
                  label: Text(
                    _importing ? 'Indexing' : 'Import',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Continue Reading Resume Strip
          if (recent != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(TellaTokens.rCard),
                onTap: () {
                  HapticFeedback.selectionClick();
                  final book = _bookForProgress(recent) ??
                      LibraryBook(
                        id: recent.bookId,
                        tag: recent.bookTag,
                        title: recent.bookTitle,
                        filePath: recent.bookPath,
                        format: 'EPUB',
                        sizeBytes: 0,
                        chapterCount: recent.totalChapters,
                      );
                  widget.onOpenBook(book, recent);
                },
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                  decoration: BoxDecoration(
                    color: TellaTokens.surfaceElevated,
                    borderRadius: BorderRadius.circular(TellaTokens.rCard),
                    border: Border.all(color: TellaTokens.hairlineStrong),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'CONTINUE READING',
                            style: TellaType.mono(
                              size: 10,
                              color: p.accent,
                              letterSpacing: 0.9,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            'CH ${recent.chapterIndex + 1}/${recent.totalChapters > 0 ? recent.totalChapters : "?"} · ${(recent.progressRatio * 100).round()}%',
                            style: TellaType.mono(
                              size: 10.5,
                              color: TellaTokens.textMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              recent.chapterTitle.isNotEmpty
                                  ? recent.chapterTitle
                                  : recent.bookTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TellaType.prose(
                                size: 14.5,
                                height: 1.25,
                                color: TellaTokens.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                            color: p.accent,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(1),
                        child: LinearProgressIndicator(
                          value: recent.progressRatio.clamp(0.0, 1.0),
                          minHeight: 2,
                          backgroundColor: Colors.white.withAlpha(18),
                          valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          Expanded(
            child: widget.books.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 36),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.library_books_outlined,
                            size: 32,
                            color: TellaTokens.textMuted,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'No volumes in library',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                              color: TellaTokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Import EPUB, TXT, or HTML files to index and search.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: TellaTokens.textSecondary,
                              fontSize: 13,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 104),
                    itemCount: widget.books.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (ctx, idx) {
                      final book = widget.books[idx];
                      final bookProg = widget.readingProgress[book.id] ??
                          widget.readingProgress[book.filePath];
                      return Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                        decoration: BoxDecoration(
                          color: TellaTokens.surfaceElevated,
                          borderRadius:
                              BorderRadius.circular(TellaTokens.rCard),
                          border: Border.all(
                            color: book.enabled
                                ? TellaTokens.hairline
                                : Colors.white.withAlpha(8),
                          ),
                        ),
                        child: Row(
                          children: [
                            GestureDetector(
                              onTap: () => _editBookDialog(book),
                              child: TagPill(text: book.tag, palette: p),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: GestureDetector(
                                onTap: () => _editBookDialog(book),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      book.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: book.enabled
                                            ? TellaTokens.textPrimary
                                            : TellaTokens.textMuted,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '${book.format} · ${book.chapterCount} ch · ${_formatSize(book.sizeBytes)}',
                                      style: TellaType.mono(
                                        size: 11,
                                        color: TellaTokens.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            GlassIconBtn(
                              tooltip: 'Read volume',
                              icon: Icons.menu_book_outlined,
                              iconColor: p.accent,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                widget.onOpenBook(book, bookProg);
                              },
                            ),
                            Switch(
                              value: book.enabled,
                              activeTrackColor: p.accentSoft,
                              thumbColor: WidgetStateProperty.resolveWith(
                                (states) => states.contains(WidgetState.selected)
                                    ? p.accent
                                    : TellaTokens.textMuted,
                              ),
                              onChanged: (v) =>
                                  widget.onUpdateBook(book.copyWith(enabled: v)),
                            ),
                            GlassIconBtn(
                              tooltip: 'Remove',
                              icon: Icons.close_rounded,
                              iconColor: TellaTokens.textMuted,
                              onTap: () => widget.onDeleteBook(book.id),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
