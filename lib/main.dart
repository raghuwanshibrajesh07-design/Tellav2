import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/app_models.dart';
import 'screens/art_screen.dart';
import 'screens/chapter_reader_screen.dart';
import 'screens/extract_screen.dart';
import 'screens/library_screen.dart';
import 'screens/saved_screen.dart';
import 'screens/settings_screen.dart';
import 'services/storage_service.dart';
import 'theme/tella_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  runApp(const TellaApp());
}

class TellaApp extends StatefulWidget {
  const TellaApp({super.key});

  @override
  State<TellaApp> createState() => _TellaAppState();
}

class _TellaAppState extends State<TellaApp> {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  int _tabIndex = 0;
  bool _loaded = false;
  AppSettings _settings = const AppSettings();
  List<LibraryBook> _books = [];
  List<String> _libraryFolders = List<String>.from(LibraryFolders.defaults);
  List<SavedFolder> _folders = [];
  List<SavedMoment> _moments = [];
  List<ArtAlbum> _artAlbums = [];
  List<ArtItem> _artItems = [];
  Map<String, ReadingProgress> _readingProgress = {};

  @override
  void initState() {
    super.initState();
    _initAll();
  }

  List<LibraryBook> _syncBookBadges(List<LibraryBook> books) {
    return books
        .map(
          (b) => b.copyWith(
            tag: LibraryFolders.formatBadge(book: b, allBooks: books),
          ),
        )
        .toList();
  }

  Future<void> _initAll() async {
    final settings = await StorageService.loadSettings();
    final loadedFolders = await StorageService.loadLibraryFolders();
    final rawBooks = await StorageService.loadLibrary();
    final archive = await StorageService.loadArchive();
    final arts = await StorageService.loadArts();
    final progress = await StorageService.loadReadingProgress();

    // Ensure any custom folder referenced by an existing book is present.
    final mergedLibFolders = <String>[...loadedFolders];
    bool foldersChanged = false;
    for (final b in rawBooks) {
      if (b.folder.isNotEmpty && !mergedLibFolders.contains(b.folder)) {
        mergedLibFolders.add(b.folder);
        foldersChanged = true;
      }
    }
    if (foldersChanged) {
      await StorageService.saveLibraryFolders(mergedLibFolders);
    }

    final books = _syncBookBadges(rawBooks);
    bool tagsChanged = false;
    for (int i = 0; i < books.length; i++) {
      if (books[i].tag != rawBooks[i].tag) {
        tagsChanged = true;
        break;
      }
    }
    if (tagsChanged) {
      await StorageService.saveLibrary(books);
    }

    if (!mounted) return;
    setState(() {
      _settings = settings;
      _libraryFolders = mergedLibFolders;
      _books = books;
      _folders = archive.folders;
      _moments = archive.moments;
      _artAlbums = arts.albums;
      _artItems = arts.items;
      _readingProgress = progress;
      _loaded = true;
    });
  }

  Future<void> _updateSettings(AppSettings updated) async {
    setState(() => _settings = updated);
    await StorageService.saveSettings(updated);
  }

  Future<void> _saveReadingProgress(ReadingProgress entry) async {
    final updated = Map<String, ReadingProgress>.from(_readingProgress)
      ..[entry.bookId] = entry;
    if (mounted) {
      setState(() => _readingProgress = updated);
    }
    await StorageService.saveReadingProgress(updated);
  }

  Future<void> _createLibraryFolder(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final exists = _libraryFolders
        .any((f) => f.toLowerCase() == trimmed.toLowerCase());
    if (exists) return;
    final updated = [..._libraryFolders, trimmed];
    setState(() => _libraryFolders = updated);
    await StorageService.saveLibraryFolders(updated);
  }

  Future<void> _renameLibraryFolder(String oldName, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty || LibraryFolders.isDefault(oldName)) return;
    final conflict = _libraryFolders.any(
      (f) => f != oldName && f.toLowerCase() == trimmed.toLowerCase(),
    );
    if (conflict) return;
    final updatedFolders =
        _libraryFolders.map((f) => f == oldName ? trimmed : f).toList();
    final updatedBooks = _syncBookBadges(
      _books
          .map((b) => b.folder == oldName ? b.copyWith(folder: trimmed) : b)
          .toList(),
    );
    setState(() {
      _libraryFolders = updatedFolders;
      _books = updatedBooks;
    });
    await StorageService.saveLibraryFolders(updatedFolders);
    await StorageService.saveLibrary(updatedBooks);
  }

  Future<void> _deleteLibraryFolder(String name) async {
    if (LibraryFolders.isDefault(name)) return;
    final updatedFolders = _libraryFolders.where((f) => f != name).toList();
    final updatedBooks = _syncBookBadges(
      _books
          .map(
            (b) => b.folder == name
                ? b.copyWith(folder: LibraryFolders.webNovel)
                : b,
          )
          .toList(),
    );
    setState(() {
      _libraryFolders = updatedFolders;
      _books = updatedBooks;
    });
    await StorageService.saveLibraryFolders(updatedFolders);
    await StorageService.saveLibrary(updatedBooks);
  }

  Future<void> _addBooks(List<LibraryBook> added) async {
    final updated = _syncBookBadges([..._books, ...added]);
    setState(() => _books = updated);
    await StorageService.saveLibrary(updated);
  }

  Future<void> _updateBook(LibraryBook book) async {
    final updated = _syncBookBadges(
      _books.map((b) => b.id == book.id ? book : b).toList(),
    );
    setState(() => _books = updated);
    await StorageService.saveLibrary(updated);
  }

  Future<void> _bulkUpdateBooks(List<LibraryBook> changes) async {
    final byId = {for (final b in changes) b.id: b};
    final updated = _syncBookBadges(
      _books.map((b) => byId[b.id] ?? b).toList(),
    );
    setState(() => _books = updated);
    await StorageService.saveLibrary(updated);
  }

  Future<void> _deleteBook(String bookId) async {
    for (final b in _books) {
      if (b.id == bookId) {
        try {
          final f = File(b.filePath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    final updated = _syncBookBadges(
      _books.where((b) => b.id != bookId).toList(),
    );
    final nextProgress = Map<String, ReadingProgress>.from(_readingProgress)
      ..remove(bookId);
    setState(() {
      _books = updated;
      _readingProgress = nextProgress;
    });
    await StorageService.saveLibrary(updated);
    await StorageService.saveReadingProgress(nextProgress);
  }

  Future<SavedFolder> _createFolder(String name) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final folder = SavedFolder(id: 'f_$now', name: name, createdAtMs: now);
    final updated = [..._folders, folder];
    setState(() => _folders = updated);
    await StorageService.saveArchive(updated, _moments);
    return folder;
  }

  Future<void> _renameFolder(String folderId, String newName) async {
    final updated = _folders
        .map((f) => f.id == folderId ? f.copyWith(name: newName) : f)
        .toList();
    setState(() => _folders = updated);
    await StorageService.saveArchive(updated, _moments);
  }

  Future<void> _deleteFolder(String folderId, bool deleteMoments) async {
    final nextFolders = _folders.where((f) => f.id != folderId).toList();
    final nextMoments = deleteMoments
        ? _moments.where((m) => m.folderId != folderId).toList()
        : _moments;
    setState(() {
      _folders = nextFolders;
      _moments = nextMoments;
    });
    await StorageService.saveArchive(nextFolders, nextMoments);
  }

  Future<void> _saveExtractedScene(
    ExtractedScene scene,
    String folderId,
    String note,
  ) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final moment = SavedMoment(
      id: 'm_$now',
      folderId: folderId,
      bookTag: scene.bookTag,
      chapterTitle: scene.chapterTitle,
      paragraphs: scene.paragraphs,
      note: note,
      isManual: false,
      createdAtMs: now,
      sourceSceneId: scene.id,
    );
    final updated = [moment, ..._moments];
    setState(() => _moments = updated);
    await StorageService.saveArchive(_folders, updated);
  }

  Future<void> _saveClipMoment({
    required String folderId,
    required String bookTag,
    required String chapterTitle,
    required List<SceneParagraph> paragraphs,
    required String note,
    String? highlightColor,
    String? sourceSceneId,
  }) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final moment = SavedMoment(
      id: 'm_$now',
      folderId: folderId,
      bookTag: bookTag,
      chapterTitle: chapterTitle,
      paragraphs: paragraphs,
      note: note,
      highlightColor: highlightColor,
      isManual: false,
      createdAtMs: now,
      sourceSceneId: sourceSceneId,
    );
    final updated = [moment, ..._moments];
    setState(() => _moments = updated);
    await StorageService.saveArchive(_folders, updated);
  }

  Future<void> _addManualMoment({
    required String folderId,
    required String bookTag,
    required String chapterTitle,
    required String bodyText,
    required String note,
  }) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final paras = bodyText
        .split(RegExp(r'\n\s*\n'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .map((t) => SceneParagraph(text: t, isHit: true))
        .toList();
    final moment = SavedMoment(
      id: 'm_$now',
      folderId: folderId,
      bookTag: bookTag,
      chapterTitle: chapterTitle,
      paragraphs: paras,
      note: note,
      isManual: true,
      createdAtMs: now,
    );
    final updated = [moment, ..._moments];
    setState(() => _moments = updated);
    await StorageService.saveArchive(_folders, updated);
  }

  Future<void> _updateMoment(SavedMoment updatedMoment) async {
    final updated = _moments
        .map((m) => m.id == updatedMoment.id ? updatedMoment : m)
        .toList();
    setState(() => _moments = updated);
    await StorageService.saveArchive(_folders, updated);
  }

  Future<void> _deleteMoment(String momentId) async {
    final updated = _moments.where((m) => m.id != momentId).toList();
    setState(() => _moments = updated);
    await StorageService.saveArchive(_folders, updated);
  }

  Future<void> _restoreMoment(SavedMoment restored) async {
    final updated = [restored, ..._moments];
    setState(() => _moments = updated);
    await StorageService.saveArchive(_folders, updated);
  }

  Future<ArtAlbum> _createArtAlbum(String name) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final album = ArtAlbum(id: 'art_alb_$now', name: name, createdAtMs: now);
    final updated = [..._artAlbums, album];
    setState(() => _artAlbums = updated);
    await StorageService.saveArts(updated, _artItems);
    return album;
  }

  Future<void> _renameArtAlbum(String albumId, String newName) async {
    final updated = _artAlbums
        .map((a) => a.id == albumId ? a.copyWith(name: newName) : a)
        .toList();
    setState(() => _artAlbums = updated);
    await StorageService.saveArts(updated, _artItems);
  }

  Future<void> _deleteArtAlbum(String albumId, bool deleteItems) async {
    if (deleteItems) {
      for (final item in _artItems) {
        if (item.albumId == albumId) {
          await _clearWallpaperIfMatches(item.filePath);
          try {
            final f = File(item.filePath);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
    final nextAlbums = _artAlbums.where((a) => a.id != albumId).toList();
    final nextItems = deleteItems
        ? _artItems.where((i) => i.albumId != albumId).toList()
        : _artItems;
    setState(() {
      _artAlbums = nextAlbums;
      _artItems = nextItems;
    });
    await StorageService.saveArts(nextAlbums, nextItems);
  }

  Future<void> _addArtItems(List<ArtItem> added) async {
    final updated = [...added, ..._artItems];
    setState(() => _artItems = updated);
    await StorageService.saveArts(_artAlbums, updated);
  }

  Future<void> _updateArtItem(ArtItem updatedItem) async {
    final updated = _artItems
        .map((i) => i.id == updatedItem.id ? updatedItem : i)
        .toList();
    setState(() => _artItems = updated);
    await StorageService.saveArts(_artAlbums, updated);
  }

  Future<void> _deleteArtItem(String itemId, {bool deleteFile = true}) async {
    if (deleteFile) {
      for (final item in _artItems) {
        if (item.id == itemId) {
          await _clearWallpaperIfMatches(item.filePath);
          try {
            final f = File(item.filePath);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
    final updated = _artItems.where((i) => i.id != itemId).toList();
    setState(() => _artItems = updated);
    await StorageService.saveArts(_artAlbums, updated);
  }

  Future<void> _restoreArtItem(ArtItem restored) async {
    if (_artItems.any((i) => i.id == restored.id)) return;
    final updated = [restored, ..._artItems];
    setState(() => _artItems = updated);
    await StorageService.saveArts(_artAlbums, updated);
  }

  Future<void> _setArtAsWallpaper(String path) async {
    await _updateSettings(_settings.copyWith(wallpaperPath: path));
  }

  Future<void> _clearWallpaperIfMatches(String path) async {
    if (_settings.wallpaperPath == path) {
      await _updateSettings(_settings.copyWith(clearWallpaper: true));
    }
  }

  Future<({int moments, int artworks})> _importArchive(
    ArchiveData restored,
  ) async {
    final existingFolderIds = _folders.map((f) => f.id).toSet();
    final mergedFolders = [
      ..._folders,
      ...restored.folders.where((f) => !existingFolderIds.contains(f.id)),
    ];
    final existingMomentIds = _moments.map((m) => m.id).toSet();
    final newMoments = restored.moments
        .where((m) => !existingMomentIds.contains(m.id))
        .toList();
    final mergedMoments = [...newMoments, ..._moments];

    final existingAlbumIds = _artAlbums.map((a) => a.id).toSet();
    final mergedArtAlbums = [
      ..._artAlbums,
      ...restored.artAlbums.where((a) => !existingAlbumIds.contains(a.id)),
    ];
    final existingArtIds = _artItems.map((i) => i.id).toSet();
    final newArtItems =
        restored.artItems.where((i) => !existingArtIds.contains(i.id)).toList();
    final mergedArtItems = [...newArtItems, ..._artItems];

    setState(() {
      _folders = mergedFolders;
      _moments = mergedMoments;
      _artAlbums = mergedArtAlbums;
      _artItems = mergedArtItems;
    });
    await StorageService.saveArchive(mergedFolders, mergedMoments);
    if (restored.artAlbums.isNotEmpty || restored.artItems.isNotEmpty) {
      await StorageService.saveArts(mergedArtAlbums, mergedArtItems);
    }
    return (moments: newMoments.length, artworks: newArtItems.length);
  }

  void _openBookInReader(
    LibraryBook book,
    ReadingProgress? progress,
    TellaAccent palette,
  ) {
    _navKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => ChapterReaderScreen(
          palette: palette,
          settings: _settings,
          bookId: book.id,
          bookPath: book.filePath,
          bookTag: book.tag,
          bookTitle: book.title,
          initialChapterIndex: progress?.chapterIndex ?? 0,
          initialScrollOffset: progress?.scrollOffset,
          folders: _folders,
          onUpdateSettings: _updateSettings,
          onSaveReadingProgress: _saveReadingProgress,
          onCreateFolder: _createFolder,
          onClipSave: _saveClipMoment,
        ),
      ),
    );
  }

  Widget _buildBackground(TellaAccent palette) {
    final wp = _settings.wallpaperPath;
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
          _settings.wallpaperBlur > 0.2
              ? ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: _settings.wallpaperBlur,
                    sigmaY: _settings.wallpaperBlur,
                  ),
                  child: img,
                )
              : img,
          Container(
            color:
                palette.bgBase.withAlpha((_settings.wallpaperDim * 255).round()),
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

  Widget _buildBottomNavBar(TellaAccent p) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        12,
        0,
        12,
        MediaQuery.of(context).padding.bottom + 14,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            height: 64,
            decoration: BoxDecoration(
              color: const Color(0xFF14111C).withAlpha(224),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Colors.white.withAlpha(22)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _navItem(0, Icons.manage_search_rounded, 'Extract', p),
                _navItem(
                  1,
                  Icons.library_books_outlined,
                  'Library',
                  p,
                  badge: _books.isNotEmpty ? _books.length : null,
                ),
                _navItem(
                  2,
                  Icons.bookmark_border_rounded,
                  'Saved',
                  p,
                  badge: _moments.isNotEmpty ? _moments.length : null,
                ),
                _navItem(
                  3,
                  Icons.collections_outlined,
                  'Art',
                  p,
                  badge: _artItems.isNotEmpty ? _artItems.length : null,
                ),
                _navItem(4, Icons.tune_rounded, 'Settings', p),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(
    int idx,
    IconData icon,
    String label,
    TellaAccent p, {
    int? badge,
  }) {
    final active = _tabIndex == idx;
    final color = active ? p.accent : const Color(0xFF9790A8);

    return Expanded(
      child: InkWell(
        onTap: () {
          if (_tabIndex == idx) return;
          HapticFeedback.selectionClick();
          setState(() => _tabIndex = idx);
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, size: 21, color: color),
                if (badge != null)
                  Positioned(
                    right: -11,
                    top: -6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4.5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: p.accent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        badge > 99 ? '99+' : '$badge',
                        style: TextStyle(
                          color: p.onAccent,
                          fontSize: 9.0,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = TellaThemes.byId(_settings.accentId);
    final savedSourceIds = _moments
        .map((m) => m.sourceSceneId)
        .whereType<String>()
        .toSet();

    return MaterialApp(
      title: 'Tella',
      navigatorKey: _navKey,
      debugShowCheckedModeBanner: false,
      theme: TellaThemes.buildTheme(palette),
      home: Scaffold(
        extendBody: true,
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _buildBackground(palette),
            if (!_loaded)
              Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: palette.accent,
                ),
              )
            else
              IndexedStack(
                index: _tabIndex,
                children: [
                  ExtractScreen(
                    palette: palette,
                    settings: _settings,
                    books: _books,
                    libraryFolders: _libraryFolders,
                    folders: _folders,
                    savedSourceSceneIds: savedSourceIds,
                    onSaveScene: _saveExtractedScene,
                    onClipSave: _saveClipMoment,
                    onCreateFolder: _createFolder,
                    onUpdateSettings: _updateSettings,
                    onSaveReadingProgress: _saveReadingProgress,
                    onJumpToLibrary: () {
                      HapticFeedback.selectionClick();
                      setState(() => _tabIndex = 1);
                    },
                  ),
                  LibraryScreen(
                    palette: palette,
                    books: _books,
                    libraryFolders: _libraryFolders,
                    readingProgress: _readingProgress,
                    onCreateFolder: _createLibraryFolder,
                    onRenameFolder: _renameLibraryFolder,
                    onDeleteFolder: _deleteLibraryFolder,
                    onBooksAdded: _addBooks,
                    onUpdateBook: _updateBook,
                    onBulkUpdateBooks: _bulkUpdateBooks,
                    onDeleteBook: _deleteBook,
                    onOpenBook: (book, prog) =>
                        _openBookInReader(book, prog, palette),
                  ),
                  SavedScreen(
                    palette: palette,
                    folders: _folders,
                    moments: _moments,
                    useSerif: _settings.readerUseSerif,
                    onCreateFolder: _createFolder,
                    onRenameFolder: _renameFolder,
                    onDeleteFolder: _deleteFolder,
                    onAddManualMoment: _addManualMoment,
                    onUpdateMoment: _updateMoment,
                    onDeleteMoment: _deleteMoment,
                    onRestoreMoment: _restoreMoment,
                  ),
                  ArtScreen(
                    palette: palette,
                    albums: _artAlbums,
                    items: _artItems,
                    currentWallpaperPath: _settings.wallpaperPath,
                    onCreateAlbum: _createArtAlbum,
                    onRenameAlbum: _renameArtAlbum,
                    onDeleteAlbum: _deleteArtAlbum,
                    onAddArtItems: _addArtItems,
                    onUpdateArtItem: _updateArtItem,
                    onDeleteArtItem: _deleteArtItem,
                    onRestoreArtItem: _restoreArtItem,
                    onSetWallpaper: _setArtAsWallpaper,
                    onClearWallpaperIfMatches: _clearWallpaperIfMatches,
                  ),
                  SettingsScreen(
                    palette: palette,
                    settings: _settings,
                    folders: _folders,
                    moments: _moments,
                    artAlbums: _artAlbums,
                    artItems: _artItems,
                    onUpdateSettings: _updateSettings,
                    onImportArchive: _importArchive,
                    onRestoreFullBackup: _importArchive,
                  ),
                ],
              ),
            Align(
              alignment: Alignment.bottomCenter,
              child: _buildBottomNavBar(palette),
            ),
          ],
        ),
      ),
    );
  }
}
