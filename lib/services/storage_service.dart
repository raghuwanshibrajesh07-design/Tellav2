import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_models.dart';

class ArchiveData {
  final List<SavedFolder> folders;
  final List<SavedMoment> moments;
  final List<ArtAlbum> artAlbums;
  final List<ArtItem> artItems;

  const ArchiveData({
    required this.folders,
    required this.moments,
    this.artAlbums = const [],
    this.artItems = const [],
  });
}

class ArtGalleryData {
  final List<ArtAlbum> albums;
  final List<ArtItem> items;

  const ArtGalleryData({required this.albums, required this.items});
}

class StorageService {
  static const _kAccent = 'tella_accent_id';
  static const _kWallpaper = 'tella_wallpaper_path';
  static const _kBlur = 'tella_wallpaper_blur';
  static const _kDim = 'tella_wallpaper_dim';
  static const _kCtx = 'tella_context_paragraphs';
  static const _kPreset = 'tella_satella_preset';
  static const _kReaderSurface = 'tella_reader_surface';
  static const _kReaderFontSize = 'tella_reader_font_size';
  static const _kReaderLineHeight = 'tella_reader_line_height';
  static const _kReaderMargin = 'tella_reader_margin';
  static const _kReaderSerif = 'tella_reader_serif';

  static Future<Directory> _dataDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/tella_data');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<Directory> booksDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/tella_books');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<Directory> artsDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/tella_arts');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<AppSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings(
      accentId: prefs.getString(_kAccent) ?? 'tella',
      wallpaperPath: prefs.getString(_kWallpaper),
      wallpaperBlur: prefs.getDouble(_kBlur) ?? 14.0,
      wallpaperDim: prefs.getDouble(_kDim) ?? 0.68,
      contextParagraphs: prefs.getInt(_kCtx) ?? 1,
      satellaPreset: prefs.getString(_kPreset) ??
          'Satella, Witch of Envy, Shadow Garden, jealous witch',
      readerSurface: prefs.getString(_kReaderSurface) ?? 'glass',
      readerFontSize: prefs.getDouble(_kReaderFontSize) ?? 16.0,
      readerLineHeight: prefs.getDouble(_kReaderLineHeight) ?? 1.62,
      readerHorizontalMargin: prefs.getDouble(_kReaderMargin) ?? 20.0,
      readerUseSerif: prefs.getBool(_kReaderSerif) ?? true,
    );
  }

  static Future<void> saveSettings(AppSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAccent, s.accentId);
    if (s.wallpaperPath == null) {
      await prefs.remove(_kWallpaper);
    } else {
      await prefs.setString(_kWallpaper, s.wallpaperPath!);
    }
    await prefs.setDouble(_kBlur, s.wallpaperBlur);
    await prefs.setDouble(_kDim, s.wallpaperDim);
    await prefs.setInt(_kCtx, s.contextParagraphs);
    await prefs.setString(_kPreset, s.satellaPreset);
    await prefs.setString(_kReaderSurface, s.readerSurface);
    await prefs.setDouble(_kReaderFontSize, s.readerFontSize);
    await prefs.setDouble(_kReaderLineHeight, s.readerLineHeight);
    await prefs.setDouble(_kReaderMargin, s.readerHorizontalMargin);
    await prefs.setBool(_kReaderSerif, s.readerUseSerif);
  }

  static Future<Map<String, ReadingProgress>> loadReadingProgress() async {
    try {
      final dir = await _dataDir();
      final file = File('${dir.path}/reading_progress.json');
      if (!await file.exists()) return {};
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final out = <String, ReadingProgress>{};
      map.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          final entry = ReadingProgress.fromJson(value);
          if (entry.bookPath.isNotEmpty) {
            out[key] = entry;
          }
        }
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveReadingProgress(
    Map<String, ReadingProgress> progress,
  ) async {
    final dir = await _dataDir();
    final file = File('${dir.path}/reading_progress.json');
    final encoded = <String, dynamic>{};
    progress.forEach((key, value) {
      encoded[key] = value.toJson();
    });
    await file.writeAsString(jsonEncode(encoded));
  }

  static Future<String> saveWallpaperCopy(String sourcePath) async {
    final dir = await _dataDir();
    // Clean old wallpaper copies
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.contains('wallpaper_')) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
    final ts = DateTime.now().millisecondsSinceEpoch;
    final dest = '${dir.path}/wallpaper_$ts.img';
    await File(sourcePath).copy(dest);
    return dest;
  }

  static Future<List<LibraryBook>> loadLibrary() async {
    try {
      final dir = await _dataDir();
      final file = File('${dir.path}/library.json');
      if (!await file.exists()) return [];
      final rawList = jsonDecode(await file.readAsString()) as List<dynamic>;
      bool needsSave = false;
      final books = <LibraryBook>[];
      for (final raw in rawList) {
        if (raw is! Map<String, dynamic>) continue;
        final rawFolder = raw['folder']?.toString().trim() ?? '';
        final book = LibraryBook.fromJson(raw);
        if (!File(book.filePath).existsSync()) continue;
        if (rawFolder.isEmpty) {
          needsSave = true;
        }
        books.add(book);
      }
      if (needsSave) {
        await saveLibrary(books);
      }
      return books;
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveLibrary(List<LibraryBook> books) async {
    final dir = await _dataDir();
    final file = File('${dir.path}/library.json');
    await file.writeAsString(jsonEncode(books.map((b) => b.toJson()).toList()));
  }

  static Future<List<String>> loadLibraryFolders() async {
    try {
      final dir = await _dataDir();
      final file = File('${dir.path}/library_folders.json');
      if (!await file.exists()) {
        final defaults = List<String>.from(LibraryFolders.defaults);
        await saveLibraryFolders(defaults);
        return defaults;
      }
      final raw = jsonDecode(await file.readAsString()) as List<dynamic>;
      final merged = <String>[...LibraryFolders.defaults];
      for (final item in raw) {
        final name = item?.toString().trim() ?? '';
        if (name.isNotEmpty && !merged.contains(name)) {
          merged.add(name);
        }
      }
      return merged;
    } catch (_) {
      return List<String>.from(LibraryFolders.defaults);
    }
  }

  static Future<void> saveLibraryFolders(List<String> folders) async {
    final dir = await _dataDir();
    final file = File('${dir.path}/library_folders.json');
    final merged = <String>[...LibraryFolders.defaults];
    for (final f in folders) {
      final name = f.trim();
      if (name.isNotEmpty && !merged.contains(name)) {
        merged.add(name);
      }
    }
    await file.writeAsString(jsonEncode(merged));
  }

  static Future<ArchiveData> loadArchive() async {
    try {
      final dir = await _dataDir();
      final file = File('${dir.path}/archive.json');
      if (!await file.exists()) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final defaults = ArchiveData(
          folders: [
            SavedFolder(id: 'f_shadow_garden', name: 'Shadow Garden', createdAtMs: now),
            SavedFolder(id: 'f_arc2', name: 'Arc 2', createdAtMs: now + 1),
          ],
          moments: const [],
        );
        await saveArchive(defaults.folders, defaults.moments);
        return defaults;
      }
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final folders = (map['folders'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SavedFolder.fromJson)
          .toList();
      final moments = (map['moments'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SavedMoment.fromJson)
          .toList();
      return ArchiveData(folders: folders, moments: moments);
    } catch (_) {
      return const ArchiveData(folders: [], moments: []);
    }
  }

  static Future<void> saveArchive(
    List<SavedFolder> folders,
    List<SavedMoment> moments,
  ) async {
    final dir = await _dataDir();
    final file = File('${dir.path}/archive.json');
    await file.writeAsString(jsonEncode({
      'version': 2,
      'folders': folders.map((f) => f.toJson()).toList(),
      'moments': moments.map((m) => m.toJson()).toList(),
    }));
  }

  static String formatMomentsAsText(String title, List<SavedMoment> moments) {
    final buf = StringBuffer();
    buf.writeln('=== TELLA ARCHIVE: $title ===');
    buf.writeln('Total Moments: ${moments.length}');
    buf.writeln();
    for (var i = 0; i < moments.length; i++) {
      final m = moments[i];
      final tagPart = m.bookTag.isNotEmpty ? '[${m.bookTag}] ' : '';
      buf.writeln('--- #${i + 1} $tagPart${m.chapterTitle} ---');
      buf.writeln(m.plainText());
      if (m.note.trim().isNotEmpty) {
        buf.writeln();
        buf.writeln('Note: ${m.note.trim()}');
      }
      buf.writeln();
    }
    return buf.toString();
  }

  static String formatScenesAsText(String query, List<ExtractedScene> scenes) {
    final buf = StringBuffer();
    buf.writeln('=== TELLA EXTRACTION: "$query" ===');
    buf.writeln('Scenes: ${scenes.length}');
    buf.writeln();
    for (var i = 0; i < scenes.length; i++) {
      final s = scenes[i];
      buf.writeln('--- #${i + 1} [${s.bookTag}] ${s.chapterTitle} (${s.hitCount} hits) ---');
      buf.writeln(s.plainText());
      buf.writeln();
    }
    return buf.toString();
  }

  static Future<String> importArtCopy(String sourcePath, {String? fileName}) async {
    final dir = await artsDir();
    final ts = DateTime.now().microsecondsSinceEpoch;
    final rawName = (fileName != null && fileName.trim().isNotEmpty)
        ? fileName.trim()
        : sourcePath.split(Platform.pathSeparator).last;
    final dotIdx = rawName.lastIndexOf('.');
    String ext = '.img';
    if (dotIdx > 0 && dotIdx < rawName.length - 1) {
      final candidate = rawName.substring(dotIdx).toLowerCase();
      if (RegExp(r'^\.[a-z0-9]{2,5}$').hasMatch(candidate)) {
        ext = candidate;
      }
    }
    final stem = dotIdx > 0 ? rawName.substring(0, dotIdx) : rawName;
    final safeStem = stem.replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_');
    final trimmedStem = safeStem.isEmpty
        ? 'art'
        : (safeStem.length > 48 ? safeStem.substring(0, 48) : safeStem);
    final dest = '${dir.path}/${ts}_$trimmedStem$ext';
    await File(sourcePath).copy(dest);
    return dest;
  }

  static Future<ArtGalleryData> loadArts() async {
    try {
      final dir = await _dataDir();
      final file = File('${dir.path}/arts.json');
      if (!await file.exists()) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final defaults = ArtGalleryData(
          albums: [
            ArtAlbum(id: 'art_satella', name: 'Satella', createdAtMs: now),
            ArtAlbum(id: 'art_shadow_garden', name: 'Shadow Garden', createdAtMs: now + 1),
          ],
          items: const [],
        );
        await saveArts(defaults.albums, defaults.items);
        return defaults;
      }
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final albums = (map['albums'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ArtAlbum.fromJson)
          .where((a) => a.id.isNotEmpty && a.name.isNotEmpty)
          .toList();
      final items = (map['items'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ArtItem.fromJson)
          .where((i) => i.id.isNotEmpty)
          .toList();
      return ArtGalleryData(albums: albums, items: items);
    } catch (_) {
      return const ArtGalleryData(albums: [], items: []);
    }
  }

  static Future<void> saveArts(
    List<ArtAlbum> albums,
    List<ArtItem> items,
  ) async {
    final dir = await _dataDir();
    final file = File('${dir.path}/arts.json');
    await file.writeAsString(jsonEncode({
      'version': 3,
      'albums': albums.map((a) => a.toJson()).toList(),
      'items': items.map((i) => i.toJson()).toList(),
    }));
  }

  static String buildBackupJson(
    List<SavedFolder> folders,
    List<SavedMoment> moments, {
    List<ArtAlbum> artAlbums = const [],
    List<ArtItem> artItems = const [],
  }) {
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'Tella',
      'version': 3,
      'exportedAt': DateTime.now().toIso8601String(),
      'folders': folders.map((f) => f.toJson()).toList(),
      'moments': moments.map((m) => m.toJson()).toList(),
      'artAlbums': artAlbums.map((a) => a.toJson()).toList(),
      'artItems': artItems.map((i) => i.toJson()).toList(),
    });
  }

  static ArchiveData? parseBackupJson(String raw) {
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final folders = (map['folders'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SavedFolder.fromJson)
          .where((f) => f.id.isNotEmpty && f.name.isNotEmpty)
          .toList();
      final moments = (map['moments'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SavedMoment.fromJson)
          .where((m) => m.id.isNotEmpty)
          .toList();
      final artAlbums = (map['artAlbums'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ArtAlbum.fromJson)
          .where((a) => a.id.isNotEmpty && a.name.isNotEmpty)
          .toList();
      final artItems = (map['artItems'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ArtItem.fromJson)
          .where((i) => i.id.isNotEmpty)
          .toList();
      return ArchiveData(
        folders: folders,
        moments: moments,
        artAlbums: artAlbums,
        artItems: artItems,
      );
    } catch (_) {
      return null;
    }
  }

  static String _basename(String rawPath) {
    final normalized = rawPath.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  static bool _hasUnsafePathSegment(String normalized) {
    if (normalized.startsWith('/')) return true;
    final parts = normalized.split('/');
    for (final p in parts) {
      if (p == '..') return true;
    }
    return false;
  }

  /// Creates a lossless uncompressed ZIP backup on disk inside a background
  /// isolate, bundling manifest.json, archive.json, arts.json, and each
  /// existing image in tella_arts/ one file at a time.
  static Future<File> exportFullZipBackup({
    List<SavedFolder>? folders,
    List<SavedMoment>? moments,
    List<ArtAlbum>? artAlbums,
    List<ArtItem>? artItems,
  }) async {
    final tempBase = await getTemporaryDirectory();
    final dataDir = await _dataDir();
    final currentArtsDir = await artsDir();
    final ts = DateTime.now().microsecondsSinceEpoch;
    final stagingDirPath = '${tempBase.path}/tella_backup_stage_$ts';
    final zipPath = '${tempBase.path}/tella_full_backup_$ts.zip';

    final manifestJson = jsonEncode({
      'app': 'Tella',
      'backupType': 'full_zip',
      'version': 3,
      'exportedAt': DateTime.now().toIso8601String(),
    });

    final String? archiveJson = (folders != null && moments != null)
        ? jsonEncode({
            'version': 2,
            'folders': folders.map((f) => f.toJson()).toList(),
            'moments': moments.map((m) => m.toJson()).toList(),
          })
        : null;

    final String? artsJson = (artAlbums != null && artItems != null)
        ? jsonEncode({
            'version': 3,
            'albums': artAlbums.map((a) => a.toJson()).toList(),
            'items': artItems.map((i) => i.toJson()).toList(),
          })
        : null;

    final dataDirPath = dataDir.path;
    final artsDirPath = currentArtsDir.path;

    await Isolate.run(() {
      final stagingDir = Directory(stagingDirPath);
      stagingDir.createSync(recursive: true);

      try {
        final manifestFile = File('$stagingDirPath/manifest.json');
        manifestFile.writeAsStringSync(manifestJson);

        final archiveFile = File('$stagingDirPath/archive.json');
        if (archiveJson != null) {
          archiveFile.writeAsStringSync(archiveJson);
        } else {
          final existingArchive = File('$dataDirPath/archive.json');
          if (existingArchive.existsSync()) {
            existingArchive.copySync(archiveFile.path);
          } else {
            archiveFile.writeAsStringSync(jsonEncode({
              'version': 2,
              'folders': const [],
              'moments': const [],
            }));
          }
        }

        final artsJsonFile = File('$stagingDirPath/arts.json');
        if (artsJson != null) {
          artsJsonFile.writeAsStringSync(artsJson);
        } else {
          final existingArts = File('$dataDirPath/arts.json');
          if (existingArts.existsSync()) {
            existingArts.copySync(artsJsonFile.path);
          } else {
            artsJsonFile.writeAsStringSync(jsonEncode({
              'version': 3,
              'albums': const [],
              'items': const [],
            }));
          }
        }

        final encoder = ZipFileEncoder();
        encoder.create(zipPath, level: ZipFileEncoder.store);
        try {
          encoder.addFileSync(manifestFile, 'manifest.json', ZipFileEncoder.store);
          encoder.addFileSync(archiveFile, 'archive.json', ZipFileEncoder.store);
          encoder.addFileSync(artsJsonFile, 'arts.json', ZipFileEncoder.store);

          final artDir = Directory(artsDirPath);
          if (artDir.existsSync()) {
            for (final entity in artDir.listSync(followLinks: false)) {
              if (entity is! File) continue;
              if (!entity.existsSync()) continue;
              final name = _basename(entity.path);
              if (name.isEmpty || name == '.' || name == '..') continue;
              // Skip unreadable/vanished files safely without aborting backup.
              try {
                entity.statSync();
              } catch (_) {
                continue;
              }
              encoder.addFileSync(
                entity,
                'tella_arts/$name',
                ZipFileEncoder.store,
              );
            }
          }
        } finally {
          encoder.closeSync();
        }
      } catch (_) {
        final zipFile = File(zipPath);
        if (zipFile.existsSync()) {
          try {
            zipFile.deleteSync();
          } catch (_) {}
        }
        rethrow;
      } finally {
        if (stagingDir.existsSync()) {
          try {
            stagingDir.deleteSync(recursive: true);
          } catch (_) {}
        }
      }
    });

    return File(zipPath);
  }

  /// Validates and extracts a full Tella ZIP backup in a background isolate
  /// using pure streaming I/O (InputFileStream + OutputFileStream + clear()).
  /// Remaps every artwork's filePath by basename into the current tella_arts/
  /// directory so images survive reinstalls without breaking paths.
  static Future<ArchiveData?> restoreFullZipBackup(String zipPath) async {
    final zipFile = File(zipPath);
    if (!await zipFile.exists()) {
      throw FileSystemException('Selected backup file was not found.', zipPath);
    }

    final currentArtsDir = await artsDir();
    final artsDirPath = currentArtsDir.path;

    final extracted = await Isolate.run(() {
      final input = InputFileStream(zipPath);
      try {
        final archive = ZipDecoder().decodeStream(input);
        bool hasValidEntry = false;
        String? manifestRaw;
        String? archiveRaw;
        String? artsRaw;
        final targetDir = Directory(artsDirPath);
        if (!targetDir.existsSync()) {
          targetDir.createSync(recursive: true);
        }

        for (final file in archive.files) {
          try {
            if (!file.isFile) continue;
            final normalized = file.name.replaceAll('\\', '/');
            if (_hasUnsafePathSegment(normalized)) continue;

            if (normalized == 'manifest.json') {
              manifestRaw = utf8.decode(
                file.readBytes() ?? const [],
                allowMalformed: true,
              );
              hasValidEntry = true;
            } else if (normalized == 'archive.json') {
              archiveRaw = utf8.decode(
                file.readBytes() ?? const [],
                allowMalformed: true,
              );
              hasValidEntry = true;
            } else if (normalized == 'arts.json') {
              artsRaw = utf8.decode(
                file.readBytes() ?? const [],
                allowMalformed: true,
              );
              hasValidEntry = true;
            } else if (normalized.startsWith('tella_arts/')) {
              final baseName = _basename(normalized);
              if (baseName.isEmpty || baseName == '.' || baseName == '..') {
                continue;
              }
              final destPath = '$artsDirPath/$baseName';
              final out = OutputFileStream(destPath);
              try {
                file.writeContent(out);
              } finally {
                out.closeSync();
              }
            }
          } finally {
            file.clear();
          }
        }

        return (
          hasValidEntry: hasValidEntry,
          manifestRaw: manifestRaw,
          archiveRaw: archiveRaw,
          artsRaw: artsRaw,
        );
      } finally {
        input.closeSync();
      }
    });

    if (!extracted.hasValidEntry) {
      throw const FormatException(
        'Backup ZIP does not contain manifest.json, archive.json, or arts.json.',
      );
    }

    if (extracted.manifestRaw != null) {
      final manifest = jsonDecode(extracted.manifestRaw!);
      if (manifest is Map<String, dynamic>) {
        final app = manifest['app']?.toString();
        if (app != null && app.isNotEmpty && app.toLowerCase() != 'tella') {
          throw FormatException('Unsupported backup app: "$app".');
        }
      }
    }

    List<SavedFolder> folders = const [];
    List<SavedMoment> moments = const [];
    if (extracted.archiveRaw != null) {
      final map = jsonDecode(extracted.archiveRaw!) as Map<String, dynamic>;
      folders = (map['folders'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SavedFolder.fromJson)
          .where((f) => f.id.isNotEmpty && f.name.isNotEmpty)
          .toList();
      moments = (map['moments'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SavedMoment.fromJson)
          .where((m) => m.id.isNotEmpty)
          .toList();
    }

    List<ArtAlbum> artAlbums = const [];
    List<ArtItem> artItems = const [];
    if (extracted.artsRaw != null) {
      final map = jsonDecode(extracted.artsRaw!) as Map<String, dynamic>;
      artAlbums = (map['albums'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ArtAlbum.fromJson)
          .where((a) => a.id.isNotEmpty && a.name.isNotEmpty)
          .toList();
      artItems = (map['items'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ArtItem.fromJson)
          .where((i) => i.id.isNotEmpty)
          .map((item) {
            final baseName = _basename(item.filePath);
            if (baseName.isEmpty || baseName == '.' || baseName == '..') {
              return item;
            }
            return item.copyWith(
              filePath: '$artsDirPath/$baseName',
            );
          })
          .toList();
    }

    return ArchiveData(
      folders: folders,
      moments: moments,
      artAlbums: artAlbums,
      artItems: artItems,
    );
  }
}
