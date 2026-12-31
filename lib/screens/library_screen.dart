import 'dart:io';
import 'dart:ui';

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
  final List<String> libraryFolders;
  final Map<String, ReadingProgress> readingProgress;
  final Future<void> Function(String name) onCreateFolder;
  final Future<void> Function(String oldName, String newName) onRenameFolder;
  final Future<void> Function(String name) onDeleteFolder;
  final Future<void> Function(List<LibraryBook> added) onBooksAdded;
  final Future<void> Function(LibraryBook updated) onUpdateBook;
  final Future<void> Function(List<LibraryBook> updated) onBulkUpdateBooks;
  final Future<void> Function(String bookId) onDeleteBook;
  final void Function(LibraryBook book, ReadingProgress? progress) onOpenBook;

  const LibraryScreen({
    super.key,
    required this.palette,
    required this.books,
    required this.libraryFolders,
    this.readingProgress = const {},
    required this.onCreateFolder,
    required this.onRenameFolder,
    required this.onDeleteFolder,
    required this.onBooksAdded,
    required this.onUpdateBook,
    required this.onBulkUpdateBooks,
    required this.onDeleteBook,
    required this.onOpenBook,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _importing = false;
  String? _selectedFolder; // null = All

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedFolder != null &&
        !widget.libraryFolders.contains(_selectedFolder)) {
      _selectedFolder = null;
    }
  }

  List<LibraryBook> get _visibleBooks {
    if (_selectedFolder == null) return widget.books;
    return widget.books.where((b) => b.folder == _selectedFolder).toList();
  }

  int _countForFolder(String folder) {
    int count = 0;
    for (final b in widget.books) {
      if (b.folder == folder) count++;
    }
    return count;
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

  Future<void> _onImportPressed() async {
    if (_importing) return;
    String? targetFolder = _selectedFolder;
    if (targetFolder == null) {
      targetFolder = await _showPickImportFolderSheet();
      if (targetFolder == null || !mounted) return;
    }
    await _importBooksIntoFolder(targetFolder);
  }

  Future<String?> _showPickImportFolderSheet() async {
    final p = widget.palette;
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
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
                  'Import into Folder',
                  style: TextStyle(
                    color: p.accent,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose where the imported volumes should be placed.',
                  style: TextStyle(
                    color: Colors.white.withAlpha(140),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: widget.libraryFolders.length,
                    separatorBuilder: (_, __) =>
                        Divider(height: 1, color: Colors.white.withAlpha(16)),
                    itemBuilder: (_, idx) {
                      final folder = widget.libraryFolders[idx];
                      final count = _countForFolder(folder);
                      return ListTile(
                        dense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 4),
                        leading: Icon(
                          Icons.folder_outlined,
                          size: 20,
                          color: p.accent,
                        ),
                        title: Text(
                          folder,
                          style: const TextStyle(
                            color: Color(0xFFF6F4FC),
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        trailing: Text(
                          '$count',
                          style: TellaType.mono(
                            size: 11.5,
                            color: Colors.white.withAlpha(130),
                          ),
                        ),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          Navigator.pop(ctx, folder);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _importBooksIntoFolder(String targetFolder) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['epub', 'txt', 'html', 'htm'],
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;

    setState(() => _importing = true);
    final dir = await StorageService.booksDir();
    final newlyAdded = <LibraryBook>[];
    int nextFolderIndex = _countForFolder(targetFolder) + 1;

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

      final badge = LibraryFolders.formatBadgeForFolder(
        folder: targetFolder,
        title: title,
        indexInFolder: nextFolderIndex++,
      );

      newlyAdded.add(LibraryBook(
        id: 'book_$ts',
        tag: badge,
        title: title,
        filePath: destPath,
        format: ext,
        sizeBytes: await File(destPath).length(),
        chapterCount: inspect.chapters,
        enabled: true,
        folder: targetFolder,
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
              'Imported ${newlyAdded.length} ${newlyAdded.length == 1 ? "volume" : "volumes"} into $targetFolder',
            ),
          ),
        );
      }
    }
  }

  Future<void> _showCreateFolderDialog() async {
    final ctrl = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Library Folder'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Color(0xFFF3F0FA)),
          decoration: const InputDecoration(hintText: 'e.g., IF Stories'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: widget.palette.accent,
              foregroundColor: widget.palette.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (created != null && created.isNotEmpty) {
      await widget.onCreateFolder(created);
      if (mounted && widget.libraryFolders.contains(created)) {
        setState(() => _selectedFolder = created);
      } else if (mounted) {
        for (final f in widget.libraryFolders) {
          if (f.toLowerCase() == created.toLowerCase()) {
            setState(() => _selectedFolder = f);
            break;
          }
        }
      }
    }
  }

  Future<void> _showCustomFolderOptions(String folderName) async {
    if (LibraryFolders.isDefault(folderName)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('"$folderName" is a built-in folder.'),
        ),
      );
      return;
    }

    final p = widget.palette;
    await showModalBottomSheet<void>(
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
              folderName,
              style: TextStyle(
                color: p.accent,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.edit_outlined, size: 20, color: p.accent),
              title: const Text('Rename folder'),
              onTap: () async {
                Navigator.pop(ctx);
                final ctrl = TextEditingController(text: folderName);
                final nextName = await showDialog<String>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('Rename Folder'),
                    content: TextField(
                      controller: ctrl,
                      autofocus: true,
                      style: const TextStyle(color: Color(0xFFF3F0FA)),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          foregroundColor: p.onAccent,
                        ),
                        onPressed: () => Navigator.pop(dCtx, ctrl.text.trim()),
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                );
                if (nextName != null &&
                    nextName.isNotEmpty &&
                    nextName != folderName) {
                  await widget.onRenameFolder(folderName, nextName);
                  if (mounted && _selectedFolder == folderName) {
                    setState(() => _selectedFolder = nextName);
                  }
                }
              },
            ),
            Divider(height: 1, color: Colors.white.withAlpha(18)),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: TellaTokens.danger,
              ),
              title: const Text(
                'Delete folder',
                style: TextStyle(color: TellaTokens.danger),
              ),
              subtitle: Text(
                'Volumes move back to Web Novel.',
                style: TextStyle(
                  color: Colors.white.withAlpha(120),
                  fontSize: 12,
                ),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final count = _countForFolder(folderName);
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: Text('Delete "$folderName"?'),
                    content: Text(
                      count == 0
                          ? 'This empty folder will be removed.'
                          : '$count ${count == 1 ? "volume" : "volumes"} will be moved back to Web Novel.',
                      style: TextStyle(color: Colors.white.withAlpha(170)),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: TellaTokens.danger,
                          foregroundColor: const Color(0xFF150E22),
                        ),
                        onPressed: () => Navigator.pop(dCtx, true),
                        child: const Text('Delete'),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  await widget.onDeleteFolder(folderName);
                  if (mounted && _selectedFolder == folderName) {
                    setState(() => _selectedFolder = null);
                  }
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMoveFolderSheet(LibraryBook book) async {
    final p = widget.palette;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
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
                  'Move Volume',
                  style: TextStyle(
                    color: p.accent,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withAlpha(155),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: widget.libraryFolders.length,
                    separatorBuilder: (_, __) =>
                        Divider(height: 1, color: Colors.white.withAlpha(16)),
                    itemBuilder: (_, idx) {
                      final folder = widget.libraryFolders[idx];
                      final current = book.folder == folder;
                      return ListTile(
                        dense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 4),
                        leading: Icon(
                          current
                              ? Icons.folder_rounded
                              : Icons.folder_outlined,
                          size: 20,
                          color: current ? p.accent : Colors.white.withAlpha(140),
                        ),
                        title: Text(
                          folder,
                          style: TextStyle(
                            color: current ? p.accent : const Color(0xFFF6F4FC),
                            fontSize: 14.5,
                            fontWeight:
                                current ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                        trailing: current
                            ? Icon(Icons.check_rounded, size: 18, color: p.accent)
                            : null,
                        onTap: () async {
                          Navigator.pop(ctx);
                          if (current) return;
                          await widget.onUpdateBook(
                            book.copyWith(folder: folder),
                          );
                          HapticFeedback.selectionClick();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Moved to $folder')),
                            );
                          }
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showBookActionsSheet(
    LibraryBook book,
    ReadingProgress? bookProg,
  ) async {
    final p = widget.palette;
    final badge =
        LibraryFolders.formatBadge(book: book, allBooks: widget.books);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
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
                    TagPill(text: badge, palette: p),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFF6F4FC),
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.drive_file_move_outline,
                      size: 20, color: p.accent),
                  title: const Text('Move to folder'),
                  subtitle: Text(
                    book.folder,
                    style: TextStyle(
                      color: Colors.white.withAlpha(120),
                      fontSize: 12,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showMoveFolderSheet(book);
                  },
                ),
                Divider(height: 1, color: Colors.white.withAlpha(16)),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_outlined, size: 20, color: p.accent),
                  title: const Text('Edit title & folder'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _editBookDialog(book);
                  },
                ),
                Divider(height: 1, color: Colors.white.withAlpha(16)),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.menu_book_rounded,
                      size: 20, color: p.accent),
                  title: const Text('Read volume'),
                  onTap: () {
                    Navigator.pop(ctx);
                    widget.onOpenBook(book, bookProg);
                  },
                ),
                Divider(height: 1, color: Colors.white.withAlpha(16)),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: TellaTokens.danger,
                  ),
                  title: const Text(
                    'Remove volume',
                    style: TextStyle(color: TellaTokens.danger),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    widget.onDeleteBook(book.id);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editBookDialog(LibraryBook book) async {
    final titleCtrl = TextEditingController(text: book.title);
    String pickedFolder = widget.libraryFolders.contains(book.folder)
        ? book.folder
        : LibraryFolders.webNovel;
    final p = widget.palette;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Edit Volume'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: titleCtrl,
                style: const TextStyle(color: Color(0xFFF3F0FA)),
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              const SizedBox(height: 14),
              Text(
                'FOLDER',
                style: TextStyle(
                  color: Colors.white.withAlpha(135),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: widget.libraryFolders.map((f) {
                  final sel = f == pickedFolder;
                  return ChoiceChip(
                    label: Text(f),
                    selected: sel,
                    selectedColor: p.accentSoft.withAlpha(240),
                    backgroundColor: Colors.white.withAlpha(10),
                    labelStyle: TextStyle(
                      color: sel ? p.accent : const Color(0xFFD5D0E2),
                      fontSize: 12,
                      fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                    ),
                    side: BorderSide(
                      color: sel
                          ? p.accent.withAlpha(155)
                          : Colors.white.withAlpha(22),
                    ),
                    onSelected: (_) => setDialogState(() => pickedFolder = f),
                  );
                }).toList(),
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
                backgroundColor: p.accent,
                foregroundColor: p.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (ok == true) {
      final newTitle =
          titleCtrl.text.trim().isEmpty ? book.title : titleCtrl.text.trim();
      await widget.onUpdateBook(
        book.copyWith(title: newTitle, folder: pickedFolder),
      );
    }
  }

  Future<void> _setAllVisibleEnabled(bool enabled) async {
    final visible = _visibleBooks;
    if (visible.isEmpty) return;
    final updates = visible
        .where((b) => b.enabled != enabled)
        .map((b) => b.copyWith(enabled: enabled))
        .toList();
    if (updates.isEmpty) return;
    HapticFeedback.selectionClick();
    await widget.onBulkUpdateBooks(updates);
  }

  Widget _folderChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    final p = widget.palette;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color:
              selected ? p.accentSoft.withAlpha(235) : p.cardBase.withAlpha(185),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color:
                selected ? p.accent.withAlpha(155) : Colors.white.withAlpha(22),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? p.accent : const Color(0xFFD5D0E2),
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final visibleBooks = _visibleBooks;
    final enabledCount = visibleBooks.where((b) => b.enabled).length;
    final totalChapters =
        visibleBooks.fold<int>(0, (sum, b) => sum + b.chapterCount);
    final recent = _mostRecentProgress;

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Library',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: p.accent,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${visibleBooks.length} ${visibleBooks.length == 1 ? "volume" : "volumes"} • $totalChapters chapters',
                        style: TextStyle(
                          color: Colors.white.withAlpha(145),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: _importing ? null : _onImportPressed,
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: p.onAccent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _importing
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.onAccent,
                          ),
                        )
                      : const Icon(Icons.add_rounded, size: 18),
                  label: Text(
                    _importing ? 'Indexing...' : 'Import',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),

          // Horizontally Scrollable Folder Chip Bar
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _folderChip(
                  label: 'All · ${widget.books.length}',
                  selected: _selectedFolder == null,
                  onTap: () => setState(() => _selectedFolder = null),
                ),
                const SizedBox(width: 8),
                ...widget.libraryFolders.map((folder) {
                  final count = _countForFolder(folder);
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _folderChip(
                      label: '$folder · $count',
                      selected: _selectedFolder == folder,
                      onTap: () => setState(() => _selectedFolder = folder),
                      onLongPress: () => _showCustomFolderOptions(folder),
                    ),
                  );
                }),
                GestureDetector(
                  onTap: _showCreateFolderDialog,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(10),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: p.accent.withAlpha(85)),
                    ),
                    child: Icon(Icons.add_rounded, size: 16, color: p.accent),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Continue Reading Glass Card
          if (recent != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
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
                  padding: const EdgeInsets.fromLTRB(16, 13, 16, 12),
                  decoration: BoxDecoration(
                    color: p.cardBase.withAlpha(205),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: p.accent.withAlpha(85)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: p.accentSoft.withAlpha(220),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: p.accent.withAlpha(65)),
                            ),
                            child: Text(
                              'CONTINUE READING',
                              style: TextStyle(
                                color: p.accent,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            'CH ${recent.chapterIndex + 1}/${recent.totalChapters > 0 ? recent.totalChapters : "?"} • ${(recent.progressRatio * 100).round()}%',
                            style: TellaType.mono(
                              size: 11,
                              color: Colors.white.withAlpha(165),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              recent.chapterTitle.isNotEmpty
                                  ? recent.chapterTitle
                                  : recent.bookTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                color: Color(0xFFF6F4FC),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 18,
                            color: p.accent,
                          ),
                        ],
                      ),
                      const SizedBox(height: 9),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: recent.progressRatio.clamp(0.0, 1.0),
                          minHeight: 3,
                          backgroundColor: Colors.white.withAlpha(22),
                          valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Subtle Bulk Enable / Disable Row for Current Folder
          if (visibleBooks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 14, 6),
              child: Row(
                children: [
                  Text(
                    '$enabledCount/${visibleBooks.length} enabled for search',
                    style: TextStyle(
                      color: Colors.white.withAlpha(125),
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                  if (enabledCount < visibleBooks.length)
                    TextButton(
                      onPressed: () => _setAllVisibleEnabled(true),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        'Enable All',
                        style: TextStyle(
                          color: p.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (enabledCount > 0)
                    TextButton(
                      onPressed: () => _setAllVisibleEnabled(false),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        'Disable All',
                        style: TextStyle(
                          color: Colors.white.withAlpha(155),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                ],
              ),
            ),

          Expanded(
            child: visibleBooks.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 36),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _selectedFolder == null
                                ? Icons.library_books_outlined
                                : Icons.folder_open_rounded,
                            size: 42,
                            color: p.accent.withAlpha(185),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            _selectedFolder == null
                                ? 'No novels loaded yet'
                                : 'No volumes in "$_selectedFolder"',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFF6F4FC),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _selectedFolder == null
                                ? 'Tap Import to load .epub, .txt, or .html files and organize them across Web Novel, Light Novel, Side Stories, and EX.'
                                : 'Tap Import to add volumes directly into $_selectedFolder, or long-press any volume to move it here.',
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
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 115),
                    itemCount: visibleBooks.length,
                    itemBuilder: (ctx, idx) {
                      final book = visibleBooks[idx];
                      final badge = LibraryFolders.formatBadge(
                        book: book,
                        allBooks: widget.books,
                      );
                      final bookProg = widget.readingProgress[book.id] ??
                          widget.readingProgress[book.filePath];
                      return GestureDetector(
                        onLongPress: () {
                          HapticFeedback.selectionClick();
                          _showBookActionsSheet(book, bookProg);
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                          decoration: BoxDecoration(
                            color: p.cardBase.withAlpha(205),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: book.enabled
                                  ? Colors.white.withAlpha(22)
                                  : Colors.white.withAlpha(10),
                            ),
                          ),
                          child: Row(
                            children: [
                              GestureDetector(
                                onTap: () => _editBookDialog(book),
                                child: TagPill(text: badge, palette: p),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: GestureDetector(
                                  onTap: () => _editBookDialog(book),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        book.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: book.enabled
                                              ? const Color(0xFFF3F0FA)
                                              : Colors.white.withAlpha(110),
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${_selectedFolder == null ? "${book.folder} • " : ""}${book.format} • ${book.chapterCount} ch • ${_formatSize(book.sizeBytes)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white.withAlpha(125),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              GlassIconBtn(
                                tooltip: 'Read volume',
                                icon: Icons.menu_book_rounded,
                                iconColor: p.accent,
                                bgColor: p.accentSoft.withAlpha(190),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  widget.onOpenBook(book, bookProg);
                                },
                              ),
                              const SizedBox(width: 2),
                              Switch(
                                value: book.enabled,
                                activeTrackColor: p.accentSoft,
                                thumbColor: WidgetStateProperty.resolveWith(
                                  (states) =>
                                      states.contains(WidgetState.selected)
                                          ? p.accent
                                          : const Color(0xFF9790A8),
                                ),
                                onChanged: (v) => widget
                                    .onUpdateBook(book.copyWith(enabled: v)),
                              ),
                              IconButton(
                                tooltip: 'Volume options',
                                onPressed: () =>
                                    _showBookActionsSheet(book, bookProg),
                                icon: Icon(
                                  Icons.more_vert_rounded,
                                  size: 19,
                                  color: Colors.white.withAlpha(125),
                                ),
                              ),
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
  }
}
