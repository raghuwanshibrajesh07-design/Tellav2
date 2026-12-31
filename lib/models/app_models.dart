class LibraryFolders {
  static const String webNovel = 'Web Novel';
  static const String lightNovel = 'Light Novel';
  static const String sideStories = 'Side Stories';
  static const String ex = 'EX';

  static const List<String> defaults = [
    webNovel,
    lightNovel,
    sideStories,
    ex,
  ];

  static bool isDefault(String name) => defaults.contains(name);

  /// Heuristically classifies existing or newly imported books into a folder
  /// based on filename/title keywords.
  static String inferFolder({
    required String title,
    String filePath = '',
    String fileName = '',
  }) {
    final base = filePath.replaceAll('\\', '/').split('/').last;
    final normalized =
        '$title $fileName $base'.toLowerCase().replaceAll(RegExp(r'[_.\-]+'), ' ');
    if (RegExp(r'light\s*novel|\bln\b').hasMatch(normalized)) {
      return lightNovel;
    }
    if (RegExp(r'side\s*stor|tanpenshuu|\bss\b').hasMatch(normalized)) {
      return sideStories;
    }
    if (RegExp(r'\bex\b').hasMatch(normalized)) {
      return ex;
    }
    return webNovel;
  }

  /// Cleans Side Story titles for compact badge pills while preserving original
  /// letters and casing.
  static String cleanSideStoryTitle(String raw) {
    var s = raw.trim();
    s = s.replaceAll(
      RegExp(r'\.(epub|txt|html|htm)$', caseSensitive: false),
      '',
    );
    if (!s.contains(' ') && s.contains('_')) {
      s = s.replaceAll('_', ' ');
    }
    final prefixPatterns = [
      RegExp(
        r'^re\s*:\s*zero(?:\s*-\s*starting\s+life\s+in\s+another\s+world)?\s*[-–—:]\s*',
        caseSensitive: false,
      ),
      RegExp(r'^re\s*zero\s*[-–—:]\s*', caseSensitive: false),
      RegExp(
        r'^side\s*stor(?:y|ies)\s*(?:\d+\s*)?[-–—:]\s*',
        caseSensitive: false,
      ),
      RegExp(
        r'^tanpenshuu\s*(?:vol(?:ume)?\s*\d+|\d+)?\s*[-–—:]\s*',
        caseSensitive: false,
      ),
      RegExp(r'^ss\s*\d*\s*[-–—:]\s*', caseSensitive: false),
    ];
    bool changed = true;
    while (changed) {
      changed = false;
      for (final re in prefixPatterns) {
        final next = s.replaceFirst(re, '').trim();
        if (next != s && next.isNotEmpty) {
          s = next;
          changed = true;
        }
      }
    }
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.isEmpty ? 'Side Story' : s;
  }

  /// Returns the 1-based position of [book] within its folder in [allBooks].
  static int indexInFolder(LibraryBook book, List<LibraryBook> allBooks) {
    int idx = 0;
    for (final b in allBooks) {
      if (b.folder == book.folder) {
        idx++;
        if (b.id == book.id) return idx;
      }
    }
    return 1;
  }

  /// Unified badge formatter shared across Library cards, Extract Density Bar,
  /// and Extract result headers.
  static String formatBadge({
    required LibraryBook book,
    required List<LibraryBook> allBooks,
  }) {
    return formatBadgeForFolder(
      folder: book.folder,
      title: book.title,
      indexInFolder: indexInFolder(book, allBooks),
    );
  }

  static String formatBadgeForFolder({
    required String folder,
    required String title,
    required int indexInFolder,
  }) {
    final idx = indexInFolder < 1 ? 1 : indexInFolder;
    if (folder == webNovel) return 'W$idx';
    if (folder == lightNovel) return 'L$idx';
    if (folder == ex) return 'Ex$idx';
    if (folder == sideStories) {
      return cleanSideStoryTitle(title);
    }
    final letters = folder.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final prefix = letters.isEmpty
        ? 'B'
        : (letters.length >= 2 ? letters.substring(0, 2) : letters)
            .toUpperCase();
    return '$prefix$idx';
  }
}

class LibraryBook {
  final String id;
  final String tag;
  final String title;
  final String filePath;
  final String format;
  final int sizeBytes;
  final int chapterCount;
  final bool enabled;
  final String folder;

  const LibraryBook({
    required this.id,
    required this.tag,
    required this.title,
    required this.filePath,
    required this.format,
    required this.sizeBytes,
    required this.chapterCount,
    this.enabled = true,
    this.folder = LibraryFolders.webNovel,
  });

  LibraryBook copyWith({
    String? tag,
    String? title,
    int? chapterCount,
    bool? enabled,
    String? folder,
  }) {
    return LibraryBook(
      id: id,
      tag: tag ?? this.tag,
      title: title ?? this.title,
      filePath: filePath,
      format: format,
      sizeBytes: sizeBytes,
      chapterCount: chapterCount ?? this.chapterCount,
      enabled: enabled ?? this.enabled,
      folder: folder ?? this.folder,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tag': tag,
        'title': title,
        'filePath': filePath,
        'format': format,
        'sizeBytes': sizeBytes,
        'chapterCount': chapterCount,
        'enabled': enabled,
        'folder': folder,
      };

  factory LibraryBook.fromJson(Map<String, dynamic> json) {
    final title = json['title']?.toString() ?? 'Untitled';
    final filePath = json['filePath']?.toString() ?? '';
    final rawFolder = json['folder']?.toString().trim() ?? '';
    final resolvedFolder = rawFolder.isNotEmpty
        ? rawFolder
        : LibraryFolders.inferFolder(title: title, filePath: filePath);
    return LibraryBook(
      id: json['id']?.toString() ?? '',
      tag: json['tag']?.toString() ?? 'W1',
      title: title,
      filePath: filePath,
      format: json['format']?.toString() ?? 'TXT',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      chapterCount: (json['chapterCount'] as num?)?.toInt() ?? 0,
      enabled: json['enabled'] as bool? ?? true,
      folder: resolvedFolder,
    );
  }
}

class HighlightSpan {
  final int start;
  final int end;

  const HighlightSpan(this.start, this.end);

  List<int> toJson() => [start, end];

  factory HighlightSpan.fromJson(dynamic raw) {
    if (raw is List && raw.length >= 2) {
      return HighlightSpan((raw[0] as num).toInt(), (raw[1] as num).toInt());
    }
    return const HighlightSpan(0, 0);
  }
}

class SceneParagraph {
  final String text;
  final bool isHit;
  final List<HighlightSpan> highlights;

  const SceneParagraph({
    required this.text,
    required this.isHit,
    this.highlights = const [],
  });

  Map<String, dynamic> toJson() => {
        'text': text,
        'is_hit': isHit,
        'highlights': highlights.map((h) => h.toJson()).toList(),
      };

  factory SceneParagraph.fromJson(Map<String, dynamic> json) {
    final rawHighlights = json['highlights'] as List<dynamic>? ?? const [];
    return SceneParagraph(
      text: json['text']?.toString() ?? '',
      isHit: json['is_hit'] as bool? ?? false,
      highlights: rawHighlights.map(HighlightSpan.fromJson).toList(),
    );
  }
}

class ExtractedScene {
  final String id;
  final String bookId;
  final String bookTag;
  final String bookTitle;
  final String bookPath;
  final int chapterIndex;
  final int totalChapters;
  final String chapterTitle;
  final int matchParagraphIndex;
  final int startParagraphIndex;
  final int endParagraphIndex;
  final int hitCount;
  final List<SceneParagraph> paragraphs;

  const ExtractedScene({
    required this.id,
    required this.bookId,
    required this.bookTag,
    required this.bookTitle,
    this.bookPath = '',
    this.chapterIndex = 0,
    this.totalChapters = 0,
    required this.chapterTitle,
    this.matchParagraphIndex = 0,
    this.startParagraphIndex = 0,
    this.endParagraphIndex = 0,
    required this.hitCount,
    required this.paragraphs,
  });

  String plainText() {
    return paragraphs.map((p) => p.text).join('\n\n');
  }

  factory ExtractedScene.fromJson(Map<String, dynamic> json) {
    final rawParas = json['paragraphs'] as List<dynamic>? ?? const [];
    return ExtractedScene(
      id: json['id']?.toString() ?? '',
      bookId: json['book_id']?.toString() ?? '',
      bookTag: json['book_tag']?.toString() ?? '',
      bookTitle: json['book_title']?.toString() ?? '',
      bookPath: json['book_path']?.toString() ?? '',
      chapterIndex: (json['chapter_index'] as num?)?.toInt() ?? 0,
      totalChapters: (json['total_chapters'] as num?)?.toInt() ?? 0,
      chapterTitle: json['chapter_title']?.toString() ?? '',
      matchParagraphIndex:
          (json['match_paragraph_index'] as num?)?.toInt() ?? 0,
      startParagraphIndex:
          (json['start_paragraph_index'] as num?)?.toInt() ?? 0,
      endParagraphIndex: (json['end_paragraph_index'] as num?)?.toInt() ?? 0,
      hitCount: (json['hit_count'] as num?)?.toInt() ?? 0,
      paragraphs: rawParas
          .whereType<Map<String, dynamic>>()
          .map(SceneParagraph.fromJson)
          .toList(),
    );
  }
}

class ChapterDensityBin {
  final String bookId;
  final String bookTag;
  final int chapterIndex;
  final String chapterTitle;
  final int matchCount;

  const ChapterDensityBin({
    required this.bookId,
    required this.bookTag,
    required this.chapterIndex,
    required this.chapterTitle,
    required this.matchCount,
  });

  factory ChapterDensityBin.fromJson(Map<String, dynamic> json) {
    return ChapterDensityBin(
      bookId: json['book_id']?.toString() ?? '',
      bookTag: json['book_tag']?.toString() ?? '',
      chapterIndex: (json['chapter_index'] as num?)?.toInt() ?? 0,
      chapterTitle: json['chapter_title']?.toString() ?? '',
      matchCount: (json['match_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class ChapterData {
  final bool ok;
  final int chapterIndex;
  final int totalChapters;
  final String chapterTitle;
  final List<SceneParagraph> paragraphs;
  final String? error;

  const ChapterData({
    required this.ok,
    required this.chapterIndex,
    required this.totalChapters,
    required this.chapterTitle,
    required this.paragraphs,
    this.error,
  });

  factory ChapterData.fromJson(Map<String, dynamic> json) {
    final rawParas = json['paragraphs'] as List<dynamic>? ?? const [];
    return ChapterData(
      ok: json['ok'] as bool? ?? false,
      chapterIndex: (json['chapter_index'] as num?)?.toInt() ?? 0,
      totalChapters: (json['total_chapters'] as num?)?.toInt() ?? 0,
      chapterTitle: json['chapter_title']?.toString() ?? '',
      paragraphs: rawParas
          .whereType<Map<String, dynamic>>()
          .map(SceneParagraph.fromJson)
          .toList(),
      error: json['error']?.toString(),
    );
  }
}

class ExtractionResult {
  final bool ok;
  final double elapsedMs;
  final int totalChapters;
  final int totalMentions;
  final List<ExtractedScene> scenes;
  final List<ChapterDensityBin> chapterDensity;
  final String? error;

  const ExtractionResult({
    required this.ok,
    required this.elapsedMs,
    required this.totalChapters,
    required this.totalMentions,
    required this.scenes,
    this.chapterDensity = const [],
    this.error,
  });

  factory ExtractionResult.fromJson(Map<String, dynamic> json) {
    final rawScenes = json['scenes'] as List<dynamic>? ?? const [];
    final rawDensity = json['chapter_density'] as List<dynamic>? ?? const [];
    return ExtractionResult(
      ok: json['ok'] as bool? ?? false,
      elapsedMs: (json['elapsed_ms'] as num?)?.toDouble() ?? 0.0,
      totalChapters: (json['total_chapters'] as num?)?.toInt() ?? 0,
      totalMentions: (json['total_mentions'] as num?)?.toInt() ?? 0,
      scenes: rawScenes
          .whereType<Map<String, dynamic>>()
          .map(ExtractedScene.fromJson)
          .toList(),
      chapterDensity: rawDensity
          .whereType<Map<String, dynamic>>()
          .map(ChapterDensityBin.fromJson)
          .toList(),
      error: json['error']?.toString(),
    );
  }
}

class SavedFolder {
  final String id;
  final String name;
  final int createdAtMs;

  const SavedFolder({
    required this.id,
    required this.name,
    required this.createdAtMs,
  });

  SavedFolder copyWith({String? name}) {
    return SavedFolder(
      id: id,
      name: name ?? this.name,
      createdAtMs: createdAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAtMs': createdAtMs,
      };

  factory SavedFolder.fromJson(Map<String, dynamic> json) {
    return SavedFolder(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Folder',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class SavedMoment {
  final String id;
  final String folderId;
  final String bookTag;
  final String chapterTitle;
  final List<SceneParagraph> paragraphs;
  final String note;
  final String? highlightColor; // 'amber' | 'rose' | 'slate' | null
  final bool isManual;
  final int createdAtMs;
  final String? sourceSceneId;

  const SavedMoment({
    required this.id,
    required this.folderId,
    required this.bookTag,
    required this.chapterTitle,
    required this.paragraphs,
    this.note = '',
    this.highlightColor,
    this.isManual = false,
    required this.createdAtMs,
    this.sourceSceneId,
  });

  SavedMoment copyWith({
    String? folderId,
    String? bookTag,
    String? chapterTitle,
    List<SceneParagraph>? paragraphs,
    String? note,
    String? highlightColor,
    bool clearHighlightColor = false,
  }) {
    return SavedMoment(
      id: id,
      folderId: folderId ?? this.folderId,
      bookTag: bookTag ?? this.bookTag,
      chapterTitle: chapterTitle ?? this.chapterTitle,
      paragraphs: paragraphs ?? this.paragraphs,
      note: note ?? this.note,
      highlightColor:
          clearHighlightColor ? null : (highlightColor ?? this.highlightColor),
      isManual: isManual,
      createdAtMs: createdAtMs,
      sourceSceneId: sourceSceneId,
    );
  }

  String plainText() {
    return paragraphs.map((p) => p.text).join('\n\n');
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'folderId': folderId,
        'bookTag': bookTag,
        'chapterTitle': chapterTitle,
        'paragraphs': paragraphs.map((p) => p.toJson()).toList(),
        'note': note,
        if (highlightColor != null) 'highlightColor': highlightColor,
        'isManual': isManual,
        'createdAtMs': createdAtMs,
        'sourceSceneId': sourceSceneId,
      };

  factory SavedMoment.fromJson(Map<String, dynamic> json) {
    final rawParas = json['paragraphs'] as List<dynamic>? ?? const [];
    return SavedMoment(
      id: json['id']?.toString() ?? '',
      folderId: json['folderId']?.toString() ?? '',
      bookTag: json['bookTag']?.toString() ?? '',
      chapterTitle: json['chapterTitle']?.toString() ?? 'Untitled Moment',
      paragraphs: rawParas
          .whereType<Map<String, dynamic>>()
          .map(SceneParagraph.fromJson)
          .toList(),
      note: json['note']?.toString() ?? '',
      highlightColor: json['highlightColor']?.toString(),
      isManual: json['isManual'] as bool? ?? false,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      sourceSceneId: json['sourceSceneId']?.toString(),
    );
  }
}

class ReadingProgress {
  final String bookId;
  final String bookPath;
  final String bookTag;
  final String bookTitle;
  final int chapterIndex;
  final int totalChapters;
  final String chapterTitle;
  final double scrollOffset;
  final double progressRatio;
  final int updatedAtMs;

  const ReadingProgress({
    required this.bookId,
    required this.bookPath,
    required this.bookTag,
    required this.bookTitle,
    required this.chapterIndex,
    required this.totalChapters,
    required this.chapterTitle,
    required this.scrollOffset,
    required this.progressRatio,
    required this.updatedAtMs,
  });

  Map<String, dynamic> toJson() => {
        'bookId': bookId,
        'bookPath': bookPath,
        'bookTag': bookTag,
        'bookTitle': bookTitle,
        'chapterIndex': chapterIndex,
        'totalChapters': totalChapters,
        'chapterTitle': chapterTitle,
        'scrollOffset': scrollOffset,
        'progressRatio': progressRatio,
        'updatedAtMs': updatedAtMs,
      };

  factory ReadingProgress.fromJson(Map<String, dynamic> json) {
    return ReadingProgress(
      bookId: json['bookId']?.toString() ?? '',
      bookPath: json['bookPath']?.toString() ?? '',
      bookTag: json['bookTag']?.toString() ?? '',
      bookTitle: json['bookTitle']?.toString() ?? '',
      chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
      totalChapters: (json['totalChapters'] as num?)?.toInt() ?? 0,
      chapterTitle: json['chapterTitle']?.toString() ?? '',
      scrollOffset: (json['scrollOffset'] as num?)?.toDouble() ?? 0.0,
      progressRatio: (json['progressRatio'] as num?)?.toDouble() ?? 0.0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class AppSettings {
  final String accentId;
  final String? wallpaperPath;
  final double wallpaperBlur;
  final double wallpaperDim;
  final int contextParagraphs;
  final String satellaPreset;

  // Chapter Reader preferences
  final String readerSurface; // 'oled' | 'graphite' | 'warm_ink' | 'glass'
  final double readerFontSize; // 14..24
  final double readerLineHeight; // 1.45..1.9
  final double readerHorizontalMargin; // 16..32
  final bool readerUseSerif;

  const AppSettings({
    this.accentId = 'tella',
    this.wallpaperPath,
    this.wallpaperBlur = 14.0,
    this.wallpaperDim = 0.68,
    this.contextParagraphs = 1,
    this.satellaPreset = 'Satella, Witch of Envy, Shadow Garden, jealous witch',
    this.readerSurface = 'glass',
    this.readerFontSize = 16.0,
    this.readerLineHeight = 1.62,
    this.readerHorizontalMargin = 20.0,
    this.readerUseSerif = true,
  });

  AppSettings copyWith({
    String? accentId,
    String? wallpaperPath,
    bool clearWallpaper = false,
    double? wallpaperBlur,
    double? wallpaperDim,
    int? contextParagraphs,
    String? satellaPreset,
    String? readerSurface,
    double? readerFontSize,
    double? readerLineHeight,
    double? readerHorizontalMargin,
    bool? readerUseSerif,
  }) {
    return AppSettings(
      accentId: accentId ?? this.accentId,
      wallpaperPath: clearWallpaper ? null : (wallpaperPath ?? this.wallpaperPath),
      wallpaperBlur: wallpaperBlur ?? this.wallpaperBlur,
      wallpaperDim: wallpaperDim ?? this.wallpaperDim,
      contextParagraphs: contextParagraphs ?? this.contextParagraphs,
      satellaPreset: satellaPreset ?? this.satellaPreset,
      readerSurface: readerSurface ?? this.readerSurface,
      readerFontSize: readerFontSize ?? this.readerFontSize,
      readerLineHeight: readerLineHeight ?? this.readerLineHeight,
      readerHorizontalMargin:
          readerHorizontalMargin ?? this.readerHorizontalMargin,
      readerUseSerif: readerUseSerif ?? this.readerUseSerif,
    );
  }
}

class ArtAlbum {
  final String id;
  final String name;
  final int createdAtMs;

  const ArtAlbum({
    required this.id,
    required this.name,
    required this.createdAtMs,
  });

  ArtAlbum copyWith({String? name}) {
    return ArtAlbum(
      id: id,
      name: name ?? this.name,
      createdAtMs: createdAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAtMs': createdAtMs,
      };

  factory ArtAlbum.fromJson(Map<String, dynamic> json) {
    return ArtAlbum(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Album',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class ArtItem {
  final String id;
  final String albumId;
  final String title;
  final String artist;
  final String note;
  final String filePath;
  final int createdAtMs;

  const ArtItem({
    required this.id,
    required this.albumId,
    required this.title,
    this.artist = '',
    this.note = '',
    required this.filePath,
    required this.createdAtMs,
  });

  ArtItem copyWith({
    String? albumId,
    String? title,
    String? artist,
    String? note,
    String? filePath,
  }) {
    return ArtItem(
      id: id,
      albumId: albumId ?? this.albumId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      note: note ?? this.note,
      filePath: filePath ?? this.filePath,
      createdAtMs: createdAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'albumId': albumId,
        'title': title,
        'artist': artist,
        'note': note,
        'filePath': filePath,
        'createdAtMs': createdAtMs,
      };

  factory ArtItem.fromJson(Map<String, dynamic> json) {
    return ArtItem(
      id: json['id']?.toString() ?? '',
      albumId: json['albumId']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Untitled Art',
      artist: json['artist']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      filePath: json['filePath']?.toString() ?? '',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}
