import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../models/app_models.dart';

typedef _TellaExtractNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _TellaExtractDart = Pointer<Utf8> Function(Pointer<Utf8>);

typedef _TellaInspectNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _TellaInspectDart = Pointer<Utf8> Function(Pointer<Utf8>);

typedef _TellaFreeNative = Void Function(Pointer<Utf8>);
typedef _TellaFreeDart = void Function(Pointer<Utf8>);

DynamicLibrary _openRustLib() {
  if (Platform.isAndroid) {
    return DynamicLibrary.open('librust_core.so');
  }
  if (Platform.isLinux) {
    return DynamicLibrary.open('librust_core.so');
  }
  if (Platform.isMacOS) {
    return DynamicLibrary.open('librust_core.dylib');
  }
  if (Platform.isWindows) {
    return DynamicLibrary.open('rust_core.dll');
  }
  return DynamicLibrary.process();
}

String _callExtractIsolate(String requestJson) {
  final lib = _openRustLib();
  final extractFn = lib.lookupFunction<_TellaExtractNative, _TellaExtractDart>('tella_extract');
  final freeFn = lib.lookupFunction<_TellaFreeNative, _TellaFreeDart>('tella_free_string');

  final inputPtr = requestJson.toNativeUtf8();
  try {
    final resultPtr = extractFn(inputPtr);
    if (resultPtr == nullptr) {
      return '{"ok":false,"elapsed_ms":0,"total_chapters":0,"total_mentions":0,"scenes":[],"error":"Empty Rust response"}';
    }
    try {
      return resultPtr.toDartString();
    } finally {
      freeFn(resultPtr);
    }
  } finally {
    calloc.free(inputPtr);
  }
}

String _callInspectIsolate(String filePath) {
  final lib = _openRustLib();
  final inspectFn = lib.lookupFunction<_TellaInspectNative, _TellaInspectDart>('tella_inspect_file');
  final freeFn = lib.lookupFunction<_TellaFreeNative, _TellaFreeDart>('tella_free_string');

  final inputPtr = filePath.toNativeUtf8();
  try {
    final resultPtr = inspectFn(inputPtr);
    if (resultPtr == nullptr) {
      return '{"ok":false,"chapters":0,"words":0,"error":"Empty Rust response"}';
    }
    try {
      return resultPtr.toDartString();
    } finally {
      freeFn(resultPtr);
    }
  } finally {
    calloc.free(inputPtr);
  }
}

typedef _TellaGetChapterNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _TellaGetChapterDart = Pointer<Utf8> Function(Pointer<Utf8>);

String _callGetChapterIsolate(String requestJson) {
  final lib = _openRustLib();
  final getChapterFn = lib.lookupFunction<_TellaGetChapterNative, _TellaGetChapterDart>('tella_get_chapter');
  final freeFn = lib.lookupFunction<_TellaFreeNative, _TellaFreeDart>('tella_free_string');

  final inputPtr = requestJson.toNativeUtf8();
  try {
    final resultPtr = getChapterFn(inputPtr);
    if (resultPtr == nullptr) {
      return '{"ok":false,"chapter_index":0,"total_chapters":0,"chapter_title":"","paragraphs":[],"error":"Empty Rust response"}';
    }
    try {
      return resultPtr.toDartString();
    } finally {
      freeFn(resultPtr);
    }
  } finally {
    calloc.free(inputPtr);
  }
}

class RustBookInspection {
  final bool ok;
  final int chapters;
  final int words;
  final String? title;
  final String? error;

  const RustBookInspection({
    required this.ok,
    required this.chapters,
    required this.words,
    this.title,
    this.error,
  });
}

class RustBridge {
  static Future<RustBookInspection> inspectFile(String path) async {
    try {
      final raw = await Isolate.run(() => _callInspectIsolate(path));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return RustBookInspection(
        ok: map['ok'] as bool? ?? false,
        chapters: (map['chapters'] as num?)?.toInt() ?? 0,
        words: (map['words'] as num?)?.toInt() ?? 0,
        title: map['title']?.toString(),
        error: map['error']?.toString(),
      );
    } catch (e) {
      return RustBookInspection(ok: false, chapters: 0, words: 0, error: e.toString());
    }
  }

  static Future<ChapterData> getChapter({
    required String path,
    required int chapterIndex,
    List<String> keywords = const [],
    bool wholeWord = true,
  }) async {
    try {
      final payload = jsonEncode({
        'path': path,
        'chapter_index': chapterIndex,
        'keywords': keywords,
        'whole_word': wholeWord,
      });
      final raw = await Isolate.run(() => _callGetChapterIsolate(payload));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return ChapterData.fromJson(map);
    } catch (e) {
      return ChapterData(
        ok: false,
        chapterIndex: chapterIndex,
        totalChapters: 0,
        chapterTitle: '',
        paragraphs: const [],
        error: e.toString(),
      );
    }
  }

  static Future<ExtractionResult> extract({
    required List<LibraryBook> books,
    required List<String> keywords,
    String? query,
    required bool dialogueOnly,
    required bool wholeWord,
    required int contextParagraphs,
    int maxScenes = 450,
  }) async {
    try {
      final payload = jsonEncode({
        'books': books
            .map((b) => {
                  'id': b.id,
                  'tag': b.tag,
                  'title': b.title,
                  'path': b.filePath,
                })
            .toList(),
        'keywords': keywords,
        if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
        'dialogue_only': dialogueOnly,
        'whole_word': wholeWord,
        'context_paragraphs': contextParagraphs,
        'max_scenes': maxScenes,
      });

      final raw = await Isolate.run(() => _callExtractIsolate(payload));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return ExtractionResult.fromJson(map);
    } catch (e) {
      return ExtractionResult(
        ok: false,
        elapsedMs: 0,
        totalChapters: 0,
        totalMentions: 0,
        scenes: const [],
        error: e.toString(),
      );
    }
  }
}
