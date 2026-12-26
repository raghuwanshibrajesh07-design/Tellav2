import 'dart:convert';
import 'dart:io';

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
      final list = jsonDecode(await file.readAsString()) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(LibraryBook.fromJson)
          .where((b) => File(b.filePath).existsSync())
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveLibrary(List<LibraryBook> books) async {
    final dir = await _dataDir();
    final file = File('${dir.path}/library.json');
    await file.writeAsString(jsonEncode(books.map((b) => b.toJson()).toList()));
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

  /// Creates a lossless uncompressed ZIP backup bundling manifest.json,
  /// archive.json, arts.json, and all images inside tella_arts/.
  static Future<File> exportFullZipBackup({
    List<SavedFolder>? folders,
    List<SavedMoment>? moments,
    List<ArtAlbum>? artAlbums,
    List<ArtItem>? artItems,
  }) async {
    final tempBase = await getTemporaryDirectory();
    final stagingDir = Directory(
      '${tempBase.path}/tella_backup_stage_${DateTime.now().microsecondsSinceEpoch}',
    );
    await stagingDir.create(recursive: true);
    final zipPath =
        '${tempBase.path}/tella_full_backup_${DateTime.now().microsecondsSinceEpoch}.zip';

    try {
      final dataDir = await _dataDir();
      final currentArtsDir = await artsDir();

      final manifestFile = File('${stagingDir.path}/manifest.json');
      await manifestFile.writeAsString(jsonEncode({
        'app': 'Tella',
        'backupType': 'full_zip',
        'version': 3,
        'exportedAt': DateTime.now().toIso8601String(),
      }));

      final archiveFile = File('${stagingDir.path}/archive.json');
      if (folders != null && moments != null) {
        await archiveFile.writeAsString(jsonEncode({
          'version': 2,
          'folders': folders.map((f) => f.toJson()).toList(),
          'moments': moments.map((m) => m.toJson()).toList(),
        }));
      } else {
        final existingArchive = File('${dataDir.path}/archive.json');
        if (await existingArchive.exists()) {
          await existingArchive.copy(archiveFile.path);
        } else {
          await archiveFile.writeAsString(jsonEncode({
            'version': 2,
            'folders': const [],
            'moments': const [],
          }));
        }
      }

      final artsJsonFile = File('${stagingDir.path}/arts.json');
      if (artAlbums != null && artItems != null) {
        await artsJsonFile.writeAsString(jsonEncode({
          'version': 3,
          'albums': artAlbums.map((a) => a.toJson()).toList(),
          'items': artItems.map((i) => i.toJson()).toList(),
        }));
      } else {
        final existingArts = File('${dataDir.path}/arts.json');
        if (await existingArts.exists()) {
          await existingArts.copy(artsJsonFile.path);
        } else {
          await artsJsonFile.writeAsString(jsonEncode({
            'version': 3,
            'albums': const [],
            'items': const [],
          }));
        }
      }

      final encoder = ZipFileEncoder();
      encoder.create(zipPath, level: ZipFileEncoder.store);
      try {
        await encoder.addFile(manifestFile, 'manifest.json', ZipFileEncoder.store);
        await encoder.addFile(archiveFile, 'archive.json', ZipFileEncoder.store);
        await encoder.addFile(artsJsonFile, 'arts.json', ZipFileEncoder.store);

        if (await currentArtsDir.exists()) {
          await for (final entity in currentArtsDir.list()) {
            if (entity is File) {
              final name = _basename(entity.path);
              if (name.isEmpty) continue;
              await encoder.addFile(
                entity,
                'tella_arts/$name',
                ZipFileEncoder.store,
              );
            }
          }
        }
      } finally {
        await encoder.close();
      }

      return File(zipPath);
    } catch (_) {
      final zipFile = File(zipPath);
      if (await zipFile.exists()) {
        try {
          await zipFile.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (await stagingDir.exists()) {
        try {
          await stagingDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Validates and extracts a full Tella ZIP backup, copying tella_arts/ images
  /// into the current app documents directory and remapping every artwork's
  /// filePath by basename so images never break across reinstalls.
  static Future<ArchiveData?> restoreFullZipBackup(String zipPath) async {
    final zipFile = File(zipPath);
    if (!await zipFile.exists()) return null;

    final input = InputFileStream(zipPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      bool hasValidEntry = false;
      String? manifestRaw;
      String? archiveRaw;
      String? artsRaw;
      final currentArtsDir = await artsDir();

      for (final file in archive.files) {
        if (!file.isFile) continue;
        final normalized = file.name.replaceAll('\\', '/');
        if (normalized == 'manifest.json') {
          manifestRaw = utf8.decode(file.readBytes() ?? const [], allowMalformed: true);
          hasValidEntry = true;
        } else if (normalized == 'archive.json') {
          archiveRaw = utf8.decode(file.readBytes() ?? const [], allowMalformed: true);
          hasValidEntry = true;
        } else if (normalized == 'arts.json') {
          artsRaw = utf8.decode(file.readBytes() ?? const [], allowMalformed: true);
          hasValidEntry = true;
        } else if (normalized.startsWith('tella_arts/')) {
          final baseName = _basename(normalized);
          if (baseName.isEmpty || baseName == '.' || baseName == '..') continue;
          final data = file.readBytes();
          if (data == null) continue;
          final destFile = File('${currentArtsDir.path}/$baseName');
          await destFile.writeAsBytes(data, flush: true);
        }
      }

      if (!hasValidEntry) return null;
      if (manifestRaw != null) {
        final manifest = jsonDecode(manifestRaw);
        if (manifest is Map<String, dynamic>) {
          final app = manifest['app']?.toString();
          if (app != null && app.isNotEmpty && app.toLowerCase() != 'tella') {
            return null;
          }
        }
      }

      List<SavedFolder> folders = const [];
      List<SavedMoment> moments = const [];
      if (archiveRaw != null) {
        final map = jsonDecode(archiveRaw) as Map<String, dynamic>;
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
      if (artsRaw != null) {
        final map = jsonDecode(artsRaw) as Map<String, dynamic>;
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
              if (baseName.isEmpty) return item;
              return item.copyWith(
                filePath: '${currentArtsDir.path}/$baseName',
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
    } catch (_) {
      return null;
    } finally {
      await input.close();
    }
  }
}
